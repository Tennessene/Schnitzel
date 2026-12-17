//
//  SteamLibrary.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import Foundation

/// Valve's text format (VDF), which Steam uses for its library files: names followed by a
/// text or by a group in braces. Only reading, and only what those files use.
enum ValveText {
    indirect enum Value: Equatable {
        case text(String)
        case group([String: Value])

        /// Names aren't case-sensitive; keys are kept in lowercase.
        subscript(_ name: String) -> Value? {
            if case .group(let values) = self { return values[name.lowercased()] }
            return nil
        }
        var text: String? {
            if case .text(let text) = self { return text }
            return nil
        }
        var values: [Value] {
            if case .group(let values) = self { return Array(values.values) }
            return []
        }
    }

    static func parse(_ text: String) -> Value? {
        var tokens = Tokens(text: text)
        return group(&tokens, depth: 0)
    }

    private static func group(_ tokens: inout Tokens, depth: Int) -> Value? {
        guard depth < 32 else { return nil }
        var values: [String: Value] = [:]
        while let token = tokens.next() {
            switch token {
            case .close:
                return depth > 0 ? .group(values) : nil
            case .open:
                return nil
            case .text(let name):
                switch tokens.next() {
                case .text(let value): values[name.lowercased()] = .text(value)
                case .open:
                    guard let inner = group(&tokens, depth: depth + 1) else { return nil }
                    values[name.lowercased()] = inner
                case .close, nil: return nil
                }
            }
        }
        return depth == 0 ? .group(values) : nil // a group that never closes: cut-off file
    }

    private enum Token { case text(String), open, close }

    private struct Tokens {
        private var rest: Substring.UnicodeScalarView

        init(text: String) { rest = Substring(text).unicodeScalars }

        mutating func next() -> Token? {
            while let first = rest.first {
                rest.removeFirst()
                switch first {
                case "{": return .open
                case "}": return .close
                case "\"": return quoted()
                case "/" where rest.first == "/":
                    while let scalar = rest.first, scalar != "\n" { _ = scalar; rest.removeFirst() }
                case _ where first.properties.isWhitespace: continue
                default:
                    var word = String.UnicodeScalarView([first])
                    while let scalar = rest.first, !scalar.properties.isWhitespace, !"{}\"".unicodeScalars.contains(scalar) {
                        word.append(scalar)
                        rest.removeFirst()
                    }
                    return .text(String(word))
                }
            }
            return nil
        }

        private mutating func quoted() -> Token? {
            var text = String.UnicodeScalarView()
            while let scalar = rest.popFirst() {
                switch scalar {
                case "\"": return .text(String(text))
                case "\\":
                    guard let escaped = rest.popFirst() else { return nil }
                    switch escaped {
                    case "n": text.append("\n")
                    case "t": text.append("\t")
                    default: text.append(escaped)
                    }
                default: text.append(scalar)
                }
            }
            return nil
        }
    }
}

/// A game installed through the Steam in a Pfanne.
public struct SteamGame: Equatable, Sendable {
    public let appID: Int
    public let name: String
    /// `steamapps/common/<game>`.
    public let folder: URL
    public let lastPlayed: Date?
}

/// Steam's own list of what it has installed in a Pfanne, read from its files.
public struct SteamLibrary: Sendable {
    /// `steam.exe`
    public let program: URL

