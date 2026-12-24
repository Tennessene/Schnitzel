//
//  PfannePage.swift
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

import SchnitzelKit
import SwiftUI

/// A Pfanne's page: what's installed in it, then its settings.
struct PfannePage: View {
    @Environment(AppModel.self) private var model
    let pfanne: Pfanne
    @State private var confirmingTrash = false
    @State private var choosingProgram = false
    @State private var choosingExtras = false
    @State private var showingHidden = false
    @State private var showingVersions = false

    var body: some View {
        let busy = model.busy[pfanne.id]
        let state = pfanne.prefixState
        let canRun = state == .ready && busy == nil
        VStack(spacing: 0) {
            PageHeader(title: pfanne.name,
                       subtitle: "\(pfanne.settings.wine.windowsVersion.pretty()), graphics on \(pfanne.graphicsSummary)") {
                Button { model.openDriveC(of: pfanne) } label: { PillLabel("C: Drive", .folder) }
                    .help("Open this \(SchnitzelInfo.pfanneSingular)'s C: drive in Finder")
                    .disabled(!canRun)
                Button { model.showLatestLog(of: pfanne) } label: { PillLabel("Show Log", .document) }
                    .help("Show the log of the last program that ran")
                Button { Task { await model.stopAll(in: pfanne) } } label: {
                    PillLabel(model.stoppingAll.contains(pfanne.id) ? "Stopping…" : "Stop All", .stop)
                }
                .help("Ask every program in this \(SchnitzelInfo.pfanneSingular) to quit")
                .disabled(!model.canStopAll(in: pfanne))
                if model.isActive(pfanne) {
                    Button { Task { await model.forceQuitAll(in: pfanne) } } label: { PillLabel("Force Quit All", .close) }
                        .help("End every program in this \(SchnitzelInfo.pfanneSingular) at once, without saving")
                }
                MoreMenu(label: "More") {
                    Button("Rename…") { model.renaming = pfanne.id }
                    Divider()
                    Button("Run Program…") { runProgram() }.disabled(!canRun)
                    Button("Add Program to List…") { addProgram() }.disabled(state != .ready)
                    Button(model.canUseWinetricks(pfanne) ? "Install Extras with Winetricks…" : "Install Extras with Winetricks (needs engine 26.3.0-9 or later)") {
                        choosingExtras = true
                    }
                    .disabled(!canRun || !model.canUseWinetricks(pfanne))
                    if preset != nil, pfanne.settings.presetHidden {
                        Button("Show Preset Steps") { model.update(pfanne) { $0.presetHidden = false; $0.presetCollapsed = false } }
                    }
                    Divider()
                    Button("Move to Trash…", role: .destructive) { confirmingTrash = true }.disabled(busy != nil)
                }
            }
            .buttonStyle(.pill)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if state != .ready, busy == nil { repairSection(state) }
                    if state == .ready, let pins = model.update(for: pfanne) { updateSection(pins) }
                    if let progress = model.presetProgress[pfanne.id] {
                        PageSection {
                            HStack(spacing: 10) {
                                Spinner().foregroundStyle(Palette.accentText)
                                Text(progress).font(.system(size: 13)).foregroundStyle(Palette.text)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 15)
                            .frame(minHeight: 42)
                        }
                    }
                    programsSection(canRun: canRun, busy: busy)
                    if let recipe = preset, !pfanne.settings.presetHidden {
                        presetSection(recipe)
                    }
                    settingsSection
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background { Color.clear.sheet(isPresented: $choosingProgram) { RunProgramSheet(pfanne: pfanne) } }
        .background { Color.clear.sheet(isPresented: $choosingExtras) { WinetricksSheet(pfanne: pfanne) } }
        .designDialog(isPresented: $confirmingTrash, title: "Move “\(pfanne.name)” to the Trash?",
                      message: "Everything installed in it goes with it. You can get it back from the Trash until you empty it.") {
            Button("Cancel") { confirmingTrash = false }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Move to Trash") {
                confirmingTrash = false
                Task { await model.moveToTrash(pfanne) }
            }
            .buttonStyle(.destructivePill)
        }
    }

    // MARK: Repair

