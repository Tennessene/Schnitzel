//
//  InstalledProgram.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import Foundation
import os

/// Something a user can launch in a Pfanne.
public struct InstalledProgram: Identifiable, Equatable, Sendable {
    public enum Launch: Equatable, Sendable {
        /// Open this file: a program or a shortcut.
        case file(URL)
        /// Ask the Pfanne's Steam to start a game.
        case steam(appID: Int, steam: URL)
    }

    /// Stays the same between scans: `steam:<number>` or `path:<Windows path>`.
    public let id: String
    public var name: String
    public var launch: Launch
    /// The main `.exe`, for the icon and Show in Finder. Nil if it couldn't be worked out.
    public var executable: URL?
    /// Another file to take the icon from, if its shortcut names one.
    public var icon: URL?
    /// The wide picture Steam shows behind the game's Play button.
    public var banner: URL?
    /// The folder whose programs belong to this one, for telling whether it's running.
    public var folder: URL?
    public var isLauncher: Bool
    public var isHidden = false
    /// Added by hand or remembered, so it can be removed from the list again.
    public var isAdded = false
    public var lastStarted: Date?

    public var isSteamGame: Bool {
        if case .steam = launch { return true }
        return false
    }
}

/// A Pfanne's own changes to its program list.
public struct ProgramListSettings: Codable, Equatable, Sendable {
    public struct Added: Codable, Equatable, Sendable {
        /// `C:\…` for programs in the Pfanne, so the Pfanne can be moved; otherwise a Mac path.
        public var path: String
        public var name: String

        public init(path: String, name: String) {
            self.path = path
            self.name = name
        }
    }

    /// Programs without a shortcut that were run or added by hand.
    public var added: [Added] = []
    /// IDs the user hid.
    public var hidden: Set<String> = []
    /// Programs the user marked as a launcher, or as not one.
    public var launchers: [String: Bool] = [:]
    /// When Schnitzel last started each one.
    public var lastStarted: [String: Date] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.added = try container.decodeIfPresent([Added].self, forKey: .added) ?? []
        self.hidden = try container.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
        self.launchers = try container.decodeIfPresent([String: Bool].self, forKey: .launchers) ?? [:]
        self.lastStarted = try container.decodeIfPresent([String: Date].self, forKey: .lastStarted) ?? [:]
    }
}

