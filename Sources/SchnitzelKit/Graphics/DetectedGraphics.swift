//
//  DetectedGraphics.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import os

/// Finds the installed games that should use DXVK by themselves (Phase 6): the ones for DirectX 10
/// without 11 or 12 (`GameGraphics.prefersDXVK`). The result goes into `PfanneSettings.detectedDXVK`.
public enum DetectedGraphics {
    /// Whether DXVK draws DirectX 9 textures right with this engine. Up to 26.3.0-10, MoltenVK
    /// translated most such shaders wrong, and what they draw was missing (TrackMania had no
    /// text; `engines/patches/moltenvk`). Choosing DXVK by hand stays possible.
    static func isSupported(byEngine version: String?) -> Bool {
        let prefix = "schnitzel-engine-"
        guard let version, version.hasPrefix(prefix) else { return false }
        return version.dropFirst(prefix.count).compare("26.3.0-11", options: .numeric) != .orderedAscending
    }

    /// A fresh look before something starts in `pfanne`, or nil if nothing changed. Also nil while
    /// programs run in it: new settings need everything closed, and nobody should have to stop
    /// their programs because Schnitzel noticed something. It then waits for the next start.
    /// Reads files and the process list, so it belongs off the main thread.
    public static func refreshed(for pfanne: Pfanne) -> [String: Bool]? {
        let running = PfanneActivity(processes: WineProcess.all(), programs: [], in: pfanne)
        guard !running.hasPrograms else { return nil }
        let known = pfanne.settings.detectedDXVK
        let found = dxvkPrograms(among: ProgramScanner.programs(in: pfanne), known: known)
        return found == known ? nil : found
    }

    /// Per file name, as Wine's per-program settings work: true for a game that should use DXVK,
    /// false for one that did once and no longer should, so its registry entries get deleted. All
    /// other programs are left out. Entries of programs that aren't there any more stay.
    public static func dxvkPrograms(among programs: [InstalledProgram], known: [String: Bool]) -> [String: Bool] {
        var result = known
        let byName = Dictionary(grouping: programs.filter { $0.executable != nil && !$0.id.hasPrefix("path:c:\\windows\\") }) {
            ProgramSettings.key(for: $0.executable!.lastPathComponent)
        }
        for (name, programs) in byName {
            // Two games can have the same file name; then both have to suit DXVK.
            let answers = programs.map { program in program.isLauncher ? false : graphics(of: program.executable!)?.prefersDXVK }
            // A file that can't be read (a drive that isn't connected) says nothing.
            if answers.contains(nil) { continue }
            if answers.allSatisfy({ $0 == true }) {
                result[name] = true
            } else if known[name] != nil {
                result[name] = false
            }
        }
        return result
    }

    private struct Stamp: Hashable {
        let path: String, size: Int, modified: Date
    }

    /// Reading a big game takes a moment, and this happens at every start.
    private static let cache = OSAllocatedUnfairLock<[Stamp: GameGraphics]>(initialState: [:])

    /// What the program's files say, remembered until they change. Nil if they can't be read.
    public static func graphics(of executable: URL) -> GameGraphics? {
        // A fresh URL: this one may remember the file's old size and date.
        let file = URL(filePath: executable.path)
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let modified = values.contentModificationDate else { return nil }
        let stamp = Stamp(path: file.path, size: size, modified: modified)
        if let known = cache.withLock({ $0[stamp] }) { return known }
        let answer = GameGraphics.detect(executable: file)
        cache.withLock { $0[stamp] = answer }
        return answer
    }
}

/// The graphics chosen for one program, by hand or by a preset.
public enum ProgramGraphics: String, Codable, Sendable {
    /// The Pfanne's own, also where automatic would be DXVK.
    case own
    case dxvk
    case legacyMetal
}

extension PfanneSettings {
    /// The choice for one program; nil is automatic. `program` is a file name.
    public func graphicsChoice(for program: String) -> ProgramGraphics? {
        let key = ProgramSettings.key(for: program)
        guard let settings = programs.first(where: { ProgramSettings.key(for: $0.key) == key })?.value else { return nil }
        if settings.usesLegacyMetal == true { return .legacyMetal }
        return settings.usesDXVK.map { $0 ? .dxvk : .own }
    }

    /// Sets that choice; nil goes back to automatic.
    public mutating func setGraphicsChoice(_ choice: ProgramGraphics?, for program: String) {
        let key = ProgramSettings.key(for: program)
        let name = programs.keys.first { ProgramSettings.key(for: $0) == key } ?? key
        var settings = programs[name] ?? ProgramSettings()
        // With LegacyMetal the rest is Wine's own, not DXVK.
        settings.usesDXVK = choice.map { $0 == .dxvk }
        settings.usesLegacyMetal = choice == .legacyMetal ? true : nil
        programs[name] = settings == ProgramSettings() ? nil : settings
        // Without any entry, the registry would keep what the old choice wrote.
        if choice == nil, detectedDXVK[key] == nil { detectedDXVK[key] = false }
    }

    /// Whether faster x87 is on for a program.
    public func hasFastMath(_ program: String) -> Bool {
        effectivePrograms[ProgramSettings.key(for: program)]?.fastMath == true
    }

    public mutating func setFastMath(_ isOn: Bool, for program: String) {
        let key = ProgramSettings.key(for: program)
        let name = programs.keys.first { ProgramSettings.key(for: $0) == key } ?? key
        var settings = programs[name] ?? ProgramSettings()
        settings.fastMath = isOn ? true : nil
        programs[name] = settings == ProgramSettings() ? nil : settings
    }

    /// Whether the program draws with LegacyMetal: it was chosen, and the Pfanne has a version of it.
    public func drawsWithLegacyMetal(_ program: String) -> Bool {
        graphicsChoice(for: program) == .legacyMetal && pins.legacyMetal != nil
    }

    /// Whether LegacyMetal also works for games that Steam or another launcher starts: with engines
    /// that have Wine patch 0009, or where nothing else needs patch 0002's one folder.
    public var legacyMetalReachesSteamGames: Bool {
        if let engine = pins.engine, WineRuntime.readsDLLPaths(engine: engine) { return true }
        return (try? ResolvedGraphics.resolve(layer: graphics.layer, pins: pins))?.provider == .wineD3D
    }

    /// Whether the program draws with DXVK, chosen for it or for the whole Pfanne. Nil if the
    /// Pfanne's graphics lack a component.
    public func drawsWithDXVK(_ program: String) -> Bool? {
        guard let graphics = try? ResolvedGraphics.resolve(layer: self.graphics.layer, pins: pins) else { return nil }
        let key = ProgramSettings.key(for: program), programs = effectivePrograms
        return graphics.defaultSlot == .native ? programs[key]?.avoidsDXVK != true && programs[key]?.usesLegacyMetal != true
            : ProgramDefaults.usesDXVK(key, programs, graphics: graphics)
    }
}
