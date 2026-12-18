//
//  PresetInstall.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation

/// The parts of installing a preset that don't need the app: downloading a launcher's
/// installer and telling when its install is done. The app runs the installers itself, so
/// they go through the same settings and logs as any other program.
public enum PresetInstall {
    /// `~/Library/Caches/Schnitzel/Installers`.
    public static func installersFolder() -> URL {
        SchnitzelInfo.cachesFolder().appending(path: "Installers", directoryHint: .isDirectory)
    }

    /// Downloads `installer` fresh (makers replace the file under the same name) into
    /// `folder`, replacing an older copy. `progress` gets 0…1 when the size is known.
    public static func download(_ installer: Recipe.Installer, to folder: URL = installersFolder(),
                                session: URLSession = .shared,
                                progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appending(path: fileName(of: installer))
        var request = URLRequest(url: installer.url)
        request.setValue("Schnitzel", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 60
        let (bytes, response) = try await session.bytes(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw PresetInstallError.download(installer.url, http.statusCode)
        }
        let partial = destination.appendingPathExtension("part")
        FileManager.default.createFile(atPath: partial.path, contents: nil)
        let handle = try FileHandle(forWritingTo: partial)
        let expected = response.expectedContentLength
        var buffer = Data(), written: Int64 = 0
        buffer.reserveCapacity(1 << 20)
        do {
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count >= 1 << 20 {
                    try handle.write(contentsOf: buffer)
                    written += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    if expected > 0 { progress(Double(written) / Double(expected)) }
                }
            }
            try handle.write(contentsOf: buffer)
            try handle.close()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: partial, to: destination)
        progress(1)
        return destination
    }

    /// The installer's file name, from its URL (`SteamSetup.exe`).
    public static func fileName(of installer: Recipe.Installer) -> String {
        let name = installer.url.lastPathComponent
        return name.isEmpty || name == "/" ? "setup.exe" : name
    }

    /// Whether an install is done: the program it installs exists and none of its processes
    /// still runs. `processes` are the Windows paths of the Pfanne's running processes.
    public static func isDone(_ installer: Recipe.Installer, in pfanne: Pfanne, processes: [String]) -> Bool {
        guard let installed = WindowsPath.url(for: installer.installs, in: pfanne),
              FileManager.default.fileExists(atPath: installed.path) else { return false }
        let parts = ([fileName(of: installer)] + installer.waitWhileRunning).map { $0.lowercased() }
        return !processes.contains { process in
            let name = process.lowercased()
            return parts.contains { name.contains($0) }
        }
    }

    /// Waits until `isDone`, checking every second, for at most `limit` seconds.
    public static func waitUntilDone(_ installer: Recipe.Installer, in pfanne: Pfanne,
                                     limit: TimeInterval = 900) async throws {
        let start = Date()
        while Date().timeIntervalSince(start) < limit {
            let processes = WineProcess.all().filter { $0.runs(in: pfanne) }.map(\.program)
            if isDone(installer, in: pfanne, processes: processes) { return }
            try await Task.sleep(for: .seconds(1))
        }
        throw PresetInstallError.notInstalled(installer.installs)
    }
}

public enum PresetInstallError: Error, LocalizedError, Equatable {
    case download(URL, Int)
    case notInstalled(String)
    case needsD3DMetal

    public var errorDescription: String? {
        switch self {
        case .download(let url, let status):
            return "Couldn't download \(url.lastPathComponent) (\(url.host() ?? "the server") answered with status \(status)). Try again later."
        case .notInstalled(let path):
            return "The installer finished, but \(path) isn't there. Show the log for details, or try again."
        case .needsD3DMetal:
            return "This preset uses D3DMetal. Install it in Components first."
        }
    }
}