/// Finds the programs in a Pfanne: shortcuts installers made, Steam's own list, and the
/// ones added by hand. Only reads files; Wine doesn't have to run.
public enum ProgramScanner {
    /// Everything found, hidden ones included, games and programs first, launchers last.
    public static func programs(in pfanne: Pfanne) -> [InstalledProgram] {
        var found: [String: InstalledProgram] = [:]
        func add(_ program: InstalledProgram) {
            if found[program.id] == nil { found[program.id] = program }
        }

        for shortcut in shortcuts(in: pfanne) {
            if let program = program(shortcut: shortcut, in: pfanne) { add(program) }
        }
        if let steam = SteamLibrary.find(in: pfanne) {
            add(program(at: steam.program, name: "Steam", in: pfanne))
            for game in steam.games(in: pfanne) {
                add(InstalledProgram(
                    id: "steam:\(game.appID)", name: game.name, launch: .steam(appID: game.appID, steam: steam.program),
                    executable: mainExecutable(in: game.folder), banner: steam.banner(of: game.appID),
                    folder: game.folder, isLauncher: false,
                    lastStarted: game.lastPlayed))
            }
        }
        let list = pfanne.settings.programList
        for added in list.added {
            let url = added.path.hasPrefix("/") ? URL(filePath: added.path) : WindowsPath.url(for: added.path, in: pfanne)
            guard let url, FileManager.default.fileExists(atPath: url.path) else { continue }
            // A shortcut made since then already covers it, whatever options it adds.
            var program = program(at: url, name: added.name, in: pfanne)
            program.isAdded = true
            if !found.keys.contains(where: { $0 == program.id || $0.hasPrefix(program.id + " ") }) { add(program) }
        }

        return found.values.map { program in
            var program = program
            program.isHidden = list.hidden.contains(program.id)
            program.isLauncher = list.launchers[program.id] ?? program.isLauncher
            program.lastStarted = [program.lastStarted, list.lastStarted[program.id]].compactMap { $0 }.max()
            return program
        }.sorted {
            if $0.isLauncher != $1.isLauncher { return !$0.isLauncher }
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    /// A program file as an entry of the list.
    public static func program(at url: URL, name: String? = nil, in pfanne: Pfanne) -> InstalledProgram {
        let key = WindowsPath.key(for: url, in: pfanne)
        return InstalledProgram(
            id: "path:" + key, name: name ?? url.deletingPathExtension().lastPathComponent, launch: .file(url),
            executable: url, folder: url.deletingLastPathComponent(), isLauncher: KnownLaunchers.contains(key))
    }

    /// The entry to remember after the user ran `file`, or nil if it shouldn't be in the
    /// list: installers and files outside the Pfanne, Windows' own tools, uninstallers.
    public static func entryToRemember(for file: URL, in pfanne: Pfanne) -> ProgramListSettings.Added? {
        guard ["exe", "bat", "cmd", "com"].contains(file.pathExtension.lowercased()),
              let path = WindowsPath.windowsPath(for: file, in: pfanne),
              !isWindowsOwn(path), !path.lowercased().contains("\\temp\\"),
              !isUninstaller(name: file.deletingPathExtension().lastPathComponent, target: path),
              !isInstaller(file) else { return nil }
        let added = entry(for: file, in: pfanne)
        let id = program(at: file, in: pfanne).id
        let known = programs(in: pfanne).contains { program in
            program.id == id || program.id.hasPrefix(id + " ")
                || program.executable.map { WindowsPath.key(for: $0, in: pfanne) == WindowsPath.key(for: file, in: pfanne) } == true
        }
        return known ? nil : added
    }

    /// An entry for any program the user picks to add.
    public static func entry(for file: URL, in pfanne: Pfanne) -> ProgramListSettings.Added {
        .init(path: WindowsPath.windowsPath(for: file, in: pfanne) ?? file.standardizedFileURL.path,
              name: file.deletingPathExtension().lastPathComponent)
    }

    /// Every program file on the Pfanne's C: drive the user might want to run, for picking
    /// one by name. Windows' own files and uninstallers are left out, helpers come last.
    public static func runnableFiles(in pfanne: Pfanne) -> [URL] {
        guard let files = FileManager.default.enumerator(
            at: pfanne.driveC, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { return [] }
        var found: [URL] = []
        var seen = 0
        for case let file as URL in files {
            seen += 1
            // A few seconds at most, however large the games are.
            if seen > 300_000 || found.count >= 2000 { break }
            let name = file.lastPathComponent.lowercased()
            // The users' folders may be links to the Mac's own Documents and so on.
            if files.level == 1 && name == "windows" || files.level >= 10
                // Wine's own stand-ins for Windows programs, and copies of installers that already ran.
                || ["temp", "package cache", "internet explorer", "windows media player", "windows nt"].contains(name)
                || (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                files.skipDescendants()
                continue
            }
            guard ["exe", "msi", "bat", "cmd"].contains(file.pathExtension.lowercased()),
                  !isUninstaller(name: file.deletingPathExtension().lastPathComponent, target: WindowsPath.key(for: file, in: pfanne)) else { continue }
            found.append(file)
        }
        return found.sorted {
            let helpers = (isHelper($0), isHelper($1))
            if helpers.0 != helpers.1 { return !helpers.0 }
            let order = $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }
    }

    // MARK: Shortcuts

    /// Every `.lnk` in the Start Menu and desktop folders, Start Menu first.
    static func shortcuts(in pfanne: Pfanne) -> [URL] {
        let fileManager = FileManager.default
        let users = pfanne.driveC.appending(path: "users")
        let names = ((try? fileManager.contentsOfDirectory(atPath: users.path)) ?? []).sorted()
        let folders = [pfanne.driveC.appending(path: "ProgramData/Microsoft/Windows/Start Menu/Programs")]
            + names.map { users.appending(path: "\($0)/AppData/Roaming/Microsoft/Windows/Start Menu/Programs") }
            + names.map { users.appending(path: "\($0)/Desktop") }
        return folders.flatMap { folder -> [URL] in
            // A Desktop folder may be a link to the Mac's own desktop, which isn't this Pfanne's.
            guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                  let files = fileManager.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            else { return [] }
            var links: [URL] = []
            for case let file as URL in files {
                let name = file.lastPathComponent.lowercased()
                if name == "startup" || name == "administrative tools" || files.level > 5 {
                    files.skipDescendants()
                } else if file.pathExtension.lowercased() == "lnk" {
                    links.append(file)
                }
            }
            return links.sorted { $0.path < $1.path }
        }
    }

    static func program(shortcut file: URL, in pfanne: Pfanne) -> InstalledProgram? {
        guard let shortcut = WindowsShortcut(contentsOf: file) else { return nil }
        let name = file.deletingPathExtension().lastPathComponent
        guard let target = shortcut.target else {
            // Windows Installer looks the program up itself; there's only the name to go by.
            guard shortcut.isAdvertised, !isUninstaller(name: name, target: "") else { return nil }
            return InstalledProgram(id: "path:" + WindowsPath.key(for: file, in: pfanne), name: name, launch: .file(file),
                                    icon: shortcut.iconLocation.flatMap { WindowsPath.url(for: $0, in: pfanne) }, isLauncher: false)
        }
        guard let url = WindowsPath.url(for: target, in: pfanne), WindowsProgram.hasRunnableExtension(url),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        let arguments = shortcut.arguments?.trimmingCharacters(in: .whitespaces) ?? ""
        let key = WindowsPath.key(for: url, in: pfanne)
        guard !isWindowsOwn(key), !isUninstaller(name: name, target: key, arguments: arguments) else { return nil }
        var program = program(at: url, name: name, in: pfanne)
        // The same program with other options (a game's map editor, say) is its own entry.
        if !arguments.isEmpty { program = InstalledProgram(
            id: program.id + " " + arguments, name: name, launch: .file(file), executable: url,
            folder: program.folder, isLauncher: program.isLauncher) }
        program.launch = .file(file)
        program.icon = shortcut.iconLocation.flatMap { WindowsPath.url(for: $0, in: pfanne) }
        return program
    }

    // MARK: What to leave out

    static func isWindowsOwn(_ path: String) -> Bool { path.lowercased().hasPrefix("c:\\windows\\") }

    static func isUninstaller(name: String, target: String, arguments: String = "") -> Bool {
        let file = target.split(separator: "\\").last.map { $0.lowercased() } ?? ""
        return name.range(of: #"\b(un|de)-?inst(all|aller|allieren|allation)?\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            || name.range(of: #"\b(read ?me|web ?site)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            || file.range(of: #"^(unins|uninst)"#, options: .regularExpression) != nil
            || arguments.range(of: #"[-/]+uninstall\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isInstaller(_ file: URL) -> Bool {
        file.deletingPathExtension().lastPathComponent
            .range(of: #"(^|[^a-z])(setup|install|vcredist[^ ]*)([^a-z]|$)|(setup|installer|redist)([^a-z]|$)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: A game's main program

    /// A Steam game's most likely main `.exe`: the largest one in its folder that isn't a
    /// helper. Only for the icon, its name and Show in Finder; Steam itself starts the game.
    /// Remembered until the folder changes, so games aren't searched again at every scan.
    static func mainExecutable(in folder: URL) -> URL? {
        let changed = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let known = mainExecutables.withLock { $0[folder] }
        if let changed, let known, known.changed == changed, known.file.map({ FileManager.default.fileExists(atPath: $0.path) }) != false {
            return known.file
        }
        let file = findMainExecutable(in: folder)
        if let changed { mainExecutables.withLock { $0[folder] = (changed, file) } }
        return file
    }

    private static let mainExecutables = OSAllocatedUnfairLock<[URL: (changed: Date, file: URL?)]>(initialState: [:])

    private static func findMainExecutable(in folder: URL) -> URL? {
        guard let files = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey], options: [.skipsHiddenFiles]) else { return nil }
        var best: (url: URL, level: Int, size: Int)?
        var helper: URL? // better than nothing
        var seen = 0
        for case let file as URL in files {
            seen += 1
            // Enough for any game's program folders, without walking all its data files.
            if seen > 5000 { break }
            if files.level >= 4 { files.skipDescendants() }
            guard file.pathExtension.lowercased() == "exe" else { continue }
            if isHelper(file) {
                helper = helper ?? file
                continue
            }
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            // The top folder wins; below it, size decides.
            let level = files.level == 1 ? 1 : 2
            if best == nil || level < best!.level || (level == best!.level && size > best!.size) {
                best = (file, level, size)
            }
        }
        return best?.url ?? helper
    }

    static func isHelper(_ file: URL) -> Bool {
        isInstaller(file) || file.deletingPathExtension().lastPathComponent
            .range(of: #"crashpad|crash-?(handler|report|sender)|^unins|easyanticheat|battleye|_be$|(helper|service)$|languageselect|prereq|touchup"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// Programs that are there to start games, shown smaller below them.
enum KnownLaunchers {
    /// File names, or endings of paths where the file name alone says too little.
    static let endings = [
        #"\steam.exe"#, #"\rockstar games\launcher\launcherpatcher.exe"#, #"\rockstar games\launcher\launcher.exe"#,
        #"\epicgameslauncher.exe"#, #"\ealauncher.exe"#, #"\eadesktop.exe"#, #"\origin.exe"#,
        #"\ubisoftconnect.exe"#, #"\upc.exe"#, #"\uplay.exe"#, #"\galaxyclient.exe"#,
        #"\battle.net.exe"#, #"\battle.net launcher.exe"#, #"\amazon games.exe"#
    ]

    static func contains(_ path: String) -> Bool {
        let path = path.replacingOccurrences(of: "/", with: "\\").lowercased()
        return endings.contains { path.hasSuffix($0) }
    }
}
