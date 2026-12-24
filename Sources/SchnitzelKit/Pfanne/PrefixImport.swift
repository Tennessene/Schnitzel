//
//  PrefixImport.swift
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

/// A CrossOver bottle or a Sikarugir (Kegworks, Wineskin) wrapper that can become a Pfanne.
///
/// Only ever read. The import copies its Windows files and registry; what belongs to the other app
/// (its engine, launcher and graphics) isn't touched or taken along. Where things are: a bottle is a prefix
/// with a `cxbottle.conf`; a wrapper has its prefix in `Contents/SharedSupport/prefix` and its settings in
/// `Info.plist` (names from Sikarugir's open source Configure).
public struct ImportSource: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case bottle, wrapper }

    public let kind: Kind
    public let name: String
    /// The bottle's folder or the wrapper's app.
    public let url: URL
    /// The folder with `drive_c` and the registry files.
    public let prefix: URL
    public var id: URL { url }

    static let wrapperPrefixes = ["Contents/SharedSupport/prefix", "Contents/Resources"]

    /// What `url` is, or nil if it's neither.
    public static func inspect(_ url: URL) -> ImportSource? {
        func isPrefix(_ folder: URL) -> Bool {
            ComponentInspector.isDirectory(folder.appending(path: "drive_c")) && ComponentInspector.isFile(folder.appending(path: "system.reg"))
        }
        let url = url.standardizedFileURL
        if url.pathExtension.lowercased() == "app" {
            guard let prefix = wrapperPrefixes.map({ url.appending(path: $0, directoryHint: .isDirectory) }).first(where: isPrefix) else { return nil }
            return ImportSource(kind: .wrapper, name: url.deletingPathExtension().lastPathComponent, url: url, prefix: prefix)
        }
        guard ComponentInspector.isFile(url.appending(path: "cxbottle.conf")), isPrefix(url) else { return nil }
        return ImportSource(kind: .bottle, name: url.lastPathComponent, url: url, prefix: url)
    }

    /// Looks where both are usually kept. Only names and a few files are read.
    public static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            applications: URL = URL(filePath: "/Applications")) -> [ImportSource] {
        func contents(_ folder: URL) -> [URL] {
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        }
        let bottles = contents(home.appending(path: "Library/Application Support/CrossOver/Bottles"))
        let apps = [applications, home.appending(path: "Applications")].flatMap(contents)
        // Wrappers are often in a folder of their own, such as ~/Applications/Sikarugir.
        let wrappers = apps.flatMap { $0.pathExtension == "app" ? [$0] : contents($0) }.filter { $0.pathExtension == "app" }
        return (bottles + wrappers).compactMap(inspect).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Whether a Wine server runs for the prefix, whoever started it. Copying then could catch the
    /// registry and games half-written. Every Wine holds a lock in `/tmp/.wine-<user>` named after the folder.
    public var isInUse: Bool { Self.isInUse(prefix) }

    static func isInUse(_ prefix: URL, locks: String = "/tmp/.wine-\(getuid())") -> Bool {
        var info = stat()
        guard stat(prefix.path, &info) == 0 else { return false }
        let name = "server-\(String(UInt64(bitPattern: Int64(info.st_dev)), radix: 16))-\(String(info.st_ino, radix: 16))"
        let file = open("\(locks)/\(name)/lock", O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { return false }
        defer { close(file) }
        var lock = flock(l_start: 0, l_len: 1, l_pid: 0, l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET))
        return fcntl(file, F_GETLK, &lock) == 0 && lock.l_type != Int16(F_UNLCK)
    }

    /// What it was set to, as far as Schnitzel has the same.
    public struct Settings: Sendable, Equatable {
        public var windowsVersion: WinVersion?
        public var sync: EnhancedSync?
        public var highResolutionMode = false
        /// A wrapper's own program, as a Windows path, and its options.
        public var program: String?
        public var programOptions = ""
        /// What the user should know, in sentences.
        public var notes: [String] = []
    }

    /// Throws if it can't become a Pfanne.
    public func settings() throws -> Settings {
        let system = RegistryFile(prefix.appending(path: "system.reg")), user = RegistryFile(prefix.appending(path: "user.reg"))
        // Schnitzel's engines run 32-bit programs in 64-bit Windows only.
        guard !system.text.prefix(400).contains("#arch=win32") else { throw ImportError.only32Bit(name) }

        var settings = Settings()
        settings.windowsVersion = system.value(#"Software\\Microsoft\\Windows NT\\CurrentVersion"#, "CurrentBuildNumber")
            .flatMap(Int.init).map(Self.windowsVersion(build:))
        settings.highResolutionMode = user.value(#"Software\\Wine\\Mac Driver"#, "RetinaMode")?.lowercased().hasPrefix("y") == true

        let variables: [String: String]
        var graphics: String?
        switch kind {
        case .bottle:
            variables = Self.variables(inBottleSettings: (try? String(contentsOf: url.appending(path: "cxbottle.conf"), encoding: .utf8)) ?? "")
            graphics = ["dxvk": "DXVK", "dxmt": "DXMT"][variables["CX_GRAPHICS_BACKEND"]?.lowercased() ?? ""]
        case .wrapper:
            let info = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist")) as? [String: Any] ?? [:]
            func text(_ key: String) -> String { info[key].map { "\($0)" }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            variables = ["WINEMSYNC": text("WINEMSYNC"), "WINEESYNC": text("WINEESYNC")]
            graphics = text("DXVK") == "1" ? "DXVK" : text("DXMT") == "1" ? "DXMT" : nil
            settings.program = Self.windowsPath(ofWrapperProgram: text("Program Name and Path"))
            settings.programOptions = text("Program Flags")
            if !text("CLI Custom Commands").isEmpty { settings.notes.append("Its custom commands aren't taken over.") }
        }
        if variables["WINEMSYNC"] == "1" { settings.sync = .msync } else if variables["WINEESYNC"] == "1" { settings.sync = .esync }
        if let graphics {
            settings.notes.append("It used \(graphics) for everything. Schnitzel picks the graphics for each game; if one looks wrong, change it on the game's page.")
        }
        return settings
    }

    static func windowsVersion(build: Int) -> WinVersion {
        switch build {
        case 22000...: return .win11
        case 10000...: return .win10
        case 9600...: return .win81
        case 9200...: return .win8
        case 6000...: return .win7
        default: return .winXP
        }
    }

    /// The `[EnvironmentVariables]` part of a `cxbottle.conf`: lines such as `"WINEMSYNC" = "1"`; `;` starts a comment.
    static func variables(inBottleSettings text: String) -> [String: String] {
        var variables: [String: String] = [:], isInside = false
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("[") { isInside = line.lowercased() == "[environmentvariables]"; continue }
            let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
            guard isInside, line.hasPrefix("\""), parts.count >= 5, parts[2].trimmingCharacters(in: .whitespaces) == "=" else { continue }
            variables[String(parts[1])] = String(parts[3])
        }
        return variables
    }

    /// Wrappers name a program from drive C on, without the letter: `/Program Files/Game/game.exe`.
    static func windowsPath(ofWrapperProgram path: String) -> String? {
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")).replacingOccurrences(of: "/", with: "\\")
        guard clean.count > 1, !clean.lowercased().hasSuffix("nothing.exe") else { return nil }
        let isFromC = clean.dropFirst().hasPrefix(":")
        return isFromC ? clean : "C:\\" + clean.drop { $0 == "\\" }
    }
}

public enum ImportError: Error, LocalizedError, Equatable {
    case only32Bit(String)
    case inUse(String)
    case noSpace(needed: Int64, free: Int64)

    public var errorDescription: String? {
        switch self {
        case .only32Bit(let name):
            return "“\(name)” is a 32-bit Windows, which Schnitzel's engine can't use. Make a new \(SchnitzelInfo.pfanneSingular) and install its programs there; 32-bit programs run in it too."
        case .inUse(let name):
            return "Something is still running in “\(name)”. Quit it, or wait until it's done, and try again."
        case .noSpace(let needed, let free):
            return "The copy needs \(needed.formatted(.byteCount(style: .file))), but only \(free.formatted(.byteCount(style: .file))) are free."
        }
    }
}

/// Copies a source's Windows files into a new Pfanne.
public enum PrefixImport {
    /// Windows' user name in Schnitzel's engines (Wine patch 0003).
    static let userName = "schnitzel"

    /// Writes the source's settings over a new Pfanne's.
    public static func apply(_ found: ImportSource.Settings, name: String, to settings: inout PfanneSettings) {
        if let version = found.windowsVersion { settings.wine.windowsVersion = version }
        if let sync = found.sync { settings.wine.enhancedSync = sync }
        settings.wine.highResolutionMode = found.highResolutionMode
        guard let program = found.program else { return }
        settings.programList.added.append(.init(path: program, name: name))
        if !found.programOptions.isEmpty {
            settings.changeSettings(of: program) { $0.commandLineAppend = found.programOptions }
        }
    }

    /// Makes `prefix` a copy of the source's. On the same APFS disk the copy shares its space with the
    /// original until one of them changes. Can take minutes on another disk; call it off the main thread.
    public static func copy(_ source: ImportSource, to prefix: URL) throws {
        guard !source.isInUse else { throw ImportError.inUse(source.name) }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: prefix, withIntermediateDirectories: true)
        // A wrapper's drive_c may itself be a link.
        let original = source.prefix.appending(path: "drive_c").resolvingSymlinksInPath()
        let driveC = prefix.appending(path: "drive_c", directoryHint: .isDirectory)
        try checkSpace(for: original, in: prefix)
        try fileManager.copyItem(at: original, to: driveC)
        // Not .update-timestamp: without it, Wine brings the prefix up to date with the new engine.
        for file in ["system.reg", "user.reg", "userdef.reg", "winetricks.log"] {
            let from = source.prefix.appending(path: file)
            if fileManager.fileExists(atPath: from.path) { try fileManager.copyItem(at: from, to: prefix.appending(path: file)) }
        }
        let roots = [(original, driveC), (source.prefix, prefix)]
        try copyDrives(from: source.prefix, to: prefix, roots: roots)
        try separateLinks(in: driveC, original: original, roots: roots)
        try renameUser(in: driveC.appending(path: "users"))
        try removeGraphicsOverrides(prefix.appending(path: "user.reg"))
        // It may have been started while it was copied.
        guard !source.isInUse else { throw ImportError.inUse(source.name) }
    }

    private static func checkSpace(for original: URL, in target: URL) throws {
        let keys: Set<URLResourceKey> = [.volumeIdentifierKey, .volumeSupportsFileCloningKey, .volumeAvailableCapacityForImportantUsageKey]
        let from = try original.resourceValues(forKeys: keys), to = try target.resourceValues(forKeys: keys)
        if to.volumeSupportsFileCloning == true, let a = from.volumeIdentifier, let b = to.volumeIdentifier, a.isEqual(b) { return }
        var needed: Int64 = 0
        let files = FileManager.default.enumerator(at: original, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        while let file = files?.nextObject() as? URL {
            needed += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        let free = to.volumeAvailableCapacityForImportantUsage ?? .max
        guard free > needed + 1_000_000_000 else { throw ImportError.noSpace(needed: needed, free: free) }
    }

    /// The drive letters. C: is the copy; the others keep pointing where they did.
    private static func copyDrives(from source: URL, to prefix: URL, roots: [(URL, URL)]) throws {
        let fileManager = FileManager.default
        let old = source.appending(path: "dosdevices"), new = prefix.appending(path: "dosdevices")
        try fileManager.createDirectory(at: new, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(atPath: new.appending(path: "c:").path, withDestinationPath: "../drive_c")
        for name in (try? fileManager.contentsOfDirectory(atPath: old.path)) ?? []
        where name.lowercased() != "c:" && name.range(of: "^[A-Za-z]:$", options: .regularExpression) != nil {
            guard let target = try? fileManager.destinationOfSymbolicLink(atPath: old.appending(path: name).path) else { continue }
            try fileManager.createSymbolicLink(atPath: new.appending(path: name.lowercased()).path,
                                               withDestinationPath: separated(target, in: old, roots: roots) ?? target)
        }
    }

    /// Links in the copy that lead into the original would let programs change it, so they get the
    /// same place in the copy. Relative links out of the original keep their target.
    static func separateLinks(in driveC: URL, original: URL, roots: [(URL, URL)]) throws {
        let fileManager = FileManager.default
        guard let files = fileManager.enumerator(at: driveC, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return }
        let base = driveC.resolvingSymlinksInPath().path
        var links: [URL] = []
        for case let file as URL in files where (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { links.append(file) }
        for link in links {
            let folder = link.deletingLastPathComponent().resolvingSymlinksInPath().path
            guard folder.hasPrefix(base) else { continue }
            let target = try fileManager.destinationOfSymbolicLink(atPath: link.path)
            guard let better = separated(target, in: URL(filePath: original.path + folder.dropFirst(base.count)), roots: roots) else { continue }
            try fileManager.removeItem(at: link)
            try fileManager.createSymbolicLink(atPath: link.path, withDestinationPath: better)
        }
    }

    /// Where a link from `folder` in the original has to point in the copy; nil if it can stay as it is.
    static func separated(_ target: String, in folder: URL, roots: [(URL, URL)]) -> String? {
        let isRelative = !target.hasPrefix("/")
        let full = isRelative ? URL(filePath: folder.path + "/" + target).standardizedFileURL.path : URL(filePath: target).standardizedFileURL.path
        for (from, to) in roots {
            for root in Set([from.standardizedFileURL.path, from.resolvingSymlinksInPath().path]).map({ $0.hasSuffix("/") ? String($0.dropLast()) : $0 }) {
                guard full.lowercased() == root.lowercased() || full.lowercased().hasPrefix(root.lowercased() + "/") else { continue }
                return isRelative ? nil : to.standardizedFileURL.path.trimmingSuffix("/") + full.dropFirst(root.count)
            }
        }
        return isRelative ? full : nil
    }

    /// Savegames and settings are in the Windows user's folder. Schnitzel's engine has a user name of its
    /// own, so the folder gets that one; the old name stays as a link, because programs remember paths.
    static func renameUser(in users: URL) throws {
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: users.appending(path: userName).path) else { return }
        let shared = ["public", "default", "default user", "all users"]
        let folders = ((try? fileManager.contentsOfDirectory(at: users, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey])) ?? [])
            .filter { folder in
                let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return values?.isDirectory == true && values?.isSymbolicLink != true && !shared.contains(folder.lastPathComponent.lowercased())
            }
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        let usual = ["crossover", "sikarugir", "kegworks", "wineskin", NSUserName().lowercased()]
        let folder = usual.lazy.compactMap { name in folders.first { $0.lastPathComponent.lowercased() == name } }.first
            ?? folders.max { date($0) < date($1) }
        guard let folder else { return }
        let old = folder.lastPathComponent
        try fileManager.moveItem(at: folder, to: users.appending(path: userName))
        try fileManager.createSymbolicLink(atPath: users.appending(path: old).path, withDestinationPath: userName)
    }

    /// Takes the choice between DirectX layers out of the copied registry; Schnitzel writes its own. Entries with
    /// a star, which Winetricks makes, would win over those.
    static func removeGraphicsOverrides(_ file: URL) throws {
        guard let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .isoLatin1) else { return }
        let names = Set(PfanneRegistry.managedGraphicsDLLs.flatMap { ["\"\($0)\"=", "\"*\($0)\"="] })
        var isInside = false
        let lines = text.components(separatedBy: "\n").filter { line in
            if line.hasPrefix("[") { isInside = line.lowercased().hasPrefix(#"[software\\wine\\dlloverrides]"#) }
            return !(isInside && names.contains { line.lowercased().hasPrefix($0) })
        }
        guard let new = lines.joined(separator: "\n").data(using: .isoLatin1), new != data else { return }
        try new.write(to: file, options: .atomic)
    }
}

/// Reads single values from Wine's registry files (`system.reg`, `user.reg`).
struct RegistryFile {
    let text: String

    init(text: String) { self.text = text }

    init(_ url: URL) {
        text = (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .isoLatin1) } ?? ""
    }

    /// A text value; `key` as in the file, with doubled backslashes.
    func value(_ key: String, _ name: String) -> String? {
        guard let start = text.range(of: "\n[\(key)]", options: .caseInsensitive) else { return nil }
        let rest = text[start.upperBound...]
        let section = rest[..<(rest.range(of: "\n[")?.lowerBound ?? rest.endIndex)]
        guard let value = section.range(of: "\n\"\(name)\"=\"", options: .caseInsensitive) else { return nil }
        return section[value.upperBound...].firstIndex(of: "\"").map { String(section[value.upperBound..<$0]) }
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : self }
}
