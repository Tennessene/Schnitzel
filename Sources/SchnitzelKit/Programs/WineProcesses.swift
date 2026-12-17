//
//  WineProcesses.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import Darwin
import Foundation

/// A running Windows program, as macOS sees it.
///
/// Wine runs each Windows program as its own macOS process. Its arguments start with the
/// program's path and its environment names the Pfanne, so Schnitzel can tell what runs
/// where, also for programs another program started (a game started by Steam).
public struct WineProcess: Equatable, Sendable {
    public let pid: Int32
    /// The Wine prefix it runs in.
    public let prefix: String
    /// `C:\…`, or a Mac path for a program started by one.
    public let program: String
    /// The variables in `kept` it was started with.
    public let environment: [String: String]

    /// What another process has to have in common with the running ones to join them: the
    /// engine's folder, and the sync method, which Wine refuses to mix.
    static let kept: Set<String> = ["WINEDLLPATH", "WINEMSYNC", "WINEESYNC"]

    public init(pid: Int32, prefix: String, program: String, environment: [String: String] = [:]) {
        self.pid = pid
        self.prefix = prefix
        self.program = program
        self.environment = environment
    }

    /// Whether it runs in this Pfanne.
    public func runs(in pfanne: Pfanne) -> Bool {
        let prefixes = [pfanne.prefixURL.standardizedFileURL.path, pfanne.prefixURL.resolvingSymlinksInPath().path]
        return prefixes.contains(prefix) || prefixes.contains(URL(filePath: prefix).resolvingSymlinksInPath().path)
    }

    /// Whether it was started with the same sync method. Wine refuses to mix them: a program with
    /// another one quits at once, without a message.
    public func usesSync(of settings: PfanneSettings) -> Bool {
        var wanted: [String: String] = [:]
        settings.environmentVariables(wineEnv: &wanted)
        return ["WINEMSYNC", "WINEESYNC"].allSatisfy { (environment[$0] ?? "0") == (wanted[$0] ?? "0") }
    }

    /// Every Wine process of this user. Takes a few milliseconds; call it off the main thread.
    public static func all() -> [WineProcess] {
        pids().compactMap { pid in arguments(of: pid).flatMap { parse(pid: pid, $0) } }
    }

    /// Reads what `KERN_PROCARGS2` returns: the argument count, the path of the Mac program,
    /// then the arguments and the environment, each ending in a zero byte.
    static func parse(pid: Int32, _ bytes: [UInt8]) -> WineProcess? {
        guard bytes.count > 4 else { return nil }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var fields = bytes[4...].split(separator: 0, omittingEmptySubsequences: true).lazy
            .map { String(decoding: $0, as: UTF8.self) }.makeIterator()
        guard let executable = fields.next(),
              // Wine's loader, or the link to it that gives a program its name in the Dock.
              executable.split(separator: "/").last?.lowercased().hasPrefix("wine") == true || executable.contains("/winetemp-"),
              !executable.hasSuffix("/wineserver"), count > 0 else { return nil }
        // Wine shortens the list when it renames a process, so the count can be too high:
        // look for the environment among everything after the program's path.
        guard let program = fields.next()?.trimmingCharacters(in: .whitespaces), !program.isEmpty else { return nil }
        var prefix: String?
        var environment: [String: String] = [:]
        while let field = fields.next() {
            guard field.hasPrefix("WINE"), let equals = field.firstIndex(of: "=") else { continue }
            let name = String(field[..<equals]), value = String(field[field.index(after: equals)...])
            if name == "WINEPREFIX" { prefix = prefix ?? value } else if kept.contains(name) { environment[name] = value }
        }
        return prefix.map { WineProcess(pid: pid, prefix: $0, program: program, environment: environment) }
    }

    private static func pids() -> [Int32] {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&name, 4, nil, &size, nil, 0) == 0 else { return [] }
        // Room for processes that start in between.
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
        size = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&name, 4, &list, &size, nil, 0) == 0 else { return [] }
        return list.prefix(size / MemoryLayout<kinfo_proc>.stride).map(\.kp_proc.p_pid).filter { $0 > 0 }
    }

    private static func arguments(of pid: Int32) -> [UInt8]? {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0 else { return nil }
        return Array(bytes.prefix(size))
    }
}

/// What runs in one Pfanne.
public struct PfanneActivity: Equatable, Sendable {
    /// Process IDs per program of the list.
    public var programs: [InstalledProgram.ID: Set<Int32>] = [:]
    /// Running programs that aren't in the list, such as an installer: process IDs per file name.
    public var otherPrograms: [String: Set<Int32>] = [:]
    public var others: [String] { otherPrograms.keys.sorted() }
    /// Whether any Wine process is left, Windows' own background ones included.
    public var isActive = false
    /// Whether anything but Windows' own background processes is left. Those exit by
    /// themselves soon after the last program; everything else has to be closed.
    public var hasPrograms = false

    public init() {}

