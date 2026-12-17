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

    public init(pid: Int32, prefix: String, program: String) {
        self.pid = pid
        self.prefix = prefix
        self.program = program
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
              executable.split(separator: "/").last?.lowercased().hasPrefix("wine") == true,
              !executable.hasSuffix("/wineserver"), count > 0 else { return nil }
        // Wine shortens the list when it renames a process, so the count can be too high:
        // look for the environment among everything after the program's path.
        guard let program = fields.next()?.trimmingCharacters(in: .whitespaces), !program.isEmpty else { return nil }
        while let field = fields.next() {
            if field.hasPrefix("WINEPREFIX=") {
                return WineProcess(pid: pid, prefix: String(field.dropFirst("WINEPREFIX=".count)), program: program)
            }
        }
        return nil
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
    /// File names of running programs that aren't in the list, such as an installer.
    public var others: [String] = []
    /// Whether any Wine process is left, Windows' own background ones included.
    public var isActive = false

    public init() {}

    /// Sorts `processes` by the program they belong to: the one whose `.exe` it is, or else
    /// the one with the closest folder around it. So `GTA5.exe` counts for GTA V, not for
    /// Steam, although the game is inside Steam's folder.
    public init(processes: [WineProcess], programs: [InstalledProgram], in pfanne: Pfanne) {
        let prefixes = [pfanne.prefixURL.standardizedFileURL.path, pfanne.prefixURL.resolvingSymlinksInPath().path]
        let candidates = programs.map { program in
            (id: program.id,
             executable: program.executable.map { WindowsPath.key(for: $0, in: pfanne) },
             folder: program.folder.map { WindowsPath.key(for: $0, in: pfanne) }.flatMap { Self.isShared($0) ? nil : $0 + "\\" })
        }
        var others: Set<String> = []
        for process in processes {
            guard prefixes.contains(process.prefix)
                || prefixes.contains(URL(filePath: process.prefix).resolvingSymlinksInPath().path) else { continue }
            isActive = true
            let path = WindowsPath.key(for: process.program, in: pfanne)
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
                others.insert(process.program.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? file)
            }
        }
        self.others = others.sorted()
    }

    /// Folders many programs share, where being inside says nothing.
    private static func isShared(_ folder: String) -> Bool {
        ["c:", "c:\\program files", "c:\\program files (x86)", "c:\\windows", "c:\\windows\\system32", "/", "/applications"].contains(folder)
            || folder.range(of: #"^c:\\users\\[^\\]+(\\(desktop|downloads|documents))?$"#, options: .regularExpression) != nil
            || folder.range(of: #"^/users/[^/]+(/(desktop|downloads|documents))?$"#, options: .regularExpression) != nil
    }

    /// Helpers that keep running, or run on their own, while the program itself is closed.
    private static func isBackground(_ file: String) -> Bool {
        file.range(of: #"service|crash|errorhandler|socialclubhelper|gameoverlayui|updater?\.exe"#, options: .regularExpression) != nil
    }
}

/// When a launched program stops counting as starting.
public enum StartingRule {
    /// With a process but no window it has either a hidden window or none at all.
    public static let longestWithoutWindow: TimeInterval = 60
    /// Nothing started: the user may have been asked something (Steam's sign-in, an update)
    /// or closed it. If it does start later, it shows as running all the same.
    public static let longestWithoutProcess: TimeInterval = 180

    public static func isOver(after seconds: TimeInterval, hasProcess: Bool, hasWindow: Bool) -> Bool {
        hasWindow || seconds >= (hasProcess ? longestWithoutWindow : longestWithoutProcess)
    }
}