    /// Finds Steam in its usual folders.
    public static func find(in pfanne: Pfanne) -> SteamLibrary? {
        ["Program Files (x86)/Steam/steam.exe", "Program Files/Steam/steam.exe"]
            .map { pfanne.driveC.appending(path: $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
            .map(SteamLibrary.init(program:))
    }

    /// The installed games, without Steam's own helper packages.
    public func games(in pfanne: Pfanne) -> [SteamGame] {
        var games: [Int: SteamGame] = [:]
        for library in folders(in: pfanne) {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? []
            for file in files where file.hasPrefix("appmanifest_") && file.hasSuffix(".acf") {
                guard let text = Self.text(library.appending(path: file)),
                      let game = Self.game(manifest: text, library: library), games[game.appID] == nil else { continue }
                games[game.appID] = game
            }
        }
        return games.values.sorted { $0.appID < $1.appID }
    }

    /// The wide picture behind a game's Play button in Steam: the one the user chose there, or
    /// else the one Steam downloaded. Nil until Steam has shown the game once.
    func banner(of appID: Int) -> URL? {
        let folder = program.deletingLastPathComponent(), fileManager = FileManager.default
        func newest(_ files: [URL]) -> URL? {
            files.compactMap { file in
                (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { (file, $0) }
            }.max { $0.1 < $1.1 }?.0
        }
        func contents(_ folder: URL) -> [URL] {
            ((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []).map { folder.appending(path: $0) }
        }
        let chosen = contents(folder.appending(path: "userdata")).flatMap { user in
            ["png", "jpg", "jpeg"].map { user.appending(path: "config/grid/\(appID)_hero.\($0)") }
        }
        if let chosen = newest(chosen) { return chosen }
        // Steam has moved these around: next to the others, in a folder per game, and in a
        // folder per version of the picture inside that. Old ones stay, so the newest counts.
        let cache = folder.appending(path: "appcache/librarycache"), game = cache.appending(path: "\(appID)")
        return newest([cache.appending(path: "\(appID)_library_hero.jpg"), game.appending(path: "library_hero.jpg")]
                      + contents(game).map { $0.appending(path: "library_hero.jpg") })
    }

    /// Every `steamapps` folder: Steam's own and the ones on other drives or in other folders.
    func folders(in pfanne: Pfanne) -> [URL] {
        let own = program.deletingLastPathComponent().appending(path: "steamapps", directoryHint: .isDirectory)
        let list = Self.text(own.appending(path: "libraryfolders.vdf")).flatMap(ValveText.parse)
        let others = (list?["libraryfolders"]?.values ?? [])
            // Older files name the folder directly instead of in a group.
            .compactMap { $0["path"]?.text ?? $0.text }
            .compactMap { WindowsPath.url(for: $0, in: pfanne)?.appending(path: "steamapps", directoryHint: .isDirectory) }
        var seen = Set<String>()
        return ([own] + others).filter { seen.insert(WindowsPath.key(for: $0, in: pfanne)).inserted }
    }

    static func game(manifest: String, library: URL) -> SteamGame? {
        guard let state = ValveText.parse(manifest)?["AppState"],
              let appID = state["appid"]?.text.flatMap(Int.init),
              let name = state["name"]?.text, !name.isEmpty,
              let folder = state["installdir"]?.text, !folder.isEmpty, folder != "..", !folder.contains("/"), !folder.contains("\\"),
              // Bit 4: fully installed (it may still want an update). Without it, the game is
              // still downloading or was removed.
              let flags = state["StateFlags"]?.text.flatMap(Int.init), flags & 4 != 0,
              !isHelperPackage(appID: appID, name: name) else { return nil }
        let played = state["LastPlayed"]?.text.flatMap(TimeInterval.init) ?? 0
        return SteamGame(
            appID: appID, name: name,
            folder: library.appending(path: "common", directoryHint: .isDirectory).appending(path: folder, directoryHint: .isDirectory),
            lastPlayed: played > 0 ? Date(timeIntervalSince1970: played) : nil)
    }

    /// Packages Steam installs for its games, which can't be played themselves.
    static func isHelperPackage(appID: Int, name: String) -> Bool {
        appID == 228980 || name.hasPrefix("Steamworks ") || name.hasPrefix("Steam Linux Runtime")
            || name.range(of: #"^Proton( [0-9]| Experimental| Hotfix| EasyAntiCheat| BattlEye|$)"#, options: .regularExpression) != nil
    }

    private static func text(_ url: URL) -> String? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 4 << 20,
              let data = try? Data(contentsOf: url) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