    /// Sorts `processes` by the program they belong to: the one whose `.exe` it is, or else
    /// the one with the closest folder around it. So `GTA5.exe` counts for GTA V, not for
    /// Steam, although the game is inside Steam's folder.
    public init(processes: [WineProcess], programs: [InstalledProgram], in pfanne: Pfanne) {
        let candidates = programs.map { program in
            (id: program.id,
             executable: program.executable.map { WindowsPath.key(for: $0, in: pfanne) },
             folder: program.folder.map { WindowsPath.key(for: $0, in: pfanne) }.flatMap { folder in
                 // `C:\…` on the Pfanne's C: drive, a Mac path anywhere else.
                 Self.isShared(folder) ? nil : folder + (folder.hasPrefix("/") ? "/" : "\\")
             })
        }
        for process in processes where process.runs(in: pfanne) {
            isActive = true
            // Without a folder it's one of Windows' own tools, such as the `start.exe` that
            // Schnitzel starts programs with.
            let hasFolder = process.program.contains { $0 == "\\" || $0 == "/" }
            let path = hasFolder ? WindowsPath.key(for: process.program, in: pfanne)
                : "c:\\windows\\system32\\" + process.program.lowercased()
            if !Self.isWindowsBackground(path) { hasPrograms = true }
            let exact = candidates.filter { $0.executable == path }.map(\.id)
            if !exact.isEmpty {
                for id in exact { self.programs[id, default: []].insert(process.pid) }
                continue
            }
            let file = path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? path
            guard !Self.isBackground(file), !ProgramScanner.isWindowsOwn(path) else { continue }
            let around = candidates.filter { $0.folder.map(path.hasPrefix) == true }
            if let closest = around.map({ $0.folder!.count }).max() {
                for candidate in around where candidate.folder!.count == closest {
                    self.programs[candidate.id, default: []].insert(process.pid)
                }
            } else {
                // `key` is lowercase; show the name as the program has it.
                let name = process.program.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? file
                otherPrograms[name, default: []].insert(process.pid)
            }
        }
    }

    /// Folders many programs share, where being inside says nothing.
    private static func isShared(_ folder: String) -> Bool {
        ["c:", "c:\\program files", "c:\\program files (x86)", "c:\\windows", "c:\\windows\\system32", "/", "/applications"].contains(folder)
            || folder.range(of: #"^c:\\users\\[^\\]+(\\(desktop|downloads|documents))?$"#, options: .regularExpression) != nil
            || folder.range(of: #"^/users/[^/]+(/(desktop|downloads|documents))?$"#, options: .regularExpression) != nil
    }

    private static func isWindowsBackground(_ path: String) -> Bool {
        ProgramScanner.isWindowsOwn(path) && ["services.exe", "winedevice.exe", "plugplay.exe", "svchost.exe", "explorer.exe", "rpcss.exe",
                                              "conhost.exe", "tabtip.exe", "start.exe", "wineboot.exe", "winemenubuilder.exe"]
            .contains(path.split(separator: "\\").last.map(String.init) ?? "")
    }

    /// Helpers that keep running, or run on their own, while the program itself is closed.
    private static func isBackground(_ file: String) -> Bool {
        file.range(of: #"^(rockstarservice|steamservice|beservice.*|easyanticheat.*|rockstarerrorhandler|socialclubhelper|gameoverlayui.*|unitycrashhandler.*|crashpad_handler|crashhandler.*|crashreport.*|crashsender.*|updater?)\.exe$"#,
                   options: .regularExpression) != nil
    }
}

/// A program that was launched and hasn't shown a window yet.
public struct StartingProgram: Equatable, Sendable {
    /// With a process but no window it has either a hidden window or none at all.
    static let longestWithoutWindow: TimeInterval = 60
    /// Nothing started: the user may have been asked something (Steam's sign-in, an update)
    /// or closed it. If it does start later, it shows as running all the same.
    static let longestWithoutProcess: TimeInterval = 180
    /// For programs whose processes Schnitzel can't recognize (Windows Installer's shortcuts).
    static let longestUnrecognized: TimeInterval = 20
    /// It exited. Launchers restart themselves after an update, so not at once.
    static let longestAfterExit: TimeInterval = 10

    public private(set) var since: Date
    private let isRecognizable: Bool
    private var firstSeen: Date?
    private var lastSeen: Date?

    public init(_ program: InstalledProgram, since: Date = .now) {
        self.since = since
        self.isRecognizable = program.executable != nil || program.folder != nil
    }

    /// Counts from now, because it only really starts now.
    public mutating func restart(now: Date = .now) { since = now }

    /// Takes in what the process list shows now. Returns whether the program is done starting.
    public mutating func update(hasProcess: Bool, hasWindow: Bool, now: Date = .now) -> Bool {
        if hasWindow { return true }
        if hasProcess {
            firstSeen = firstSeen ?? now
            lastSeen = now
            return now.timeIntervalSince(firstSeen!) >= Self.longestWithoutWindow
        }
        if let lastSeen { return now.timeIntervalSince(lastSeen) >= Self.longestAfterExit }
        return now.timeIntervalSince(since) >= (isRecognizable ? Self.longestWithoutProcess : Self.longestUnrecognized)
    }
}
