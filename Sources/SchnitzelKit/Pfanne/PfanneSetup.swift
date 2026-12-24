//
//  PfanneSetup.swift
//  SchnitzelKit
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

import Foundation
import os.log

/// Creates Wine prefixes and keeps them in line with their Pfanne's settings.
public struct PfanneSetup: Sendable {
    public let store: ComponentStore

    public init(store: ComponentStore) {
        self.store = store
    }

    /// How long `wineboot` may take to create a prefix. A first run on a slow Mac takes
    /// about a minute; anything far beyond that has hung.
    static let winebootTimeout: Duration = .seconds(300)
    /// For every wineboot run (creating and updating the prefix): skip the Mono and Gecko
    /// install prompts. Games that need .NET or a browser engine get them through Winetricks.
    /// This is the only WINEDLLOVERRIDES Schnitzel sets, and it doesn't touch graphics DLLs.
    static let winebootEnvironment = ["WINEDLLOVERRIDES": "mscoree,mshtml="]

    /// Creates the Wine prefix for a new Pfanne, checks that it really exists and applies
    /// the Pfanne's settings. Throws `PfanneError.prefixNotCreated` with the reason if Wine
    /// didn't create a complete prefix.
    public func createPrefix(for pfanne: Pfanne) async throws {
        try await initializePrefix(for: pfanne)
    }

    /// Runs `wineboot --init` again on a Pfanne whose prefix is missing or incomplete.
    /// `wineboot` fills in what's missing and keeps what's there (installed programs and
    /// files in drive_c), then the settings are applied again.
    public func repairPrefix(for pfanne: Pfanne) async throws {
        try? FileManager.default.removeItem(at: pfanne.appliedStateURL)
        try await initializePrefix(for: pfanne)
    }

    /// Brings a prefix copied from another Wine (`PrefixImport`) up to date with the Pfanne's engine and
    /// applies its settings.
    public func adoptPrefix(for pfanne: Pfanne) async throws {
        try await initializePrefix(for: pfanne, update: true)
    }

    private func initializePrefix(for pfanne: Pfanne, update: Bool = false) async throws {
        guard Rosetta.canRunWine else { throw WineError.rosettaMissing }
        let runtime = try WineRuntime.prepare(for: pfanne, store: store)
        try FileManager.default.createDirectory(at: pfanne.prefixURL, withIntermediateDirectories: true)

        // Skip the Mono and Gecko install prompts (winebootEnvironment).
        var failure: WineError?
        do {
            try await Wine.runWine(["wineboot", "--init"] + (update ? ["--update"] : []), runtime: runtime, logName: "wineboot",
                                   environment: Self.winebootEnvironment, timeout: Self.winebootTimeout)
            try await Wine.waitForExit(runtime: runtime)
        } catch let error as WineError {
            failure = error
        }

        // Trust the files, not the exit status: wineboot can report success without having
        // created anything, and fail after having created everything.
        let state = pfanne.prefixState
        guard state == .ready else {
            throw PfanneError.prefixNotCreated(
                reason: Self.describe(state), wine: failure?.errorDescription,
                hint: knownProblemHint(for: runtime.engine), log: failure?.log ?? RunLog.latest(for: pfanne))
        }
        try await apply(runtime: runtime, engineChanged: false)
    }

    public static func describe(_ state: Pfanne.PrefixState) -> String {
        switch state {
        case .missing: return "Wine didn't create the Windows environment (no registry, no C: drive)."
        case .incomplete(let what): return "The Windows environment is incomplete: \(what)."
        case .ready: return ""
        }
    }

    /// A known reason why this engine can't create prefixes, if any.
    func knownProblemHint(for engine: InstalledComponent) -> String? {
        engine.componentSource?.knownProblems[engine.version]
    }

    /// Whether settings changed since they were last applied. Applying them waits until
    /// nothing runs in the Pfanne any more, so programs have to be closed first.
    public func needsApplying(to pfanne: Pfanne) throws -> Bool {
        let runtime = try WineRuntime.prepare(for: pfanne, store: store)
        return Self.appliedState(of: pfanne)?.fingerprint != runtime.appliedFingerprint
    }

