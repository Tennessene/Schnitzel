//
//  ProgramIcon.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import AppKit

/// Reads a program's own Windows icon.
public enum ProgramIcon {
    /// The icon its shortcut names, or else the one in its `.exe`. Nil if there is none.
    /// Reads files, so call it off the main thread.
    public static func load(for program: InstalledProgram) -> NSImage? {
        [program.icon, program.executable].compactMap { $0 }.lazy.compactMap(load(from:)).first
    }

    static func load(from file: URL) -> NSImage? {
        if file.pathExtension.lowercased() == "ico" {
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 32 << 20 else { return nil }
            return (try? Data(contentsOf: file)).flatMap(IconResource.image(ico:))
        }
        return IconResource.image(of: file)
    }
}
