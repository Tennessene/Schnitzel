//
//  AppModel.swift
//  Schnitzel
//
//  This file is part of Schnitzel.
//
//  Schnitzel is free software: you can redistribute it and/or modify it under the terms
//  of the GNU General Public License as published by the Free Software Foundation,
//  either version 3 of the License, or (at your option) any later version.
//
//  Schnitzel is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with Schnitzel.
//  If not, see https://www.gnu.org/licenses/.
//

import AppKit
import Observation
import SchnitzelKit

/// What the main window shows.
enum MainSelection: Hashable {
    case pfanne(Pfanne.ID)
    case program(ProgramReference)
    case install
    case components
}

/// One program in one Pfanne.
struct ProgramReference: Hashable {
    let pfanne: Pfanne.ID
    let program: InstalledProgram.ID
}

/// App-wide state: Pfannen, components and the work in progress.
@MainActor
@Observable
final class AppModel {
    let pfanneStore = PfanneStore()
    let componentStore = ComponentStore()

    private(set) var pfannen: [Pfanne] = []
    var selection: MainSelection?

    /// The programs found in each Pfanne, hidden ones included.
    private(set) var programs: [Pfanne.ID: [InstalledProgram]] = [:]
    /// What they should use by themselves (graphics, Faster math), as the next start will find it.
    private var detected: [Pfanne.ID: DetectedGraphics.Found] = [:]
    /// What the files of each game say about its graphics.
    private var gameGraphics: [URL: GameGraphics] = [:]
    /// What runs in each Pfanne, from the process list.
    private(set) var activity: [Pfanne.ID: PfanneActivity] = [:]
    /// Programs that were launched and haven't shown a window yet.
    private(set) var starting: [ProgramReference: StartingProgram] = [:]
    /// Programs that were asked to quit and are still there, and since when.
    private(set) var stopping: [ProgramReference: Date] = [:]
    /// Pfannen that are shutting everything down.
    private(set) var stoppingAll: Set<Pfanne.ID> = []
    private var monitor: Task<Void, Never>?
    /// The Pfanne whose name is being edited in the sidebar.
    var renaming: Pfanne.ID?

    private(set) var installed: [ComponentKind: [InstalledComponent]] = [:]
    private(set) var available: [String: [AvailableComponent]] = [:]
    private(set) var catalogErrors: [String: String] = [:]
    /// The recommended finished release of each kind, as of the last look.
    private var updateTargets: [ComponentKind: AvailableComponent] = [:]
    private(set) var lastUpdateCheck: Date?
    private(set) var isCheckingForUpdates = false
    private var updateChecks: Task<Void, Never>?
    private(set) var loadingCatalogs: Set<String> = []
    private(set) var downloads: [String: ComponentDownloader.Progress] = [:]
    /// The kind an "Install from file…" is running for, with a short status.
    private(set) var localInstall: (kind: ComponentKind, status: String)?
    /// An archive without a SHA256SUMS file next to it, waiting for the user to confirm its SHA-256.
    var pendingUnverified: LocalArchive?

    /// The presets bundled with the app (`recipes/` in the repository).
    let recipes: RecipeBook = {
        guard let folder = Bundle.main.resourceURL?.appending(path: "recipes") else { return RecipeBook(recipes: []) }
        let (book, skipped) = RecipeBook.load(from: folder)
        for problem in skipped { NSLog("Schnitzel skipped a preset: %@", problem) }
        return book
    }()

    /// Pfannen being created or updated, with a short status.
    private(set) var busy: [Pfanne.ID: String] = [:]
    /// Programs running per Pfanne.
    private(set) var running: [Pfanne.ID: [String]] = [:]
    /// Pfannen a preset is being installed into, with what it is doing now. Separate from
    /// `busy`, which only covers the moments settings are written: programs may start while
    /// a preset installs (a launcher it started, for example).
    private(set) var presetProgress: [Pfanne.ID: String] = [:]

    /// Asks whether programs may be stopped. The main window shows it.
    private(set) var stopQuestion: StopQuestion?
    var errorMessage: String?
    /// The log that explains `errorMessage`, if any; the alert offers to show it.
    var errorLog: URL?

    func show(_ error: Error) {
        errorMessage = error.localizedDescription
        switch error {
        case let error as WineError:
            errorLog = error.log
        case PfanneError.prefixNotCreated(_, _, _, let log):
            errorLog = log
        case WinetricksError.failed(_, let log):
            errorLog = log
        default:
            errorLog = nil
        }
    }

    init() {
        loadUpdateTargets()
        reload()
    }

    // MARK: Loading

    func reload() {
        pfannen = pfanneStore.list()
        for kind in ComponentKind.allCases {
            installed[kind] = componentStore.installed(kind)
        }
        switch selection {
        case .pfanne(let id) where pfanne(id) == nil: selection = nil
        case .program(let reference) where pfanne(reference.pfanne) == nil: selection = nil
        default: break
        }
        Task { await refreshPrograms() }
    }

    /// The Pfanne with its current settings. Views and running tasks may hold an older copy.
    func pfanne(_ id: Pfanne.ID) -> Pfanne? {
        pfannen.first { $0.id == id }
    }

    func installed(_ kind: ComponentKind) -> [InstalledComponent] {
        installed[kind] ?? []
    }

    /// The version new Pfannen use (see `PfanneDefaults.preferred`).
    func preferred(_ kind: ComponentKind) -> InstalledComponent? {
        PfanneDefaults.preferred(kind, among: installed(kind))
    }

    /// Whether a Pfanne with this engine needs the runtime-libraries component.
    func needsLibraries(engine version: String?) -> Bool {
        PfanneDefaults.needsLibraries(engine: version, engines: installed(.engine))
    }

    /// Whether everything needed to create a working Pfanne is installed: an engine, and
    /// the runtime libraries unless an installed engine brings its own.
    var canCreatePfanne: Bool {
        let engines = installed(.engine)
        return !engines.isEmpty && (!installed(.libraries).isEmpty || engines.contains(where: \.includesRuntimeLibraries))
    }

    /// Why an installed component doesn't work in Schnitzel, if that is known.
    func knownProblem(of component: InstalledComponent) -> String? {
        PfanneDefaults.knownProblem(of: component)
    }

