//
//  DetectedGraphics.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import os

/// Finds the installed games that should use DXVK by themselves (Phase 6): the ones for DirectX 10
/// without 11 or 12 (`GameGraphics.prefersDXVK`), the ones for DirectX 10 and 11, which get DXMT
/// where possible (`prefersDXMT`), the older ones, which get LegacyMetal (`prefersLegacyMetal`), and the 32-bit ones, which get faster x87. The results go into
/// `PfanneSettings.detectedDXVK`, `detectedDXMT`, `detectedLegacyMetal` and `detectedFastMath`.
public enum DetectedGraphics {
    public struct Found: Equatable, Sendable {
        public var dxvk: [String: Bool]
        public var dxmt: Set<String>
        public var legacyMetal: Set<String>
        public var fastMath: Set<String>
    }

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
    public static func refreshed(for pfanne: Pfanne) -> Found? {
        let running = PfanneActivity(processes: WineProcess.all(), programs: [], in: pfanne)
        guard !running.hasPrograms else { return nil }
        let known = pfanne.settings.detected
        let found = find(among: ProgramScanner.programs(in: pfanne), known: known)
        return found == known ? nil : found
    }

    public static func find(among programs: [InstalledProgram], known: Found) -> Found {
        Found(dxvk: dxvkPrograms(among: programs, known: known.dxvk),
              dxmt: games(among: programs, known: known.dxmt, where: \.prefersDXMT),
              legacyMetal: games(among: programs, known: known.legacyMetal, where: \.prefersLegacyMetal),
              fastMath: fastMathPrograms(among: programs, known: known.fastMath))
    }

    /// The file names of games that suit a graphics layer. Two games with the same name have to
    /// agree. Entries of programs that aren't there any more or can't be read stay.
    static func games(among programs: [InstalledProgram], known: Set<String>, where suits: (GameGraphics) -> Bool) -> Set<String> {
        var result = known
        for (name, programs) in byFileName(programs) {
            let answers = programs.map { program in program.isLauncher ? false : graphics(of: program.executable!).map(suits) }
            if answers.contains(false) { result.remove(name) } else if !answers.contains(nil) { result.insert(name) }
        }
        return result
    }

    /// The file names of 32-bit programs: only those calculate in x87. Not launchers: they gain
    /// nothing, and it makes a program start slower. 64-bit programs of the same name are no
    /// problem, because Wine leaves them alone. Entries of programs that aren't there any more stay.
    public static func fastMathPrograms(among programs: [InstalledProgram], known: Set<String>) -> Set<String> {
        var result = known
        for (name, programs) in byFileName(programs) {
            let answers = programs.map { program in program.isLauncher ? false : graphics(of: program.executable!)?.is32Bit }
            if programs.contains(where: \.isLauncher) || !answers.contains(true) && !answers.contains(nil) {
                result.remove(name)
            } else if answers.contains(true) {
                result.insert(name)
            }
        }
        return result
    }

    private static func byFileName(_ programs: [InstalledProgram]) -> [String: [InstalledProgram]] {
        Dictionary(grouping: programs.filter { $0.executable != nil && !$0.id.hasPrefix("path:c:\\windows\\") }) {
            ProgramSettings.key(for: $0.executable!.lastPathComponent)
        }
    }

