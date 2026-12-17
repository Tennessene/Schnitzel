//
//  ProgramControl.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import AppKit
import Foundation

/// Stops running Windows programs: politely, so they can save, or at once.
///
/// What to stop is read from the process list right before, never from an older list: macOS
/// gives the number of a process that exited to a new one sooner or later.
public enum ProgramControl {
    // MARK: One program

    /// Asks a program to quit, like its own Quit command in the Dock. It may ask back, for
    /// example whether to save. Returns whether there was something to ask.
    @discardableResult
    public static func quit(_ program: InstalledProgram, among programs: [InstalledProgram], in pfanne: Pfanne,
                            store: ComponentStore) async throws -> Bool {
        let running = WineProcess.all().filter { $0.runs(in: pfanne) }
        let pids = PfanneActivity(processes: running, programs: programs, in: pfanne).programs[program.id] ?? []
        guard !pids.isEmpty else { return false }
        if let executable = program.executable, executable.lastPathComponent.lowercased() == "steam.exe" {
            // Steam consists of several programs and restarts the ones that quit by themselves.
            // This is its own way to quit completely.
            try await join(running, [executable.path(percentEncoded: false), "-shutdown"], logName: "Steam shutdown", in: pfanne, store: store)
        } else {
            quit(pids)
        }
        return true
    }

    /// Ends a program at once. What it hasn't saved is lost.
    public static func forceQuit(_ program: InstalledProgram, among programs: [InstalledProgram], in pfanne: Pfanne) {
        let activity = PfanneActivity(processes: WineProcess.all(), programs: programs, in: pfanne)
        for pid in activity.programs[program.id] ?? [] { kill(pid, SIGKILL) }
    }

    /// The same two for a running program that isn't in the list, by its file name.
    public static func quit(other name: String, among programs: [InstalledProgram], in pfanne: Pfanne) {
        quit(pids(other: name, among: programs, processes: WineProcess.all(), in: pfanne))
    }

    public static func forceQuit(other name: String, among programs: [InstalledProgram], in pfanne: Pfanne) {
        for pid in pids(other: name, among: programs, processes: WineProcess.all(), in: pfanne) { kill(pid, SIGKILL) }
    }

    /// Windows' own tools run `.msi` and batch files, so those processes have other names.
    static func pids(other name: String, among programs: [InstalledProgram], processes: [WineProcess], in pfanne: Pfanne) -> Set<Int32> {
        if let pids = PfanneActivity(processes: processes, programs: programs, in: pfanne).otherPrograms[name] { return pids }
        let tool: String
        switch name.split(separator: ".").last?.lowercased() {
        case "msi": tool = "msiexec.exe"
        case "bat", "cmd": tool = "cmd.exe"
        default: return []
        }
        return Set(processes.filter { process in
            process.runs(in: pfanne) && process.program.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last?.lowercased() == tool
        }.map(\.pid))
    }

    private static func quit(_ pids: Set<Int32>) {
        // Wine passes this on as Windows' "the session ends", which programs may refuse.
        let apps = pids.compactMap(NSRunningApplication.init(processIdentifier:)).filter { $0.activationPolicy != .prohibited }
        for app in apps { app.terminate() }
        // Without any window there is nobody to ask.
        if apps.isEmpty { for pid in pids { kill(pid, SIGTERM) } }
    }

    // MARK: Everything in a Pfanne

    /// Shuts the Pfanne's Windows down: asks every program to quit, then ends what's left.
    /// Returns false if a program refused, for example because the user chose Cancel when it
    /// asked whether to save; then the others that hadn't quit yet keep running too.
    @discardableResult
    public static func quitAll(in pfanne: Pfanne, store: ComponentStore) async throws -> Bool {
        let running = WineProcess.all().filter { $0.runs(in: pfanne) }
        guard !running.isEmpty else { return true }
        let run = try await join(running, ["wineboot", "--end-session", "--kill", "--shutdown"], logName: "shutdown", in: pfanne, store: store)
        // Not by the exit status alone: Steam refuses, then quits all the same.
        if run.status != 0 {
            var left = true
            for _ in 0..<10 where left {
                try await Task.sleep(for: .seconds(1))
                left = PfanneActivity(processes: WineProcess.all(), programs: [], in: pfanne).hasPrograms
            }
            guard !left else { return false }
            try? FileManager.default.removeItem(at: run.log)
        }
        return true
    }

    /// Ends everything in the Pfanne at once, also if Wine itself hangs.
    public static func forceQuitAll(in pfanne: Pfanne, store: ComponentStore) async {
        // Normally enough, and it saves the registry.
        if let runtime = try? WineRuntime.prepare(for: pfanne, store: store) {
            try? await Wine.runWineserver(["-k"], runtime: runtime, timeout: .seconds(15))
        }
        for process in WineProcess.all() where process.runs(in: pfanne) { kill(process.pid, SIGKILL) }
    }

    /// Runs a Wine command next to the programs that already run, with the engine and sync
    /// method they were started with; the Pfanne's settings may have changed since.
    @discardableResult
    private static func join(_ running: [WineProcess], _ arguments: [String], logName: String,
                             in pfanne: Pfanne, store: ComponentStore) async throws -> (status: Int32, log: URL) {
        var runtime = try WineRuntime.prepare(for: pfanne, store: store)
        var environment: [String: String] = [:]
        if let started = running.first(where: { $0.environment["WINEDLLPATH"] != nil }), let path = started.environment["WINEDLLPATH"] {
            runtime = runtime.running(from: URL(filePath: path).deletingLastPathComponent().deletingLastPathComponent())
            for name in ["WINEMSYNC", "WINEESYNC"] { environment[name] = started.environment[name] ?? "0" }
            environment["WINEDLLPATH"] = path
        }
        let run = try Wine.runWineProcess(arguments, runtime: runtime, logName: logName, environment: environment)
        var status: Int32 = -1
        for await event in run.events {
            if case .terminated(let code) = event { status = code }
        }
        // Show Log shows the newest log, which should stay the last program's.
        if status == 0 { try? FileManager.default.removeItem(at: run.log) }
        return (status, run.log)
    }
}