    private func repairSection(_ state: Pfanne.PrefixState) -> some View {
        PageSection {
            WarningRow("This \(SchnitzelInfo.pfanneSingular)'s Windows environment is missing or incomplete. \(PfanneSetup.describe(state))")
            SettingRow(title: "Repair runs Wine's setup again.", note: "Files already in its C: drive are kept.") {
                Button("Show Log") { model.showLatestLog(of: pfanne) }.buttonStyle(.pill)
                Button("Repair") { Task { await model.repair(pfanne) } }.buttonStyle(.primaryPill)
            }
        }
    }

    // MARK: Programs

    private func programsSection(canRun: Bool, busy: String?) -> some View {
        let all = model.programs[pfanne.id] ?? []
        let hidden = all.filter(\.isHidden), shown = all.filter { !$0.isHidden }
        return PageSection(title: "Programs") {
            if let busy {
                HStack(spacing: 8) {
                    Spinner().foregroundStyle(Palette.accentText)
                    Text(busy).font(.system(size: 13)).foregroundStyle(Palette.text)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 15)
                .frame(height: 42)
            }
            ForEach(shown) { program in
                ProgramRow(program: program, pfanne: pfanne, canLaunch: canRun)
            }
            ForEach(model.otherRunning(in: pfanne), id: \.self) { name in
                SettingRow(title: name) { RunningLabel().font(.system(size: 12)) }
                    .contentShape(.rect)
                    .contextMenu {
                        Button("Stop") { Task { await model.stop(other: name, in: pfanne) } }
                        Button("Force Quit…") { Task { await model.forceQuit(other: name, in: pfanne) } }
                    }
            }
            HStack(spacing: 8) {
                Text(all.isEmpty
                     ? "Nothing installed yet. Run an installer, and what it installs shows up here."
                     : "Something else? Run any Windows program or installer in this \(SchnitzelInfo.pfanneSingular).")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.secondary)
                Spacer(minLength: 0)
                Button("Run Program…") { runProgram() }.disabled(!canRun)
            }
            .buttonStyle(.pill)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            if !hidden.isEmpty {
                hiddenHeading(hidden.count)
                if showingHidden {
                    ForEach(hidden) { program in HiddenProgramRow(program: program, pfanne: pfanne) }
                }
            }
        }
    }

    /// Opens the list of hidden programs, which is the way to get them back.
    private func hiddenHeading(_ count: Int) -> some View {
        Button { showingHidden.toggle() } label: {
            HStack(spacing: 6) {
                Icon(showingHidden ? .chevronDown : .chevronRight, size: 13, stroke: 2.4).foregroundStyle(Palette.secondary)
                Text("Hidden programs").font(.system(size: 13)).foregroundStyle(Palette.text)
                Spacer(minLength: 0)
                Text("\(count)").font(.system(size: 13)).foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 15)
            .frame(height: 42)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(showingHidden ? "open" : "closed")
    }

    private func runProgram() { choosingProgram = true }

    private func addProgram() {
        let url = ProgramPanel.choose(
            title: "Add a program to \(pfanne.name)",
            message: "Choose a Windows program to show in the list. It isn't started or moved.",
            prompt: "Add", startIn: pfanne.driveC)
        if let url { model.addToList(url, in: pfanne) }
    }

    // MARK: Preset

    /// The preset this Pfanne was made from, if this copy of Schnitzel still has it.
    private var preset: Recipe? {
        pfanne.settings.preset.flatMap(model.recipes.recipe)
    }

    /// The preset's steps and notes, folded into one line once the user doesn't need them.
    private func presetSection(_ recipe: Recipe) -> some View {
        let collapsed = pfanne.settings.presetCollapsed
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    model.update(pfanne) { $0.presetCollapsed.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Icon(collapsed ? .chevronRight : .chevronDown, size: 13, stroke: 2.4).foregroundStyle(Palette.secondary)
                        Text("Preset: \(recipe.name)").font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.text)
                        RatingLabel(rating: recipe.rating)
                        Spacer(minLength: 0)
                        if collapsed {
                            Text("Steps and notes").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(collapsed ? "Show the preset's steps and notes" : "Fold the preset's steps and notes into one line")
                .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
                Button("Hide") { model.update(pfanne) { $0.presetHidden = true } }
                    .buttonStyle(.pill)
                    .help("Remove the preset's steps and notes from this page. More > Show Preset Steps brings them back.")
            }
            .padding(.horizontal, 2)
            if !collapsed {
                PresetText(recipe: recipe, book: model.recipes)
            }
        }
    }

    // MARK: Update

    /// Newer versions this Pfanne could use. It never changes on its own.
    private func updateSection(_ pins: ComponentPins) -> some View {
        let changed = [ComponentKind.engine, .dxvk, .dxmt].filter { pins.version(of: $0) != pfanne.settings.pins.version(of: $0) }
        // "Wine engine and DXVK 26.3.0-11": the two are released together.
        let versions = Dictionary(grouping: changed) { ComponentUpdates.shortName(pins.version(of: $0) ?? "") }
        let names = versions.sorted { changed.firstIndex(of: $0.value[0])! < changed.firstIndex(of: $1.value[0])! }.map { version, kinds in
            "\(kinds.map { $0 == .engine ? "Wine engine" : $0.displayName }.formatted(.list(type: .and))) \(version)"
        }
        let missing = model.missing(for: pins)
        let size = missing.isEmpty ? "" : "Downloads \(ByteCountFormatter.string(fromByteCount: missing.reduce(0) { $0 + $1.size }, countStyle: .file)). "
        return PageSection(title: "Update available") {
            SettingRow(title: names.formatted(.list(type: .and)),
                       note: "\(size)Used the next time a program starts. Roll Back under Versions goes back.") {
                if let progress = model.progress(of: missing) {
                    ProgressView(value: progress).tint(Palette.accent).frame(width: 120)
                } else {
                    Button("Not Now") { model.update(pfanne) { $0.skippedUpdate = pins } }.buttonStyle(.pill)
                    Button("Update") { Task { await model.update(pfanne, to: pins) } }.buttonStyle(.primaryPill)
                        .disabled(model.busy[pfanne.id] != nil)
                }
            }
        }
    }

    // MARK: Settings

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            PageSection(title: "Settings") {
                SettingRow(title: "Graphics", note: graphicsNote) {
                    // On Auto every game has its own; its page says which.
                    if pfanne.settings.graphics.layer != .auto, let inUse = pfanne.graphicsInUse { Text("Using \(inUse)").font(.system(size: 13)).foregroundStyle(Palette.secondary) }
                    PopUp(title: "Graphics", selection: binding(\.graphics.layer), options: GraphicsLayer.allCases.map { ($0, $0.pretty()) })
                        .help("Auto is best for nearly everything. A single game can be changed on its own page.")
                }
                SettingRow(title: "Sync") {
                    Segments(title: "Sync", selection: binding(\.wine.enhancedSync), options: [.msync, .esync, .none].map { ($0, $0.pretty()) })
                }
                SettingRow(title: "Windows version") {
                    PopUp(title: "Windows version", selection: binding(\.wine.windowsVersion),
                          options: WinVersion.allCases.reversed().map { ($0, $0.pretty()) })
                }
                toggle("High Resolution Mode", \.wine.highResolutionMode)
                toggle("DLSS", \.metal.dlssEnabled, note: pfanne.settings.pins.d3dMetal == nil ? "Needs D3DMetal." : nil)
                    .disabled(pfanne.settings.pins.d3dMetal == nil)
                SettingRow(title: "Force VSync", note: "VSync for every game and loading screen, whatever the game's own setting says. Off: the game decides; above the display's refresh rate frames come unevenly.") {
                    PopUp(title: "Force VSync", selection: binding(\.metal.vSync), options: ForcedVSync.offered(in: pfanne.settings).map { ($0, $0.pretty()) })
                }
                toggle("Metal HUD", \.metal.metalHud, note: "Shows frame rate over the game and saves frame times to the log.")
                ForEach(missingComponents, id: \.self) { missing in
                    WarningRow("\(missing) isn't installed. Choose another version under Versions, or install it in Components.")
                }
                if pfanne.settings.pins.libraries == nil && model.needsLibraries(engine: pfanne.settings.pins.engine) {
                    WarningRow("Without runtime libraries, text, HTTPS, Vulkan and controllers won't work. Choose one of Schnitzel's engines under Versions.")
                }
                versionsRow
                if showingVersions { versions }
            }
            Text(settingsNote)
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, 2)
        }
    }

    private func toggle(_ title: String, _ keyPath: WritableKeyPath<PfanneSettings, Bool>, note: String? = nil) -> some View {
        SettingRow(title: title, note: note) {
            Toggle(title, isOn: binding(keyPath)).toggleStyle(DesignSwitch())
        }
    }

    private var versionsRow: some View {
        HStack(spacing: 8) {
            Button { showingVersions.toggle() } label: {
                HStack(spacing: 6) {
                    Icon(showingVersions ? .chevronDown : .chevronRight, size: 13, stroke: 2.4).foregroundStyle(Palette.secondary)
                    Text("Versions").font(.system(size: 13)).foregroundStyle(Palette.text)
                    Spacer(minLength: 0)
                    Text("Engine \(engineName)").font(.system(size: 13)).foregroundStyle(Palette.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(showingVersions ? "open" : "closed")
            if pfanne.settings.previousPins != nil {
                Button("Roll Back") { model.rollBack(pfanne) }
                    .buttonStyle(.pill)
                    .help("Go back to the versions this \(SchnitzelInfo.pfanneSingular) used before the last change")
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 6)
        .frame(minHeight: 42)
    }

    /// "26.3.0-4" for Schnitzel's own engines, the full name for others.
    private var engineName: String {
        guard let engine = pfanne.settings.pins.engine else { return "not chosen" }
        return engine.hasPrefix("schnitzel-engine-") ? String(engine.dropFirst("schnitzel-engine-".count)) : engine
    }

    @ViewBuilder
    private var versions: some View {
        componentPicker(.engine, title: "Engine", allowNone: false)
        if model.needsLibraries(engine: pfanne.settings.pins.engine) || pfanne.settings.pins.libraries != nil {
            componentPicker(.libraries, title: "Runtime libraries", allowNone: true)
        } else {
            SettingRow(title: "Runtime libraries") {
                Text("Included in the engine").font(.system(size: 13)).foregroundStyle(Palette.secondary)
            }
            .padding(.leading, 19)
        }
        componentPicker(.d3dMetal, title: "D3DMetal", allowNone: true)
        componentPicker(.dxmt, title: "DXMT", allowNone: true)
        componentPicker(.dxvk, title: "DXVK", allowNone: true)
        if !model.installed(.legacyMetal).isEmpty || pfanne.settings.pins.legacyMetal != nil {
            componentPicker(.legacyMetal, title: "LegacyMetal", allowNone: true)
        }
    }

    /// Pinned versions that aren't there any more.
    private var missingComponents: [String] {
        [ComponentKind.engine, .libraries, .d3dMetal, .dxmt, .dxvk, .legacyMetal].compactMap { kind in
            guard let version = pfanne.settings.pins.version(of: kind),
                  !model.installed(kind).contains(where: { $0.version == version }) else { return nil }
            return "\(kind.displayName) \(version)"
        }
    }

    private var settingsNote: String {
        let note = "Changes take effect the next time a program starts."
        let running = model.visiblePrograms(in: pfanne).filter { model.state(of: $0, in: pfanne) == .running }.map(\.name)
        guard !running.isEmpty else { return note }
        let names = running.formatted(.list(type: .and))
        return "\(note) \(names) \(running.count == 1 ? "is" : "are") running, so quit and reopen \(running.count == 1 ? "it" : "them") to use them."
    }

    private var graphicsNote: String? {
        if pfanne.graphicsInUse == nil { return "A component is missing. Choose a version under Versions." }
        switch pfanne.settings.graphics.layer {
        case .auto:
            return "Every game gets what suits it: LegacyMetal for DirectX 1 to 9, DirectDraw and Glide, DXMT for 10 and 11, D3DMetal for 12. If one isn't installed, DXVK or WineD3D."
        case .d3dMetal:
            return "For DirectX 12 and whatever Schnitzel can't tell. Games for older versions still get LegacyMetal or DXMT."
        case .dxmt:
            return "For everything. Auto already gives DXMT to the games it's for."
        case .dxvk, .wineD3D:
            return "For everything. Meant for when a game has trouble with its usual graphics."
        }
    }

    private func binding<Value: Equatable>(_ keyPath: WritableKeyPath<PfanneSettings, Value>) -> Binding<Value> {
        Binding(
            get: { pfanne.settings[keyPath: keyPath] },
            set: { value in model.update(pfanne) { $0[keyPath: keyPath] = value } }
        )
    }

    private func componentPicker(_ kind: ComponentKind, title: String, allowNone: Bool) -> some View {
        let installed = model.installed(kind)
        let current = pfanne.settings.pins.version(of: kind)
        var options: [(value: String?, name: String)] = []
        if allowNone || current == nil { options.append((nil, "None")) }
        if let current, !installed.contains(where: { $0.version == current }) { options.append((current, "\(ComponentUpdates.title(current, kind: kind)) (missing)")) }
        options += installed.map { component in
            (component.version, ComponentUpdates.title(component.version, kind: kind))
        }
        return SettingRow(title: title) {
            PopUp(title: title, selection: Binding(
                get: { current },
                set: { version in model.update(pfanne) { settings in settings.changePins { $0.set(version, for: kind) } } }
            ), options: options)
        }
        .padding(.leading, 19) // under "Versions"
    }
}

extension Pfanne {
    /// What programs draw with, or nil if a component is missing.
    var graphicsInUse: String? {
        guard let resolved = try? ResolvedGraphics.resolve(layer: settings.graphics.layer, pins: settings.pins) else { return nil }
        let name = resolved.defaultSlot == .native ? "DXVK" : resolved.provider.pretty()
        return name
    }

    /// "Auto", where every game gets its own, or the chosen layer.
    var graphicsSummary: String { settings.graphics.layer.pretty() }
}

/// A program the user hid, with the button to show it again.
private struct HiddenProgramRow: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne

    var body: some View {
        HStack(spacing: 10) {
            ProgramIconView(program: program, size: 22)
            Text(program.name).font(.system(size: 13)).foregroundStyle(Palette.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if model.state(of: program, in: pfanne).isActive { RunningLabel().font(.system(size: 12)) }
            Button("Show") { model.setHidden(false, program, in: pfanne) }
                .buttonStyle(.pill)
                .accessibilityLabel("Show \(program.name) in the list")
        }
        .padding(.leading, 34) // under "Hidden programs"
        .padding(.trailing, 15)
        .frame(height: 42)
        .contentShape(.rect)
        .contextMenu { ProgramContextMenu(program: program, pfanne: pfanne) }
    }
}

/// One installed program with its state and a Launch button.
private struct ProgramRow: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne
    let canLaunch: Bool

    var body: some View {
        let state = model.state(of: program, in: pfanne)
        HStack(spacing: 14) {
            ProgramIconView(program: program, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(program.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1).frame(height: 19)
                status(state).font(.system(size: 12)).foregroundStyle(Palette.secondary).lineLimit(1).frame(height: 16)
            }
            Spacer(minLength: 0)
            MoreMenu(label: "More for \(program.name)") { ProgramMenuItems(program: program, pfanne: pfanne) }
            launchButton(state)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .contentShape(.rect)
        .contextMenu { ProgramContextMenu(program: program, pfanne: pfanne) }
    }

    @ViewBuilder
    private func status(_ state: AppModel.ProgramState) -> some View {
        switch state {
        case .idle:
            Text(program.isLauncher ? "Launcher" : "\(program.kindName)\(graphics)")
        case .starting(let since):
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    Spinner()
                    StartingTime(since: since, prefix: "Starting, ").fontWeight(.semibold)
                }
                .foregroundStyle(Palette.accentText)
                Text(program.isSteamGame ? " · Steam opens first and may ask what to start" : program.isLauncher ? " · Its window can take 20 seconds or more" : "")
            }
        case .running:
            RunningLabel()
        case .stopping:
            HStack(spacing: 6) {
                Spinner()
                Text("Stopping").fontWeight(.semibold)
            }
        }
    }

    /// ", D3DMetal": what it draws with.
    private var graphics: String {
        model.graphics(of: program, in: pfanne).map { ", \($0)" } ?? ""
    }

    @ViewBuilder
    private func launchButton(_ state: AppModel.ProgramState) -> some View {
        switch state {
        case .idle:
            Button { launch() } label: { if program.isLauncher { Text("Launch") } else { PillLabel("Launch", .play) } }
                .buttonStyle(PillStyle(kind: program.isLauncher ? .normal : .primary))
                .disabled(!canLaunch)
                .accessibilityLabel("Launch \(program.name)")
        case .starting:
            Button("Starting…") {}.buttonStyle(.pill).disabled(true)
        case .running, .stopping:
            Button("Open") { launch() }
                .buttonStyle(.pill)
                .disabled(!canLaunch)
                .accessibilityLabel("Open \(program.name)")
        }
    }

    private func launch() { Task { await model.launch(program, in: pfanne) } }
}