    /// Per file name, as Wine's per-program settings work: true for a game that should use DXVK,
    /// false for one that did once and no longer should, so its registry entries get deleted. All
    /// other programs are left out. Entries of programs that aren't there any more stay.
    public static func dxvkPrograms(among programs: [InstalledProgram], known: [String: Bool]) -> [String: Bool] {
        var result = known
        for (name, programs) in byFileName(programs) {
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
    case dxmt
}

extension PfanneSettings {
    /// The choice for one program; nil is automatic. `program` is a file name.
    public func graphicsChoice(for program: String) -> ProgramGraphics? {
        let key = ProgramSettings.key(for: program)
        guard let settings = programs.first(where: { ProgramSettings.key(for: $0.key) == key })?.value else { return nil }
        if settings.usesLegacyMetal == true { return .legacyMetal }
        if settings.usesDXMT == true { return .dxmt }
        return settings.usesDXVK.map { $0 ? .dxvk : .own }
    }

    /// Sets that choice; nil goes back to automatic.
    public mutating func setGraphicsChoice(_ choice: ProgramGraphics?, for program: String) {
        let key = ProgramSettings.key(for: program)
        let name = programs.keys.first { ProgramSettings.key(for: $0) == key } ?? key
        var settings = programs[name] ?? ProgramSettings()
        // LegacyMetal and DXMT leave the rest to the Pfanne, not to DXVK.
        settings.usesDXVK = choice.map { $0 == .dxvk }
        settings.usesLegacyMetal = choice == .legacyMetal ? true : nil
        settings.usesDXMT = choice == .dxmt ? true : nil
        programs[name] = settings == ProgramSettings() ? nil : settings
        // Without any entry, the registry would keep what the old choice wrote.
        if choice == nil, detectedDXVK[key] == nil { detectedDXVK[key] = false }
    }

    /// What Schnitzel found by itself in the Pfanne's programs.
    public var detected: DetectedGraphics.Found {
        get { DetectedGraphics.Found(dxvk: detectedDXVK, dxmt: detectedDXMT, legacyMetal: detectedLegacyMetal, fastMath: detectedFastMath) }
        set {
            (detectedDXVK, detectedDXMT) = (newValue.dxvk, newValue.dxmt)
            (detectedLegacyMetal, detectedFastMath) = (newValue.legacyMetal, newValue.fastMath)
        }
    }

    /// Whether faster x87 is on for a program, by itself or by hand.
    public func hasFastMath(_ program: String) -> Bool {
        effectivePrograms[ProgramSettings.key(for: program)]?.fastMath == true
    }

    public mutating func setFastMath(_ isOn: Bool, for program: String) {
        let key = ProgramSettings.key(for: program)
        let name = programs.keys.first { ProgramSettings.key(for: $0) == key } ?? key
        var settings = programs[name] ?? ProgramSettings()
        // "Off" is kept too: 32-bit games have it on by themselves.
        settings.fastMath = isOn
        programs[name] = settings
    }

    /// Whether the program draws with LegacyMetal, by itself or chosen, and the Pfanne has a version of it.
    public func drawsWithLegacyMetal(_ program: String) -> Bool {
        effectivePrograms[ProgramSettings.key(for: program)]?.usesLegacyMetal == true && pins.legacyMetal != nil
    }

    /// Whether old games in this Pfanne get LegacyMetal by themselves: it has a version of it, the
    /// games can reach it, and nobody chose WineD3D or DXVK for everything.
    var usesLegacyMetalByItself: Bool {
        pins.legacyMetal != nil && graphics.layer != .wineD3D && graphics.layer != .dxvk && legacyMetalReachesSteamGames
    }

    /// Whether the program draws with DXMT for itself, chosen or by itself.
    public func drawsWithDXMT(_ program: String) -> Bool {
        effectivePrograms[ProgramSettings.key(for: program)]?.usesDXMT == true && canGiveDXMTToPrograms
    }

    /// Whether single programs can get DXMT: a version of it and an engine with Wine patch 0009.
    public var canGiveDXMTToPrograms: Bool {
        pins.dxmt != nil && pins.engine.map(WineRuntime.readsDLLPaths(engine:)) == true
    }

    /// Whether games for DirectX 10 and 11 get DXMT by themselves. Not where someone chose WineD3D or
    /// DXVK for everything, or DXMT, which they then have anyway.
    var usesDXMTByItself: Bool {
        canGiveDXMTToPrograms && ![.wineD3D, .dxvk, .dxmt].contains(graphics.layer)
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
        return graphics.defaultSlot == .native ? programs[key]?.avoidsDXVK != true && programs[key]?.usesLegacyMetal != true && programs[key]?.usesDXMT != true
            : ProgramDefaults.usesDXVK(key, programs, graphics: graphics)
    }
}