    func loadCatalog(_ source: ComponentSource, force: Bool = false) async {
        guard force || available[source.id] == nil, !loadingCatalogs.contains(source.id) else { return }
        loadingCatalogs.insert(source.id)
        defer { loadingCatalogs.remove(source.id) }
        do {
            let list = try await ReleaseCatalog().available(from: source)
            available[source.id] = list
            catalogErrors[source.id] = nil
            let targets = ComponentUpdates.targets(in: list)
            if source.isDefault, updateTargets[source.kind] != targets[source.kind] {
                updateTargets[source.kind] = targets[source.kind]
                saveUpdateTargets()
            }
            // A version installed from a file that has since been published (same SHA-256)
            // now counts as that download; its name and the Pfannen's pins don't change.
            var changed = false
            for component in list {
                // Best effort: if the note can't be written, the component still works as is.
                if (try? componentStore.recordPublished(component)) != nil { changed = true }
            }
            if changed { reload() }
        } catch {
            catalogErrors[source.id] = error.localizedDescription
        }
    }

    // MARK: Updates

    private static let updateTargetsKey = "updateTargets", lastUpdateCheckKey = "lastUpdateCheck"
    /// Components > "Look for updates once a day".
    static let checksForUpdatesKey = "checksForUpdates"

    /// What there is to download. An update stays in the list until it's installed.
    var updates: [ComponentUpdate] { ComponentUpdates.updates(to: updateTargets, installed: installed) }

