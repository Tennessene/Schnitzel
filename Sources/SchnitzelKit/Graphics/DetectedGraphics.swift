//
//  DetectedGraphics.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import os

/// Finds the installed games that should use DXVK by themselves (Phase 6): the ones for DirectX 9
/// or 10 only. The result goes into `PfanneSettings.detectedDXVK`.
public enum DetectedGraphics {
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
    static func dxvkPrograms(among programs: [InstalledProgram], known: [String: Bool]) -> [String: Bool] {
        var result = known
        let byName = Dictionary(grouping: programs.filter { $0.executable != nil && !$0.id.hasPrefix("path:c:\\windows\\") }) {
            ProgramSettings.key(for: $0.executable!.lastPathComponent)
        }
        for (name, programs) in byName {
            // Two games can have the same file name; then both have to suit DXVK.
            let answers = programs.map { program in program.isLauncher ? false : prefersDXVK(program.executable!) }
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
    private static let cache = OSAllocatedUnfairLock<[Stamp: Bool]>(initialState: [:])

    private static func prefersDXVK(_ executable: URL) -> Bool? {
        // A fresh URL: this one may remember the file's old size and date.
        let file = URL(filePath: executable.path)
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let modified = values.contentModificationDate else { return nil }
        let stamp = Stamp(path: file.path, size: size, modified: modified)
        if let known = cache.withLock({ $0[stamp] }) { return known }
        let answer = GameGraphics.detect(executable: file).prefersDXVK
        cache.withLock { $0[stamp] = answer }
        return answer
    }
}
