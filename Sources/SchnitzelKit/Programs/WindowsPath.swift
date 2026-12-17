//
//  WindowsPath.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import Foundation

/// Windows paths as they appear in shortcuts, Steam's files and process lists, and where
/// they are on the Mac.
public enum WindowsPath {
    /// Cleans up a path: backslashes only, no repeated ones, no trailing one.
    /// Installers do write `C:\Games\\Game.exe` into shortcuts.
    public static func normalized(_ path: String) -> String {
        path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).joined(separator: "\\")
    }

    /// The file a Windows path names in a Pfanne, or nil if it has no drive letter or the
    /// Pfanne has no such drive. The file doesn't have to exist.
    public static func url(for path: String, in pfanne: Pfanne) -> URL? {
        var parts = normalized(path).split(separator: "\\").map(String.init)
        guard let drive = parts.first?.lowercased(), drive.count == 2, drive.hasSuffix(":"),
              let letter = drive.unicodeScalars.first, ("a"..."z").contains(letter),
              !parts.contains("..") else { return nil }
        parts.removeFirst()
        let root: URL
        if drive == "c:" {
            root = pfanne.driveC
        } else {
            let device = pfanne.prefixURL.appending(path: "dosdevices/\(drive)")
            guard FileManager.default.fileExists(atPath: device.path) else { return nil }
            root = device.resolvingSymlinksInPath()
        }
        return parts.reduce(root) { $0.appending(path: $1) }
    }

    /// The path by which programs are compared: `c:\…` in lowercase for files on the
    /// Pfanne's C: drive, whichever way the path was written; otherwise the Mac path in lowercase.
    static func key(for path: String, in pfanne: Pfanne) -> String {
        if path.hasPrefix("/") { return key(for: URL(filePath: path), in: pfanne) }
        let clean = normalized(path)
        if clean.lowercased().hasPrefix("c:\\") { return clean.lowercased() }
        guard let url = url(for: clean, in: pfanne) else { return clean.lowercased() }
        return key(for: url, in: pfanne)
    }

    static func key(for url: URL, in pfanne: Pfanne) -> String {
        windowsPath(for: url, in: pfanne)?.lowercased() ?? url.standardizedFileURL.path.lowercased()
    }

    /// `C:\…` for a file on the Pfanne's C: drive, nil for any other file.
    public static func windowsPath(for url: URL, in pfanne: Pfanne) -> String? {
        for (file, drive) in [(url.standardizedFileURL, pfanne.driveC.standardizedFileURL),
                              (url.resolvingSymlinksInPath(), pfanne.driveC.resolvingSymlinksInPath())] {
            let root = drive.path.hasSuffix("/") ? drive.path : drive.path + "/"
            if file.path.lowercased().hasPrefix(root.lowercased()) {
                return "C:\\" + normalized(String(file.path.dropFirst(root.count)))
            }
        }
        return nil
    }
}