    /// Kept between launches, so an update found yesterday still shows without asking again.
    private func saveUpdateTargets() {
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(updateTargets.values)), forKey: Self.updateTargetsKey)
    }

    private func loadUpdateTargets() {
        lastUpdateCheck = UserDefaults.standard.object(forKey: Self.lastUpdateCheckKey) as? Date
        guard let data = UserDefaults.standard.data(forKey: Self.updateTargetsKey),
              let saved = try? JSONDecoder().decode([AvailableComponent].self, from: data) else { return }
        updateTargets = ComponentUpdates.targets(in: saved)
    }

    /// Asks GitHub for the release lists of the default sources. Errors only show in Components.
    func checkForUpdates() async {
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        defer { isCheckingForUpdates = false }
        for source in ComponentUpdates.sources { await loadCatalog(source, force: true) }
        guard ComponentUpdates.sources.allSatisfy({ catalogErrors[$0.id] == nil }) else { return }
        lastUpdateCheck = .now
        UserDefaults.standard.set(lastUpdateCheck, forKey: Self.lastUpdateCheckKey)
    }

    /// Once a day while the app is open, unless switched off. After an error, an hour later.
    func startUpdateChecks() {
        guard updateChecks == nil else { return }
        updateChecks = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let isOn = UserDefaults.standard.object(forKey: Self.checksForUpdatesKey) as? Bool ?? true
                if isOn, -(self.lastUpdateCheck ?? .distantPast).timeIntervalSinceNow >= 24 * 3600 { await self.checkForUpdates() }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// Downloads an update next to the installed versions. No Pfanne changes.
    func install(_ update: ComponentUpdate) async {
        for component in update.components where match(component) == .notInstalled { await download(component) }
    }

    /// How far a download is, from 0 to 1. Nil if none of it is being downloaded.
    func progress(of components: [AvailableComponent]) -> Double? {
        guard components.contains(where: { downloads[$0.id] != nil }) else { return nil }
        let total = components.reduce(0) { $0 + max($1.size, 1) }
        let done = components.reduce(Int64(0)) { sum, component in
            switch downloads[component.id] {
            case .downloading(let received, _): sum + received
            case .verifying, .installing: sum + component.size
            case nil: sum + (match(component) == .sameFile ? component.size : 0)
            }
        }
        return min(Double(done) / Double(total), 1)
    }

    /// The versions a Pfanne could switch to, or nil if it's up to date or the user said Not Now.
    func update(for pfanne: Pfanne) -> ComponentPins? {
        ComponentUpdates.pins(updating: pfanne.settings.pins, to: updateTargets).flatMap { pfanne.settings.skips($0) ? nil : $0 }
    }

    /// What of that has to be downloaded first.
    func missing(for pins: ComponentPins) -> [AvailableComponent] {
        ComponentUpdates.sources.compactMap { updateTargets[$0.kind] }.filter { target in
            pins.version(of: target.kind) == target.version && !installed(target.kind).contains { $0.version == target.version }
        }
    }

    /// Switches a Pfanne to new versions, downloading them first. Applied at its next start;
    /// Roll Back goes back.
    func update(_ pfanne: Pfanne, to pins: ComponentPins) async {
        for component in missing(for: pins) { await download(component) }
        // A download failed (its error is on screen) or is still going on from elsewhere.
        guard missing(for: pins).isEmpty else { return }
        update(pfanne) { settings in
            settings.changePins { $0 = pins }
            settings.skippedUpdate = nil
        }
    }

    var unusedComponents: [InstalledComponent] {
        ComponentUpdates.unused(installed: ComponentKind.allCases.flatMap(installed), pfannen: pfannen.map(\.settings))
    }

    func removeUnusedComponents() {
        for component in unusedComponents { remove(component) }
    }

    func isLoadingCatalog(_ source: ComponentSource) -> Bool {
        loadingCatalogs.contains(source.id)
    }

    // MARK: Components

    func download(_ component: AvailableComponent) async {
        guard downloads[component.id] == nil else { return }
        downloads[component.id] = .downloading(received: 0, total: component.size)
        defer { downloads[component.id] = nil }
        let id = component.id
        do {
            _ = try await ComponentDownloader(store: componentStore).download(component) { [weak self] progress in
                Task { @MainActor in
                    if self?.downloads[id] != nil { self?.downloads[id] = progress }
                }
            }
            reload()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// How a downloadable version relates to what's installed under its name.
    func match(_ component: AvailableComponent) -> ComponentMatch {
        ComponentMatch.match(component, installed: installed(component.kind).first { $0.version == component.version })
    }

    /// "Install from file…": checks the archive, then installs it like a download. An
    /// archive without a SHA256SUMS file waits in `pendingUnverified` for confirmation.
    func installFromFile(_ url: URL, kind: ComponentKind) async {
        guard localInstall == nil else { return }
        localInstall = (kind, "Checking \(url.lastPathComponent)…")
        defer { localInstall = nil }
        do {
            let archive = try await Task.detached { try LocalArchive.inspect(url, kind: kind) }.value
            if archive.checksum == .unverified {
                pendingUnverified = archive
                return
            }
            try await install(archive, confirmedUnverified: false)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Installs the archive in `pendingUnverified` after the user confirmed its SHA-256.
    func confirmPendingUnverified() async {
        guard let archive = pendingUnverified, localInstall == nil else { return }
        pendingUnverified = nil
        localInstall = (archive.kind, "Installing \(archive.fileName)…")
        defer { localInstall = nil }
        do {
            try await install(archive, confirmedUnverified: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func install(_ archive: LocalArchive, confirmedUnverified: Bool) async throws {
        localInstall = (archive.kind, "Installing \(archive.fileName)…")
        _ = try await componentStore.installLocal(archive, confirmedUnverified: confirmedUnverified)
        reload()
    }

    /// Apple's D3DMetal inside this copy of the app, if it has one and this Mac can use it.
    let bundledD3DMetal: BundledD3DMetal? = ProcessInfo.processInfo.isOperatingSystemAtLeast(BundledD3DMetal.minimumMacOS)
        ? BundledD3DMetal.find(inResources: Bundle.main.resourceURL) : nil

    /// The bundled D3DMetal while it isn't installed: Components offers it.
    var d3dMetalToInstall: BundledD3DMetal? {
        guard let bundledD3DMetal, !installed(.d3dMetal).contains(where: { $0.version == bundledD3DMetal.componentVersion }) else { return nil }
        return bundledD3DMetal
    }

    /// Whether to show Apple's license now: once, and not to someone who already has a D3DMetal.
    private(set) var asksAboutD3DMetal = false

    func askAboutD3DMetalIfNeeded() {
        guard let bundled = d3dMetalToInstall, installed(.d3dMetal).isEmpty else { return }
        asksAboutD3DMetal = bundled.choice() == nil
    }

    /// The answer to Apple's license. Accepting installs the bundled D3DMetal; new Pfannen then
    /// use it. Without it Auto graphics are WineD3D, and Components still offers it.
    func answerD3DMetal(accepted: Bool) async {
        asksAboutD3DMetal = false
        guard let bundledD3DMetal else { return }
        do {
            if accepted { _ = try await bundledD3DMetal.install(in: componentStore) }
            try bundledD3DMetal.saveChoice(accepted)
        } catch {
            show(error)
        }
        reload()
    }

    func importD3DMetal(from folder: URL) async {
        do {
            _ = try await D3DMetalImport.importD3DMetal(from: folder, store: componentStore)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importLegacyMetal(from folder: URL) async {
        do {
            let isFirst = installed(.legacyMetal).isEmpty
            let imported = try await LegacyMetalImport.importLegacyMetal(from: folder, store: componentStore)
            reload()
            // Old games use it by themselves from now on. Later versions are chosen under Versions.
            if isFirst {
                for pfanne in pfannen where pfanne.settings.pins.legacyMetal == nil {
                    update(pfanne) { $0.pins.legacyMetal = imported.version }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func usage(of component: InstalledComponent) -> [String] {
        pfanneStore.pfannen(using: component.kind, component.version)
    }

    func remove(_ component: InstalledComponent) {
        do {
            try componentStore.remove(component.kind, component.version, usedBy: usage(of: component))
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Pfannen

    /// Creates a Pfanne with the given engine and the newest graphics components, then
    /// creates its Wine prefix. If Wine can't create a complete prefix, the new Pfanne is
    /// removed again and the reason is shown, so no broken Pfanne is left behind.
    func createPfanne(name: String, engine: String, preset: Recipe? = nil) async -> Pfanne? {
        var created: Pfanne?
        do {
            var pfanne = try pfanneStore.create(name: name, engine: engine)
            created = pfanne
            // The same choice `schnitzel-cli create` makes (PfanneDefaults).
            pfanne.settings.pins = PfanneDefaults.pins(engine: engine) { installed($0) }
            pfanne.settings.wine.highResolutionMode = PfanneDefaults.highResolutionMode
            if let preset {
                preset.apply(to: &pfanne.settings)
                pfanne.settings.preset = preset.id
            }
            try pfanne.save()
            reload()
            selection = .pfanne(pfanne.id)

            busy[pfanne.id] = "Setting up the Windows environment…"
            defer { busy[pfanne.id] = nil }
            try await PfanneSetup(store: componentStore).createPrefix(for: pfanne)
            reload()
            return pfanne
        } catch {
            if let created {
                await discardFailed(created)
            }
            show(error)
            reload()
            return nil
        }
    }

    /// Whether the main window shows the import sheet.
    var showsImport = false

    /// Makes a Pfanne from a copy of a CrossOver bottle or a Sikarugir wrapper. The original is only
    /// read. If anything fails, the copy is removed again.
    func importPfanne(from source: ImportSource, name: String, engine: String) async {
        var created: Pfanne?
        do {
            let found = try source.settings()
            guard !source.isInUse else { throw ImportError.inUse(source.name) }
            var pfanne = try pfanneStore.create(name: name, engine: engine)
            created = pfanne
            pfanne.settings.pins = PfanneDefaults.pins(engine: engine) { installed($0) }
            PrefixImport.apply(found, name: source.name, to: &pfanne.settings)
            try pfanne.save()
            busy[pfanne.id] = "Copying “\(source.name)”…"
            defer { busy[pfanne.id] = nil }
            reload()
            selection = .pfanne(pfanne.id)
            let prefix = pfanne.prefixURL
            try await Task.detached(priority: .userInitiated) { try PrefixImport.copy(source, to: prefix) }.value
            busy[pfanne.id] = "Setting up the Windows environment…"
            try await PfanneSetup(store: componentStore).adoptPrefix(for: pfanne)
            reload()
            await refreshPrograms()
        } catch {
            if let created { await discardFailed(created) }
            show(error)
            reload()
        }
    }

    /// Removes a Pfanne whose setup failed. It only contains what Schnitzel and Wine just
    /// created, so it is deleted rather than moved to the Trash. Its logs are kept.
    private func discardFailed(_ pfanne: Pfanne) async {
        if let runtime = try? WineRuntime.prepare(for: pfanne, store: componentStore) {
            try? await Wine.kill(runtime: runtime)
        }
        try? FileManager.default.removeItem(at: pfanne.url)
    }

    /// Runs Wine's setup again on a Pfanne whose Windows environment is missing or incomplete.
    func repair(_ pfanne: Pfanne) async {
        busy[pfanne.id] = "Repairing the Windows environment…"
        defer { busy[pfanne.id] = nil }
        do {
            try await PfanneSetup(store: componentStore).repairPrefix(for: pfanne)
        } catch {
            show(error)
        }
        reload()
    }

    /// Saves changed settings. They are written into the prefix before the next launch.
    func update(_ pfanne: Pfanne, _ change: (inout PfanneSettings) -> Void) {
        let pfanne = self.pfanne(pfanne.id) ?? pfanne
        var updated = pfanne
        change(&updated.settings)
        guard updated.settings != pfanne.settings else { return }
        do {
            try updated.save()
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Gives a Pfanne another name; also while programs run in it.
    func rename(_ pfanne: Pfanne, to name: String) {
        let pfanne = self.pfanne(pfanne.id) ?? pfanne
        guard name.trimmingCharacters(in: .whitespacesAndNewlines) != pfanne.name else { return }
        do {
            _ = try pfanneStore.rename(pfanne, to: name)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func rollBack(_ pfanne: Pfanne) {
        update(pfanne) { settings in
            if !settings.rollBack() { errorMessage = PfanneError.nothingToRollBack.localizedDescription }
        }
    }

    func moveToTrash(_ pfanne: Pfanne) async {
        do {
            if pfanne.isPrefixCreated, let runtime = try? WineRuntime.prepare(for: pfanne, store: componentStore) {
                try? await Wine.kill(runtime: runtime)
            }
            endStarting(in: pfanne)
            try pfanneStore.moveToTrash(pfanne)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Runs a Windows program the user picked, applying changed settings first. A program
    /// installed in the Pfanne is added to its list if it isn't there yet.
    func run(_ file: URL, in pfanne: Pfanne) async {
        guard busy[pfanne.id] == nil else { return }
        busy[pfanne.id] = "Starting…"
        let remember = await Task.detached { ProgramScanner.entryToRemember(for: file, in: pfanne) }.value
        busy[pfanne.id] = nil
        if let remember {
            update(pfanne) { $0.programList.added.append(remember) }
        }
        do {
            try await start(file, in: pfanne)
        } catch is CancellationError {
        } catch {
            show(error)
        }
        await refreshPrograms()
    }

    // MARK: Winetricks

    /// The pinned Winetricks script inside the app.
    var winetricksScript: URL? { Self.winetricksScript }

    private static var winetricksScript: URL? {
        Bundle.main.resourceURL.map { $0.appending(path: "winetricks/winetricks") }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// What Winetricks can install, read once from the script.
    @ObservationIgnored let winetricksVerbs: [Winetricks.Verb] = {
        guard let script = AppModel.winetricksScript, let text = try? String(contentsOf: script, encoding: .utf8) else { return [] }
        return Winetricks.verbs(inScript: text)
    }()

    /// Whether this Pfanne's engine brings the cabextract Winetricks needs.
    func canUseWinetricks(_ pfanne: Pfanne) -> Bool {
        guard winetricksScript != nil, let runtime = try? WineRuntime.prepare(for: pfanne, store: componentStore) else { return false }
        return Winetricks.engineHasCabextract(runtime)
    }

    /// Installs Winetricks verbs into a Pfanne, after applying its settings (asking to stop
    /// what runs, as a launch does). Throws if Winetricks fails.
    func runWinetricks(_ verbs: [String], in pfanne: Pfanne) async throws {
        guard let script = winetricksScript else { return }
        guard busy[pfanne.id] == nil else { throw CancellationError() }
        busy[pfanne.id] = "Applying settings…"
        let runtime: WineRuntime
        do {
            defer { busy[pfanne.id] = nil }
            try await makeRoomForChanges(in: pfanne)
            busy[pfanne.id] = "Applying settings…"
            runtime = try await PfanneSetup(store: componentStore).applyIfNeeded(to: self.pfanne(pfanne.id) ?? pfanne)
        }
        presetProgress[pfanne.id] = "Installing \(verbs.joined(separator: ", ")) with Winetricks…"
        defer { presetProgress[pfanne.id] = nil }
        let run = try Winetricks.run(verbs, script: script, runtime: runtime)
        var status: Int32 = -1
        for await event in run.events {
            if case .terminated(let code) = event { status = code }
        }
        guard status == 0 else { throw WinetricksError.failed(verbs.joined(separator: ", "), run.log) }
    }

    /// Runs Winetricks from the Pfanne page, showing what went wrong with its log.
    func installWithWinetricks(_ verbs: [String], in pfanne: Pfanne) async {
        do {
            try await runWinetricks(verbs, in: pfanne)
        } catch is CancellationError {
        } catch {
            show(error)
        }
        await refreshPrograms()
    }

    // MARK: Presets

    /// Makes a Pfanne with the preset's settings, then downloads and runs its launchers'
    /// installers in order, each silently, and starts the launchers that ask for it.
    /// The user does the rest (signing in, installing the game), as the preset's steps say.
    func install(_ preset: Recipe, name: String, engine: String) async {
        if preset.needsD3DMetal && installed(.d3dMetal).isEmpty {
            show(PresetInstallError.needsD3DMetal)
            return
        }
        guard let pfanne = await createPfanne(name: name, engine: engine, preset: preset) else { return }
        presetProgress[pfanne.id] = "Getting ready…"
        defer { presetProgress[pfanne.id] = nil }
        do {
            // Extras first: launchers and games may need them (Visual C++ runtimes, fonts).
            if !preset.dependencies.isEmpty {
                try await runWinetricks(preset.dependencies, in: pfanne)
            }
            for (launcher, installer) in recipes.installers(for: preset) {
                presetProgress[pfanne.id] = "Downloading \(launcher.name)…"
                let file = try await PresetInstall.download(installer) { [weak self] fraction in
                    Task { @MainActor in
                        guard self?.presetProgress[pfanne.id]?.hasPrefix("Downloading") == true else { return }
                        self?.presetProgress[pfanne.id] = "Downloading \(launcher.name)… \(Int(fraction * 100))%"
                    }
                }
                presetProgress[pfanne.id] = "Installing \(launcher.name)…"
                // Returns when the installer's first process exits; some go on in others.
                try await start(file, arguments: installer.arguments, in: pfanne)
                try await PresetInstall.waitUntilDone(installer, in: pfanne)
                if installer.startAfterInstall, let program = WindowsPath.url(for: installer.installs, in: pfanne) {
                    presetProgress[pfanne.id] = "Starting \(launcher.name)…"
                    Task { try? await start(program, in: pfanne) }
                    // Lets that start write its settings before the next installer runs.
                    try await Task.sleep(for: .seconds(1))
                    while busy[pfanne.id] != nil { try await Task.sleep(for: .milliseconds(200)) }
                }
            }
        } catch is CancellationError {
        } catch {
            show(error)
        }
        await refreshPrograms()
    }

    struct StopQuestion {
        let title: String
        let message: String
        let confirm: String
        var isDestructive = false
        fileprivate let answer: CheckedContinuation<Bool, Never>
    }

    func answerStopQuestion(_ canStop: Bool) {
        guard let question = stopQuestion else { return }
        stopQuestion = nil
        question.answer.resume(returning: canStop)
    }

    /// Only one question at a time: if another is already on screen, the answer is no.
    private func ask(title: String, message: String, confirm: String, isDestructive: Bool = false) async -> Bool {
        guard stopQuestion == nil else { return false }
        return await withCheckedContinuation { answer in
            stopQuestion = StopQuestion(title: title, message: message, confirm: confirm, isDestructive: isDestructive, answer: answer)
        }
    }

    /// Changed settings are written when nothing runs in the Pfanne. If something does, asks
    /// whether to stop it. Throws `CancellationError` if the user doesn't want to.
    private func makeRoomForChanges(in pfanne: Pfanne) async throws {
        let setup = PfanneSetup(store: componentStore), programs = programs[pfanne.id] ?? []
        guard pfanne.isPrefixCreated else { return }
        let (activity, sameSync) = await Task.detached {
            let running = WineProcess.all().filter { $0.runs(in: pfanne) }
            return (PfanneActivity(processes: running, programs: programs, in: pfanne), running.allSatisfy { $0.usesSync(of: pfanne.settings) })
        }.value
        guard try !sameSync || setup.needsApplying(to: pfanne) else { return }
        guard activity.hasPrograms else {
            // Only Windows' own services are left. They'd keep the old sync method in use.
            if !sameSync { try await Wine.kill(runtime: try WineRuntime.prepare(for: pfanne, store: componentStore)) }
            return
        }

        let names = programs.filter { activity.programs[$0.id] != nil }.map(\.name) + activity.others
        let canStop = await ask(
            title: "Stop everything in “\(pfanne.name)” first?",
            message: "Its settings changed, and they can only be applied while nothing runs in it."
                + (names.isEmpty ? "" : " Still running: \(names.formatted(.list(type: .and))).")
                + " Anything you haven't saved in those programs is lost.",
            confirm: "Stop and Continue")
        guard canStop else { throw CancellationError() }
        busy[pfanne.id] = "Stopping programs…"
        try await Wine.kill(runtime: try WineRuntime.prepare(for: pfanne, store: componentStore))
    }

    /// Starts `file` and waits until it exits.
    private func start(_ file: URL, arguments: [String] = [], in pfanne: Pfanne) async throws {
        let name = file.lastPathComponent
        let pfanne = self.pfanne(pfanne.id) ?? pfanne
        // One at a time: two starts writing settings into the same Pfanne would collide.
        guard busy[pfanne.id] == nil else { throw CancellationError() }
        busy[pfanne.id] = "Applying settings…"
        let runtime: WineRuntime
        do {
            defer { busy[pfanne.id] = nil }
            // Every game gets its own graphics, and 32-bit ones faster x87.
            if let detected = await Task.detached(operation: { DetectedGraphics.refreshed(for: pfanne) }).value {
                update(pfanne) { $0.detected = detected }
            }
            let pfanne = self.pfanne(pfanne.id) ?? pfanne
            try await makeRoomForChanges(in: pfanne)
            busy[pfanne.id] = "Applying settings…"
            // Throws `needsRepair` if the prefix is missing or incomplete.
            runtime = try await PfanneSetup(store: componentStore).applyIfNeeded(to: pfanne)
        }

        for reference in starting.keys where reference.pfanne == pfanne.id { starting[reference]?.restart() }
        running[pfanne.id, default: []].append(name)
        defer {
            if let index = running[pfanne.id]?.firstIndex(of: name) { running[pfanne.id]?.remove(at: index) }
        }
        // Output goes to the run's log file. Many games exit with a non-zero status
        // normally, so the exit status is only recorded there, not shown as an error.
        for await _ in try await Wine.runProgram(at: file, arguments: arguments, runtime: runtime).events {}
    }

    private func endStarting(in pfanne: Pfanne) {
        starting = starting.filter { $0.key.pfanne != pfanne.id }
    }

    // MARK: Stopping

    /// Asks everything in the Pfanne to quit, as Windows does when it shuts down.
    func stopAll(in pfanne: Pfanne) async {
        guard canStopAll(in: pfanne) else { return }
        endStarting(in: pfanne)
        stoppingAll.insert(pfanne.id)
        // Nothing can be started meanwhile: it would be ended halfway.
        busy[pfanne.id] = "Asking programs to quit…"
        defer {
            stoppingAll.remove(pfanne.id)
            busy[pfanne.id] = nil
        }
        let store = componentStore
        do {
            // Waits for as long as a program asks whether to save. Force Quit All ends that too.
            // If a program refuses, the user told it to; it simply keeps running.
            try await Task.detached { _ = try await ProgramControl.quitAll(in: pfanne, store: store) }.value
        } catch {
            show(error)
        }
        _ = await checkProcesses()
    }

    /// Ends everything in the Pfanne at once, after asking.
    func forceQuitAll(in pfanne: Pfanne) async {
        guard await ask(title: "Force quit everything in “\(pfanne.name)”?",
                        message: "Every program in this \(SchnitzelInfo.pfanneSingular) ends at once. Anything you haven't saved is lost.",
                        confirm: "Force Quit All", isDestructive: true) else { return }
        endStarting(in: pfanne)
        let store = componentStore
        await Task.detached { await ProgramControl.forceQuitAll(in: pfanne, store: store) }.value
        _ = await checkProcesses()
    }

    /// Asks one program to quit.
    func stop(_ program: InstalledProgram, in pfanne: Pfanne) async {
        let reference = ProgramReference(pfanne: pfanne.id, program: program.id)
        guard stopping[reference] == nil else { return }
        starting[reference] = nil
        stopping[reference] = .now
        let programs = programs[pfanne.id] ?? [], store = componentStore
        do {
            let asked = try await Task.detached {
                try await ProgramControl.quit(program, among: programs, in: pfanne, store: store)
            }.value
            if !asked { stopping[reference] = nil }
        } catch {
            stopping[reference] = nil
            show(error)
        }
        _ = await checkProcesses()
    }

    /// Ends one program at once, after asking.
    func forceQuit(_ program: InstalledProgram, in pfanne: Pfanne) async {
        guard await ask(title: "Force quit “\(program.name)”?", message: "It ends at once. Anything you haven't saved in it is lost.",
                        confirm: "Force Quit", isDestructive: true) else { return }
        let reference = ProgramReference(pfanne: pfanne.id, program: program.id)
        starting[reference] = nil
        let programs = programs[pfanne.id] ?? []
        await Task.detached { ProgramControl.forceQuit(program, among: programs, in: pfanne) }.value
        _ = await checkProcesses()
    }

    /// The same for a running program that isn't in the list, such as an installer.
    func stop(other name: String, in pfanne: Pfanne) async {
        let programs = programs[pfanne.id] ?? []
        await Task.detached { ProgramControl.quit(other: name, among: programs, in: pfanne) }.value
        _ = await checkProcesses()
    }

    func forceQuit(other name: String, in pfanne: Pfanne) async {
        guard await ask(title: "Force quit “\(name)”?", message: "It ends at once. If it's installing something, that may be left incomplete.",
                        confirm: "Force Quit", isDestructive: true) else { return }
        let programs = programs[pfanne.id] ?? []
        await Task.detached { ProgramControl.forceQuit(other: name, among: programs, in: pfanne) }.value
        _ = await checkProcesses()
    }

    func openDriveC(of pfanne: Pfanne) {
        NSWorkspace.shared.open(pfanne.driveC)
    }

    func showLatestLog(of pfanne: Pfanne) {
        if let log = RunLog.latest(for: pfanne) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            try? FileManager.default.createDirectory(at: pfanne.logsFolder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(pfanne.logsFolder)
        }
    }

    // MARK: Installed programs

    enum ProgramState: Equatable {
        case idle
        case starting(since: Date)
        case running
        /// Asked to quit, but still there.
        case stopping

        /// Whether there is something to open, stop or force quit.
        var isActive: Bool { self != .idle }
    }

    func state(of program: InstalledProgram, in pfanne: Pfanne) -> ProgramState {
        let reference = ProgramReference(pfanne: pfanne.id, program: program.id)
        if let start = starting[reference] { return .starting(since: start.since) }
        guard activity[pfanne.id]?.programs[program.id]?.isEmpty == false else { return .idle }
        return stopping[reference] != nil || stoppingAll.contains(pfanne.id) ? .stopping : .running
    }

    /// The programs to show for a Pfanne.
    func visiblePrograms(in pfanne: Pfanne) -> [InstalledProgram] {
        (programs[pfanne.id] ?? []).filter { !$0.isHidden }
    }

    func program(_ reference: ProgramReference) -> InstalledProgram? {
        programs[reference.pfanne]?.first { $0.id == reference.program }
    }

    /// Whether anything runs in the Pfanne, so Stop All has something to stop.
    func isActive(_ pfanne: Pfanne) -> Bool {
        activity[pfanne.id]?.isActive == true || running[pfanne.id]?.isEmpty == false
    }

    /// The Pfanne the window is about: the selected one, or the one the selected program is in.
    var currentPfanne: Pfanne? {
        switch selection {
        case .pfanne(let id): pfanne(id)
        case .program(let reference): pfanne(reference.pfanne)
        default: nil
        }
    }

    func canStopAll(in pfanne: Pfanne) -> Bool {
        isActive(pfanne) && busy[pfanne.id] == nil && !stoppingAll.contains(pfanne.id)
    }

    /// File names of running programs that aren't in the Pfanne's list, such as installers.
    func otherRunning(in pfanne: Pfanne) -> [String] {
        let listed = Set((programs[pfanne.id] ?? []).flatMap { program -> [String] in
            var names = [program.executable?.lastPathComponent]
            if case .file(let file) = program.launch { names.append(file.lastPathComponent) }
            return names.compactMap { $0?.lowercased() }
        })
        let others = activity[pfanne.id]?.others ?? []
        // Programs Schnitzel itself waits for, for the moment before the process list has them.
        let waiting = (running[pfanne.id] ?? []).filter { name in
            !listed.contains(name.lowercased()) && !others.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
        return others + waiting
    }

    /// Starts a program from the list and shows it as starting until its window appears. One
    /// that already runs comes to the front instead.
    func launch(_ program: InstalledProgram, in pfanne: Pfanne) async {
        let reference = ProgramReference(pfanne: pfanne.id, program: program.id)
        guard starting[reference] == nil, busy[pfanne.id] == nil else { return }
        let state = state(of: program, in: pfanne)
        if state.isActive {
            if await bringToFront(program, in: pfanne) { return }
            // It's on its way out; starting it again now would get in its way.
            if state == .stopping { return }
            // Launchers that were closed to the tray have no window. Started again, they open
            // it, but behind Schnitzel: macOS lets only the app in front hand that over.
            if program.isLauncher { Task { await bringToFrontOnceOpen(program, in: pfanne) } }
        } else {
            starting[reference] = StartingProgram(program)
        }
        update(pfanne) { $0.programList.lastStarted[program.id] = .now }
        do {
            switch program.launch {
            case .file(let file):
                try await start(file, in: pfanne)
            case .steam(let appID, let steam):
                // What Steam's own desktop shortcuts open. Unlike `-applaunch` it lets Steam
                // ask which version to play (Halo without anti-cheat, for example).
                try await start(steam, arguments: ["steam://rungameid/\(appID)"], in: pfanne)
            }
        } catch is CancellationError {
            starting[reference] = nil
        } catch {
            starting[reference] = nil
            show(error)
        }
        await refreshPrograms()
    }

    /// Brings a running program's windows to the front, also hidden and minimized ones.
    /// Returns false if it should be started again instead: it has no window, or it's a launcher
    /// that closed its window to the tray.
    private func bringToFront(_ program: InstalledProgram, in pfanne: Pfanne) async -> Bool {
        let (onScreen, all) = await windowOwners(of: program, in: pfanne)
        guard let app = (onScreen.sorted() + all.sorted()).lazy
            .compactMap({ NSRunningApplication(processIdentifier: $0) }).first(where: { $0.activationPolicy == .regular }) else { return false }
        if app.isHidden { app.unhide() }
        NSApp.yieldActivation(to: app)
        app.activate(from: .current, options: .activateAllWindows)
        // What a click on its Dock icon sends: Wine then opens a minimized window again.
        guard onScreen.isEmpty else { return true }
        ProgramWindows.reopen(app.processIdentifier)
        guard program.isLauncher else { return true }
        // A window closed to the tray still exists, like a minimized one, but doesn't come back
        // this way. One in another space takes a moment until macOS has switched there.
        for _ in 0..<6 {
            try? await Task.sleep(for: .milliseconds(250))
            if await !windowOwners(of: program, in: pfanne).onScreen.isEmpty { return true }
        }
        return false
    }

    /// The program's processes with a window on screen, and those with any window.
    private func windowOwners(of program: InstalledProgram, in pfanne: Pfanne) async -> (onScreen: Set<Int32>, all: Set<Int32>) {
        let programs = programs[pfanne.id] ?? []
        return await Task.detached {
            let processes = PfanneActivity(processes: WineProcess.all(), programs: programs, in: pfanne).programs[program.id] ?? []
            return (processes.intersection(ProgramWindows.owners()), processes.intersection(ProgramWindows.owners(onScreenOnly: false)))
        }.value
    }

    /// Waits for a launcher that was asked for its window, then brings that to the front.
    private func bringToFrontOnceOpen(_ program: InstalledProgram, in pfanne: Pfanne) async {
        for _ in 0..<30 {
            try? await Task.sleep(for: .milliseconds(500))
            // The user has moved on to something else.
            guard NSApp.isActive else { return }
            if await !windowOwners(of: program, in: pfanne).onScreen.isEmpty {
                _ = await bringToFront(program, in: pfanne)
                return
            }
        }
    }

    /// Looks for installed programs in every Pfanne.
    func refreshPrograms() async {
        let pfannen = pfannen
        let (found, graphics) = await Task.detached(priority: .userInitiated) {
            let found = Dictionary(uniqueKeysWithValues: pfannen.map { pfanne in
                let programs = ProgramScanner.programs(in: pfanne)
                return (pfanne.id, (programs, DetectedGraphics.find(among: programs, known: pfanne.settings.detected)))
            })
            let files = Set(found.values.flatMap(\.0).filter { !$0.isLauncher }.compactMap(\.executable))
            return (found, files.reduce(into: [URL: GameGraphics]()) { $0[$1] = DetectedGraphics.graphics(of: $1) })
        }.value
        // Settings may have changed meanwhile; their own refresh follows.
        guard pfannen == self.pfannen else { return }
        let programs = found.mapValues(\.0), detected = found.mapValues(\.1)
        if programs != self.programs { self.programs = programs }
        if detected != self.detected { self.detected = detected }
        if graphics != gameGraphics { gameGraphics = graphics }
        if case .program(let reference) = selection, program(reference) == nil || program(reference)?.isHidden == true {
            selection = .pfanne(reference.pfanne)
        }
    }

    func setHidden(_ hidden: Bool, _ program: InstalledProgram, in pfanne: Pfanne) {
        update(pfanne) { settings in
            if hidden { settings.programList.hidden.insert(program.id) } else { settings.programList.hidden.remove(program.id) }
        }
        // At once, not only after the next look through the Pfanne's files.
        if let index = programs[pfanne.id]?.firstIndex(where: { $0.id == program.id }) { programs[pfanne.id]?[index].isHidden = hidden }
        if hidden, selection == .program(ProgramReference(pfanne: pfanne.id, program: program.id)) { selection = .pfanne(pfanne.id) }
    }

    /// The Pfanne's settings with what was found in its programs since they were last saved.
    private func settingsAtNextStart(of pfanne: Pfanne) -> PfanneSettings {
        var settings = pfanne.settings
        if let detected = detected[pfanne.id] { settings.detected = detected }
        return settings
    }

    /// What a program draws with the next time it starts, or nil if a component is missing.
    func graphics(of program: InstalledProgram, in pfanne: Pfanne) -> String? {
        guard let executable = program.executable else { return pfanne.graphicsInUse }
        let settings = settingsAtNextStart(of: pfanne)
        if settings.drawsWithLegacyMetal(executable.lastPathComponent) { return ComponentKind.legacyMetal.displayName }
        if settings.drawsWithDXMT(executable.lastPathComponent) { return ComponentKind.dxmt.displayName }
        return settings.drawsWithDXVK(executable.lastPathComponent) == true ? "DXVK" : ownGraphics(of: program, in: pfanne)
    }

    /// The same with its version, for a compatibility report: "D3DMetal 3.0".
    func graphicsWithVersion(of program: InstalledProgram, in pfanne: Pfanne) -> String? {
        guard let name = graphics(of: program, in: pfanne) else { return nil }
        let kinds: [ComponentKind] = [.legacyMetal, .dxmt, .d3dMetal, .dxvk]
        guard let kind = kinds.first(where: { $0.displayName == name }),
              let version = pfanne.settings.pins.version(of: kind) else { return name }
        return ComponentUpdates.title(version, kind: kind)
    }

    /// Whether LegacyMetal is worth offering for a program: a version is installed whose DLLs are
    /// for the kind of DirectX the program uses.
    func offersLegacyMetal(for program: InstalledProgram, in pfanne: Pfanne) -> Bool {
        let installed = installed(.legacyMetal)
        let component = installed.first { $0.version == pfanne.settings.pins.legacyMetal } ?? installed.first
        guard let dlls = component?.manifest.dlls else { return false }
        return program.executable.flatMap { gameGraphics[$0] }?.couldUse(dlls) ?? true
    }

    /// Whether to offer faster x87 for a program: a 32-bit one, and an engine that can do it.
    func offersFastMath(for program: InstalledProgram, in pfanne: Pfanne) -> Bool {
        guard let file = program.executable else { return false }
        return engineHasFastMath(pfanne) && (gameGraphics[file]?.is32Bit == true || hasFastMath(file.lastPathComponent, in: pfanne))
    }

    func hasFastMath(_ file: String, in pfanne: Pfanne) -> Bool {
        settingsAtNextStart(of: pfanne).hasFastMath(file)
    }

    func engineHasFastMath(_ pfanne: Pfanne) -> Bool {
        installed(.engine).first { $0.version == pfanne.settings.pins.engine }?.hasFastMath == true
    }

    /// Sets a program's graphics. The first one that gets LegacyMetal also gives the Pfanne its
    /// version, the newest.
    func setGraphicsChoice(_ choice: ProgramGraphics?, for file: String, in pfanne: Pfanne) {
        let newest = installed(.legacyMetal).first?.version
        update(pfanne) { settings in
            settings.setGraphicsChoice(choice, for: file)
            // Not `changePins`: Roll Back should still go back to the last change of a version.
            if choice == .legacyMetal, settings.pins.legacyMetal == nil { settings.pins.legacyMetal = newest }
        }
    }

    /// What it draws with when it doesn't get DXVK for itself: a DirectX 9 game in a D3DMetal
    /// Pfanne really uses WineD3D.
    func ownGraphics(of program: InstalledProgram, in pfanne: Pfanne) -> String? {
        guard let resolved = try? ResolvedGraphics.resolve(layer: pfanne.settings.graphics.layer, pins: pfanne.settings.pins),
              resolved.defaultSlot == .builtin, let game = program.executable.flatMap({ gameGraphics[$0] })
        else { return pfanne.graphicsInUse }
        return game.builtin(for: resolved.provider).pretty()
    }

    func setLauncher(_ isLauncher: Bool, _ program: InstalledProgram, in pfanne: Pfanne) {
        update(pfanne) { $0.programList.launchers[program.id] = isLauncher }
    }

    /// Adds a program to the list without running it.
    func addToList(_ file: URL, in pfanne: Pfanne) {
        let entry = ProgramScanner.entry(for: file, in: pfanne)
        let id = ProgramScanner.program(at: file, in: pfanne).id
        update(pfanne) { settings in
            settings.programList.hidden.remove(id)
            if !settings.programList.added.contains(where: { $0.path == entry.path }) { settings.programList.added.append(entry) }
        }
    }

    /// Takes a program off the list that was added by hand or remembered. Its files stay.
    func removeFromList(_ program: InstalledProgram, in pfanne: Pfanne) {
        update(pfanne) { settings in
            settings.programList.added.removeAll { entry in
                let file = entry.path.hasPrefix("/") ? URL(filePath: entry.path) : WindowsPath.url(for: entry.path, in: pfanne)
                return file.map { ProgramScanner.program(at: $0, in: pfanne).id == program.id } ?? false
            }
            settings.programList.hidden.remove(program.id)
            settings.programList.launchers[program.id] = nil
            settings.programList.lastStarted[program.id] = nil
        }
    }

    // MARK: What's running

    /// Watches the process list for as long as the app runs.
    func startMonitoring() {
        guard monitor == nil else { return }
        monitor = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self else { return }
                let changed = await self.checkProcesses()
                // An installer, or Steam, may have added programs.
                if changed || (round % 5 == 0 && self.activity.values.contains(where: \.isActive)) {
                    await self.refreshPrograms()
                }
                round += 1
                let quick = NSApp.isActive || !self.starting.isEmpty
                try? await Task.sleep(for: .seconds(quick ? 2 : 10))
            }
        }
    }

    /// Returns whether a program started or exited.
    private func checkProcesses() async -> Bool {
        let pfannen = pfannen, programs = programs, needsWindows = !starting.isEmpty
        let (found, windows) = await Task.detached {
            let processes = WineProcess.all()
            var found: [Pfanne.ID: PfanneActivity] = [:]
            if !processes.isEmpty {
                for pfanne in pfannen {
                    let activity = PfanneActivity(processes: processes, programs: programs[pfanne.id] ?? [], in: pfanne)
                    if activity.isActive { found[pfanne.id] = activity }
                }
            }
            return (found, needsWindows ? ProgramWindows.owners() : [])
        }.value
        let changed = found != activity
        if changed { activity = found }
        // While settings are applied, or the user is asked first, nothing has been started yet.
        for reference in starting.keys where busy[reference.pfanne] == nil {
            let processes = found[reference.pfanne]?.programs[reference.program] ?? []
            let isOver = starting[reference]?.update(hasProcess: !processes.isEmpty, hasWindow: !processes.isDisjoint(with: windows))
            if isOver == true { starting[reference] = nil }
        }
        // Gone, or it didn't want to quit: then it's simply running again.
        for (reference, since) in stopping
        where found[reference.pfanne]?.programs[reference.program]?.isEmpty != false || Date.now.timeIntervalSince(since) >= 15 {
            stopping[reference] = nil
        }
        return changed
    }
}

/// Which processes show a window right now.
private enum ProgramWindows {
    /// Wine also keeps small hidden windows; a program's real one is on screen and larger.
    /// Reading owners and sizes needs no screen recording permission (titles would).
    /// Without `onScreenOnly` also minimized windows, and those in other spaces.
    static func owners(onScreenOnly: Bool = true) -> Set<Int32> {
        let options: CGWindowListOption = onScreenOnly ? [.optionOnScreenOnly, .excludeDesktopElements] : [.optionAll, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(windows.compactMap { window in
            guard let bounds = window[kCGWindowBounds as String] as? [String: Double],
                  bounds["Width"] ?? 0 >= 120, bounds["Height"] ?? 0 >= 80 else { return nil }
            return window[kCGWindowOwnerPID as String] as? Int32
        })
    }

    /// Sends the event a click on the program's Dock icon sends.
    static func reopen(_ pid: Int32) {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                                           targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        _ = try? event.sendEvent(options: .noReply, timeout: 1)
    }
}