    /// Updates the prefix if the settings changed since they were last applied.
    /// Call before every launch.
    @discardableResult
    public func applyIfNeeded(to pfanne: Pfanne) async throws -> WineRuntime {
        guard Rosetta.canRunWine else { throw WineError.rosettaMissing }
        let state = pfanne.prefixState
        guard state == .ready else {
            throw PfanneError.needsRepair(name: pfanne.name, reason: Self.describe(state))
        }
        let runtime = try WineRuntime.prepare(for: pfanne, store: store)
        guard Self.appliedState(of: pfanne)?.fingerprint != runtime.appliedFingerprint else { return runtime }
        // Another Schnitzel (a second copy of the app, or schnitzel-cli) may be doing the same.
        // Both moving the same files around at once fails, so wait, then look again.
        let lock = try await PfanneLock.acquire(for: pfanne)
        defer { lock.release() }
        let applied = Self.appliedState(of: pfanne)
        if applied?.fingerprint != runtime.appliedFingerprint {
            try await apply(runtime: runtime, engineChanged: applied.map { $0.engine != runtime.engine.version } ?? false)
        }
        return runtime
    }

    /// Writes the Pfanne's settings into its prefix.
    func apply(runtime: WineRuntime, engineChanged: Bool) async throws {
        let pfanne = runtime.pfanne
        if engineChanged {
            // A different Wine version updates the prefix's own files on first run;
            // do it now, while nothing else is running.
            // Same as when the prefix was created: don't offer to download Mono or Gecko.
            // --init too: without it wineboot also starts what opens at login, such as Steam,
            // and waiting for that to exit never ends.
            try await Wine.runWine(["wineboot", "--init", "--update"], runtime: runtime, logName: "wineboot update",
                                   environment: Self.winebootEnvironment, timeout: Self.winebootTimeout)
            try await Wine.waitForExit(runtime: runtime)
        }

        try await Wine.changeWinVersion(pfanne.settings.wine.windowsVersion, runtime: runtime)
        try DXVKInstaller.sync(dxvk: runtime.dxvk, prefix: pfanne.prefixURL)
        if let overlay = runtime.overlay {
            try Self.addMissingDLLs(of: overlay, engineRoot: runtime.engineRoot, prefix: pfanne.prefixURL)
        }
        if let dxmt = runtime.dxmt { try Self.addWineMetal(of: dxmt, prefix: pfanne.prefixURL) }
        try LegacyMetalPlaceholders.sync(runtime.legacyMetal, prefix: pfanne.prefixURL)
        let plan = PfanneRegistry.plan(
            graphics: runtime.graphics, dxvkDLLs: runtime.dxvk?.manifest.dlls ?? [],
            highResolutionMode: pfanne.settings.wine.highResolutionMode,
            programs: pfanne.settings.effectivePrograms)
        try await Wine.importRegistry(plan, runtime: runtime)
        try await Wine.waitForExit(runtime: runtime)

        let state = AppliedState(fingerprint: runtime.appliedFingerprint, engine: runtime.engine.version)
        try JSONEncoder().encode(state).write(to: pfanne.appliedStateURL, options: .atomic)
        Logger.schnitzelKit.info("Applied settings to \(pfanne.name, privacy: .public)")
    }

    /// Wine only finds a DLL of its own if Windows' system folder has a copy, which it makes when
    /// the prefix is created or updated. So after switching the graphics layer, the DLLs Wine
    /// itself doesn't have are missing: DXMT needs `winemetal.dll`, and without it every program
    /// that draws fails. Files that are there stay; Wine uses the engine's version either way.
    static func addMissingDLLs(of overlay: InstalledComponent, engineRoot: URL, prefix: URL) throws {
        let fileManager = FileManager.default
        for (arch, folder) in [("x86_64-windows", "system32"), ("i386-windows", "syswow64")] {
            let target = prefix.appending(path: "drive_c/windows/\(folder)")
            guard ComponentInspector.isDirectory(target) else { continue }
            // DXMT has the architectures at the top, D3DMetal in `wine/`.
            for source in [overlay.root.appending(path: arch), overlay.root.appending(path: "wine/\(arch)")] {
                for dll in ((try? fileManager.contentsOfDirectory(atPath: source.path)) ?? []).sorted()
                where dll.lowercased().hasSuffix(".dll") {
                    let destination = target.appending(path: dll), file = engineRoot.appending(path: "lib/wine/\(arch)/\(dll)")
                    guard !fileManager.fileExists(atPath: destination.path), fileManager.fileExists(atPath: file.path) else { continue }
                    try fileManager.copyItem(at: file, to: destination)
                }
            }
        }
    }

