//
//  Winetricks.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation

/// Winetricks (LGPL-2.1), the community script that installs Windows extras such as Visual C++
/// runtimes and fonts. A pinned copy ships inside the app (`Resources/winetricks`); it unpacks
/// Microsoft's downloads with the engine's `bin/cabextract` (from engine 26.3.0-9 on).
public enum Winetricks {
    /// One thing Winetricks can install or change: a "verb".
    public struct Verb: Equatable, Sendable, Identifiable, Hashable {
        public var id: String { name }
        public let name: String
        public let category: Category
        public let title: String
        public let publisher: String?
        public let year: String?
    }

    /// The categories the Pfanne page offers. Winetricks also has `apps`, `benchmarks` and
    /// `games`, which install whole programs: those go through Install instead.
    public enum Category: String, CaseIterable, Sendable {
        case dlls, fonts, settings

        public func pretty() -> String {
            switch self {
            case .dlls: return "Libraries and runtimes"
            case .fonts: return "Fonts"
            case .settings: return "Settings"
            }
        }
    }

    /// The verbs in the script, read from its `w_metadata` lines without running it.
    public static func verbs(inScript text: String) -> [Verb] {
        var verbs: [Verb] = []
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            guard line.hasPrefix("w_metadata ") else { continue }
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            guard words.count >= 3, let category = Category(rawValue: String(words[2])) else { continue }
            var fields: [String: String] = [:]
            // The fields follow on lines of their own, each ending in a backslash but the last.
            var continues = line.hasSuffix("\\")
            while continues, index < lines.count {
                let field = lines[index].trimmingCharacters(in: .whitespaces)
                index += 1
                continues = field.hasSuffix("\\")
                let body = continues ? String(field.dropLast()).trimmingCharacters(in: .whitespaces) : field
                guard let equals = body.firstIndex(of: "=") else { continue }
                var value = String(body[body.index(after: equals)...])
                if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 { value = String(value.dropFirst().dropLast()) }
                fields[String(body[..<equals])] = value
            }
            guard let title = fields["title"] else { continue }
            verbs.append(Verb(name: String(words[1]), category: category, title: title,
                              publisher: fields["publisher"], year: fields["year"]))
        }
        return verbs
    }

    /// The pinned script's version (`WINETRICKS_VERSION=` near its top).
    public static func version(ofScript text: String) -> String? {
        text.split(separator: "\n").prefix(40).first { $0.hasPrefix("WINETRICKS_VERSION=") }
            .map { String($0.dropFirst("WINETRICKS_VERSION=".count)) }
    }

    /// Whether the Pfanne's engine has the `cabextract` Winetricks needs.
    public static func engineHasCabextract(_ runtime: WineRuntime) -> Bool {
        FileManager.default.isExecutableFile(atPath: runtime.engineRoot.appending(path: "bin/cabextract").path)
    }

    /// `~/Library/Caches/Schnitzel/Winetricks`: Microsoft's downloads, kept for the next Pfanne.
    public static func cacheFolder() -> URL {
        SchnitzelInfo.cachesFolder().appending(path: "Winetricks", directoryHint: .isDirectory)
    }

    /// What Winetricks needs besides the Pfanne's own Wine environment.
    static func environment(for runtime: WineRuntime) -> [String: String] {
        let wine = runtime.environment()
        return [
            "WINE": runtime.wineBinary.path,
            "WINESERVER": runtime.wineserverBinary.path,
            "W_CACHE": cacheFolder().path,
            // The pinned version stays; newer ones come with the app.
            "WINETRICKS_LATEST_VERSION_CHECK": "disabled",
            // macOS drops DYLD_ variables when it starts /bin/sh, so Wine would lose its
            // libraries. Winetricks sets this one back for the Wine it starts.
            "WINETRICKS_FALLBACK_LIBRARY_PATH": wine["DYLD_FALLBACK_LIBRARY_PATH"] ?? "",
        ]
    }

    /// Runs `script` with `verbs` in the Pfanne, without questions. The output goes to a run
    /// log, as for any program. Throws if the engine has no cabextract.
    public static func run(_ verbs: [String], script: URL, runtime: WineRuntime) throws -> Wine.Run {
        guard engineHasCabextract(runtime) else { throw WinetricksError.noCabextract(runtime.engine.version) }
        guard !verbs.isEmpty, verbs.allSatisfy(isSafeVerb) else { throw WinetricksError.badVerb(verbs.joined(separator: " ")) }
        try FileManager.default.createDirectory(at: cacheFolder(), withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [script.path, "--unattended"] + verbs
        process.environment = runtime.environment(extra: environment(for: runtime))
        process.currentDirectoryURL = runtime.pfanne.url
        process.qualityOfService = .userInitiated
        let log = try RunLog.create(for: runtime, name: "winetricks")
        let events = try process.runStream(name: "winetricks", fileHandle: log.handle)
        RunLog.watch(log.url)
        return Wine.Run(events: events, log: log.url)
    }

    /// Verb names are letters, digits, `_`, `-`, `.` and `=` (settings such as `win10` or
    /// `renderer=vulkan`); nothing the shell could read as an option or a command.
    static func isSafeVerb(_ verb: String) -> Bool {
        guard let first = verb.first, first.isLetter || first.isNumber else { return false }
        return verb.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || "_-.=".contains($0) }
    }
}

public enum WinetricksError: Error, LocalizedError, Equatable {
    case noCabextract(String)
    case badVerb(String)
    case failed(String, URL)

    public var errorDescription: String? {
        switch self {
        case .noCabextract(let engine):
            return "Winetricks needs a newer engine than \(engine) (26.3.0-9 or later). Choose one under Versions, or download it in Components."
        case .badVerb(let verbs):
            return "“\(verbs)” isn't something Winetricks can install."
        case .failed(let verbs, _):
            return "Winetricks couldn't install \(verbs). Show the log for details."
        }
    }
}
