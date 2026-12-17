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
            return NSImage(contentsOf: file).flatMap(usable)
        }
        return (try? PEFile(url: file))?.bestIcon().flatMap(usable)
    }

    /// The image at its full pixel size, or nil if it has no pixels.
    private static func usable(_ image: NSImage) -> NSImage? {
        guard let largest = image.representations.max(by: { $0.pixelsWide < $1.pixelsWide }),
              largest.pixelsWide > 0, largest.pixelsHigh > 0 else { return nil }
        let result = NSImage(size: NSSize(width: largest.pixelsWide, height: largest.pixelsHigh))
        result.addRepresentation(largest)
        return result
    }
}