    /// The same for DXMT in single programs. Only the DLL that nothing else has: its `nvapi64` would
    /// tell every program in the Pfanne that there's an NVIDIA card.
    static func addWineMetal(of dxmt: InstalledComponent, prefix: URL) throws {
        for (arch, folder) in [("x86_64-windows", "system32"), ("i386-windows", "syswow64")] {
            let source = dxmt.root.appending(path: "\(arch)/winemetal.dll")
            let target = prefix.appending(path: "drive_c/windows/\(folder)"), destination = target.appending(path: "winemetal.dll")
            guard ComponentInspector.isDirectory(target), ComponentInspector.isFile(source),
                  !FileManager.default.fileExists(atPath: destination.path) else { continue }
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    struct AppliedState: Codable, Equatable {
        var fingerprint: String
        var engine: String
    }

    static func appliedState(of pfanne: Pfanne) -> AppliedState? {
        guard let data = try? Data(contentsOf: pfanne.appliedStateURL) else { return nil }
        return try? JSONDecoder().decode(AppliedState.self, from: data)
    }
}

/// Keeps two Schnitzel processes from setting up the same Pfanne at once. macOS releases the
/// lock by itself if Schnitzel quits or crashes while holding it.
struct PfanneLock: Sendable {
    private let descriptor: Int32

    /// Waits until the lock is free.
    static func acquire(for pfanne: Pfanne, timeout: Duration = .seconds(180)) async throws -> PfanneLock {
        let path = pfanne.url.appending(path: ".setup.lock").path
        // Closed in programs started meanwhile, which would otherwise keep the lock.
        let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let deadline = ContinuousClock.now + timeout
        do {
            while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
                guard errno == EWOULDBLOCK else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                guard ContinuousClock.now < deadline else { throw PfanneError.inUseElsewhere(pfanne.name) }
                try await Task.sleep(for: .milliseconds(200))
            }
        } catch {
            close(descriptor)
            throw error
        }
        return PfanneLock(descriptor: descriptor)
    }

    func release() { close(descriptor) }
}

/// Puts stand-ins for LegacyMetal's Glide DLLs into a prefix and takes them out again.
///
/// Wine only looks for a DLL of its own if the game's folder or Windows' system folder has a file
/// with that name. It makes such files for DirectX, but it has no Glide (3dfx's own interface), so
/// without them a Glide game doesn't find LegacyMetal. They hold nothing that runs: programs that
/// don't use LegacyMetal still find no Glide. They come with LegacyMetal, in `placeholders`.
enum LegacyMetalPlaceholders {
    static let folderName = "placeholders"
    /// The names of the files Schnitzel added, in the prefix. Only those are taken out again.
    static let recordName = ".schnitzel-legacymetal.json"
    /// Glide is 32-bit only.
    static let target = "drive_c/windows/syswow64"

    static func names(in component: InstalledComponent) -> [String] {
        let folder = component.root.appending(path: folderName)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.lowercased().hasSuffix(".dll") && ComponentInspector.isWinePlaceholder(folder.appending(path: $0)) }.sorted()
    }

    static func record(prefix: URL) -> [String] {
        (try? Data(contentsOf: prefix.appending(path: recordName))).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
    }

