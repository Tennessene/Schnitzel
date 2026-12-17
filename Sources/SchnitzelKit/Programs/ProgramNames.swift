//
//  ProgramNames.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import Foundation

/// The names programs get in the Dock and the menu bar: "Steam" instead of "steam.exe".
///
/// Wine patch 0004 reads them from `SCHNITZEL_PROGRAM_NAMES`: `<Windows path>><name>` entries
/// separated by `|`. A path ending in `\` covers everything in that folder, the longest match
/// wins, and an empty name keeps the file name. Engines without the patch ignore it.
public enum ProgramNames {
    static let variable = "SCHNITZEL_PROGRAM_NAMES"
    /// Windows programs can't read an environment variable longer than 32767 characters.
    static let longestList = 30_000
    static let longestName = 200

    /// The variable for programs started in `pfanne`, or nothing if it has no programs.
    /// Reads files, so it belongs off the main thread and only before starting a program.
    public static func environment(for pfanne: Pfanne) -> [String: String] {
        let list = list(for: ProgramScanner.programs(in: pfanne), in: pfanne)
        return list.isEmpty ? [:] : [variable: list]
    }

    static func list(for programs: [InstalledProgram], in pfanne: Pfanne) -> String {
        let drives = WineDrives(pfanne: pfanne)
        var entries: [(path: String, name: String)] = []
        var seen = Set<String>()
        func add(_ url: URL, folder: Bool, _ name: String) {
            guard var path = drives.windowsPath(for: url), !path.contains(where: { $0 == "|" || $0 == ">" }) else { return }
            if folder, path.count <= 3 { return } // a whole drive says nothing
            if folder, !path.hasSuffix("\\") { path += "\\" }
            if seen.insert(path.lowercased()).inserted { entries.append((path, name)) }
        }

        // A game installed while Steam runs isn't in the list Steam was started with. It keeps
        // its file name then, instead of being called "Steam" for being in Steam's folder.
        if let steam = SteamLibrary.find(in: pfanne) {
            for library in steam.folders(in: pfanne) { add(library.appending(path: "common"), folder: true, "") }
        }

        // The same program with other options has the same process, so only one name fits: the
        // one without options.
        var byExecutable: [String: InstalledProgram] = [:]
        var games: [InstalledProgram] = []
        for program in programs {
            if program.isSteamGame { games.append(program); continue }
            guard let key = program.executable.map({ WindowsPath.key(for: $0, in: pfanne) }) else { continue }
            if let other = byExecutable[key], other.id.count <= program.id.count { continue }
            byExecutable[key] = program
        }
        let others = byExecutable.sorted { $0.key < $1.key }

        // In a folder that several programs share, only the programs themselves have a clear name.
        let all = games + others.map(\.value)
        let folders = Dictionary(grouping: all.filter { $0.folder != nil }) { WindowsPath.key(for: $0.folder!, in: pfanne) }
        for (key, inside) in folders.sorted(by: { $0.key < $1.key })
        where inside.count == 1 && !PfanneActivity.isShared(key) && !ProgramScanner.isWindowsOwn(key + "\\") {
            let name = clean(inside[0].name)
            if !name.isEmpty { add(inside[0].folder!, folder: true, name) }
        }
        for (key, program) in others {
            let name = clean(program.name)
            guard !name.isEmpty, let executable = program.executable else { continue }
            add(executable, folder: false, name)
            // Its browser has a Dock icon of its own and is in a folder next to the launcher's.
            if key.hasPrefix(#"c:\program files\rockstar games\launcher\"#) {
                add(pfanne.driveC.appending(path: "Program Files/Rockstar Games/Social Club"), folder: true, name)
            }
        }

        var list = ""
        for entry in entries {
            let text = (list.isEmpty ? "" : "|") + entry.path + ">" + entry.name
            if list.utf8.count + text.utf8.count <= longestList { list += text }
        }
        return list
    }

    /// A name without the characters that separate entries, and short enough for a file name.
    static func clean(_ name: String) -> String {
        let scalars = name.precomposedStringWithCanonicalMapping.unicodeScalars.map { scalar -> Character in
            if scalar == "|" || scalar == ">" { return "-" }
            return scalar.properties.generalCategory == .control ? " " : Character(scalar)
        }
        var clean = String(scalars).trimmingCharacters(in: .whitespaces)
        while clean.utf8.count > longestName { clean.removeLast() }
        return clean
    }
}

/// A Pfanne's drives, to write Mac files the way Wine names them when it starts them.
struct WineDrives {
    private struct Identity: Hashable { var device: dev_t, file: ino_t }
    private var letters: [Identity: Character] = [:]

    init(pfanne: Pfanne) {
        let folder = pfanne.prefixURL.appending(path: "dosdevices").path
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        // Of two letters for one folder, Wine takes the first in the alphabet.
        for name in names.sorted().reversed() where name.count == 2 && name.hasSuffix(":") {
            guard let letter = name.uppercased().first, ("A"..."Z").contains(letter),
                  let identity = Self.identity("\(folder)/\(name)") else { continue }
            letters[identity] = letter
        }
        // Before Wine has set up its links.
        if letters.values.contains("C") == false, let identity = Self.identity(pfanne.driveC.path) { letters[identity] = "C" }
    }

    /// `C:\…`, `Z:\…`: Wine goes up from the file to the nearest folder that is a drive
    /// (`find_drive_nt_root` in its `ntdll/unix/file.c`). Nil if no drive contains it.
    func windowsPath(for url: URL) -> String? {
        // Not `standardizedFileURL`: that shortens /private/tmp to /tmp, which Wine doesn't.
        var folder = url.standardized.path, inside: [String] = []
        while true {
            if let identity = Self.identity(folder), let letter = letters[identity] {
                return "\(letter):\\" + inside.reversed().joined(separator: "\\").precomposedStringWithCanonicalMapping
            }
            guard folder != "/", !folder.isEmpty else { return nil }
            inside.append((folder as NSString).lastPathComponent)
            folder = (folder as NSString).deletingLastPathComponent
        }
    }

    private static func identity(_ path: String) -> Identity? {
        var info = stat()
        return stat(path, &info) == 0 ? Identity(device: info.st_dev, file: info.st_ino) : nil
    }
}