    /// Adds what's missing for `component`, or takes out what Schnitzel added if it's nil. A file
    /// a game installed stays, also if it replaced one of these.
    static func sync(_ component: InstalledComponent?, prefix: URL) throws {
        let fileManager = FileManager.default, folder = prefix.appending(path: target), recordFile = prefix.appending(path: recordName)
        let wanted = component.map(names(in:)) ?? []
        var ours = record(prefix: prefix)
        for name in ours where !wanted.contains(name) {
            let file = folder.appending(path: name)
            if ComponentInspector.isWinePlaceholder(file) { try fileManager.removeItem(at: file) }
        }
        ours.removeAll { !wanted.contains($0) }
        if let component, ComponentInspector.isDirectory(folder) {
            for name in wanted where !fileManager.fileExists(atPath: folder.appending(path: name).path) {
                try fileManager.copyItem(at: component.root.appending(path: "\(folderName)/\(name)"), to: folder.appending(path: name))
                if !ours.contains(name) { ours.append(name) }
            }
        }
        if !ours.isEmpty {
            try JSONEncoder().encode(ours).write(to: recordFile, options: .atomic)
        } else if fileManager.fileExists(atPath: recordFile.path) {
            try fileManager.removeItem(at: recordFile)
        }
    }
}

/// Copies DXVK's DLLs into a prefix and takes them out again.
///
/// Wine's own files that DXVK replaces in `system32` and `syswow64` are kept in
/// `.schnitzel-dxvk-backup/` inside the prefix and put back when DXVK is removed or replaced.
public enum DXVKInstaller {
    static let backupFolderName = ".schnitzel-dxvk-backup"
    static let recordName = "installed.json"

    /// `(DXVK folder, prefix folder)` pairs: 64-bit DLLs into system32, 32-bit into syswow64.
    static let targets = [("x64", "drive_c/windows/system32"), ("x32", "drive_c/windows/syswow64")]

    struct Record: Codable, Equatable {
        var version: String
        /// Installed files, relative to the prefix.
        var files: [String]
    }

    /// The DXVK version currently copied into `prefix`, if any.
    public static func installedVersion(prefix: URL) -> String? {
        record(prefix: prefix)?.version
    }

    static func record(prefix: URL) -> Record? {
        let url = prefix.appending(path: backupFolderName).appending(path: recordName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    /// Makes the prefix contain exactly `dxvk`'s DLLs, or none if `dxvk` is nil.
    public static func sync(dxvk: InstalledComponent?, prefix: URL) throws {
        let backup = prefix.appending(path: backupFolderName, directoryHint: .isDirectory)
        let current = record(prefix: prefix)
        if current?.version == dxvk?.version { return }

        if let current {
            try restore(current, prefix: prefix, backup: backup)
        }
        guard let dxvk else { return }

        let fileManager = FileManager.default
        var installed: [String] = []
        for (source, target) in targets {
            let sourceFolder = dxvk.root.appending(path: source)
            let targetFolder = prefix.appending(path: target)
            guard ComponentInspector.isDirectory(sourceFolder), ComponentInspector.isDirectory(targetFolder) else { continue }
            let backupFolder = backup.appending(path: target)
            try fileManager.createDirectory(at: backupFolder, withIntermediateDirectories: true)
            for dll in try fileManager.contentsOfDirectory(atPath: sourceFolder.path).sorted()
            where dll.lowercased().hasSuffix(".dll") {
                let destination = targetFolder.appending(path: dll)
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.moveItem(at: destination, to: backupFolder.appending(path: dll))
                }
                try fileManager.copyItem(at: sourceFolder.appending(path: dll), to: destination)
                installed.append("\(target)/\(dll)")
            }
        }
        try fileManager.createDirectory(at: backup, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Record(version: dxvk.version, files: installed))
        try data.write(to: backup.appending(path: recordName), options: .atomic)
    }

    static func restore(_ record: Record, prefix: URL, backup: URL) throws {
        let fileManager = FileManager.default
        for file in record.files {
            let installed = prefix.appending(path: file)
            if fileManager.fileExists(atPath: installed.path) {
                try fileManager.removeItem(at: installed)
            }
            let original = backup.appending(path: file)
            if fileManager.fileExists(atPath: original.path) {
                try fileManager.moveItem(at: original, to: installed)
            }
        }
        try fileManager.removeItem(at: backup)
    }
}
