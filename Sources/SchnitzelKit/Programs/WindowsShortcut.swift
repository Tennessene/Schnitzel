//
//  WindowsShortcut.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import Foundation

/// The parts of a Windows shortcut (`.lnk`) Schnitzel needs: what it opens and its icon.
/// Written from Microsoft's published format description ([MS-SHLLINK]).
public struct WindowsShortcut: Equatable, Sendable {
    /// The Windows path it opens. Nil for shortcuts made by Windows Installer, which look
    /// their program up when they are opened.
    public var target: String?
    public var arguments: String?
    public var iconLocation: String?
    /// Made by Windows Installer, so `target` may be missing.
    public var isAdvertised = false

    /// Shortcuts are a few hundred bytes to a few kilobytes; anything far larger isn't one.
    static let maximumSize = 1 << 20

    public init(target: String? = nil, arguments: String? = nil, iconLocation: String? = nil) {
        self.target = target
        self.arguments = arguments
        self.iconLocation = iconLocation
    }

    public init?(contentsOf url: URL) {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maximumSize,
              let data = try? Data(contentsOf: url) else { return nil }
        self.init(data: data)
    }

    public init?(data: Data) {
        let reader = Reader(bytes: [UInt8](data))
        let classID: [UInt8] = [0x01, 0x14, 0x02, 0, 0, 0, 0, 0, 0xC0, 0, 0, 0, 0, 0, 0, 0x46]
        guard reader.u32(0) == 0x4C, reader.bytes.count >= 0x4C, Array(reader.bytes[4..<20]) == classID,
              let flags = reader.u32(20) else { return nil }
        func has(_ bit: UInt32) -> Bool { flags & bit != 0 }
        let unicode = has(0x80)
        isAdvertised = has(0x1000)
        var offset = 0x4C

        if has(0x1) { // the target as a list of shell items
            guard let size = reader.u16(offset) else { return nil }
            offset += 2 + Int(size)
        }
        if has(0x2) { // LinkInfo
            guard let size = reader.u32(offset), size >= 4 else { return nil }
            if !has(0x100) { target = Self.linkInfoTarget(reader, at: offset, size: Int(size)) }
            offset += Int(size)
        }
        // Name, relative path, working folder, arguments, icon: each only if its flag is set.
        var strings: [UInt32: String] = [:]
        for bit: UInt32 in [0x4, 0x8, 0x10, 0x20, 0x40] where has(bit) {
            guard let count = reader.u16(offset) else { return nil }
            offset += 2
            let length = Int(count) * (unicode ? 2 : 1)
            guard let text = reader.text(offset, length: length, unicode: unicode) else { return nil }
            strings[bit] = text
            offset += length
        }
        arguments = strings[0x20].flatMap { $0.isEmpty ? nil : $0 }
        iconLocation = strings[0x40].flatMap { $0.isEmpty ? nil : $0 }

        // Extra blocks. One of them repeats the target, with variables such as %ProgramFiles%.
        // Also used for targets with letters such as ü or я, which were stored in the code page
        // of the installer's Windows and can't be read reliably.
        while target?.allSatisfy(\.isASCII) != true, let size = reader.u32(offset), size >= 8 {
            if reader.u32(offset + 4) == 0xA000_0001, size >= 0x314,
               let path = reader.text(offset + 8 + 260, length: 520, unicode: true).flatMap(Self.expanded) {
                target = path
                break
            }
            offset += Int(size)
        }
    }

    private static func linkInfoTarget(_ reader: Reader, at start: Int, size: Int) -> String? {
        guard let headerSize = reader.u32(start + 4), let flags = reader.u32(start + 8), flags & 1 != 0,
              let base = reader.u32(start + 16), let suffix = reader.u32(start + 24),
              start + size <= reader.bytes.count else { return nil }
        let end = start + size
        func string(_ offset: UInt32, unicode: Bool) -> String? {
            offset == 0 ? nil : reader.text(start + Int(offset), length: end - start - Int(offset), unicode: unicode)
        }
        if headerSize >= 0x24, let wideBase = reader.u32(start + 28), let wideSuffix = reader.u32(start + 32),
           let path = string(wideBase, unicode: true), !path.isEmpty {
            return path + (string(wideSuffix, unicode: true) ?? "")
        }
        guard let path = string(base, unicode: false), !path.isEmpty else { return nil }
        return path + (string(suffix, unicode: false) ?? "")
    }

    /// Replaces the variables installers use in targets. Nil if an unknown one is left.
    static func expanded(_ path: String) -> String? {
        var result = path
        for (name, value) in [("%ProgramFiles(x86)%", #"C:\Program Files (x86)"#), ("%ProgramFiles%", #"C:\Program Files"#),
                              ("%ProgramW6432%", #"C:\Program Files"#), ("%SystemDrive%", "C:"),
                              ("%ProgramData%", #"C:\ProgramData"#), ("%SystemRoot%", #"C:\windows"#),
                              ("%windir%", #"C:\windows"#)] {
            result = result.replacingOccurrences(of: name, with: value, options: .caseInsensitive)
        }
        return result.isEmpty || result.contains("%") ? nil : result
    }

    /// Reads little-endian values, checking every offset.
    private struct Reader {
        let bytes: [UInt8]

        func u16(_ offset: Int) -> UInt16? {
            guard offset >= 0, offset + 2 <= bytes.count else { return nil }
            return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
        }

        func u32(_ offset: Int) -> UInt32? {
            guard let low = u16(offset), let high = u16(offset + 2) else { return nil }
            return UInt32(low) | UInt32(high) << 16
        }

        /// The text at `offset`, up to `length` bytes or the first zero character.
        func text(_ offset: Int, length: Int, unicode: Bool) -> String? {
            guard offset >= 0, length >= 0, offset + length <= bytes.count else { return nil }
            if unicode {
                var units: [UInt16] = []
                for index in stride(from: offset, to: offset + length - 1, by: 2) {
                    guard let unit = u16(index), unit != 0 else { break }
                    units.append(unit)
                }
                return String(decoding: units, as: UTF16.self)
            }
            let part = Data(bytes[offset..<(offset + length)].prefix { $0 != 0 })
            return String(data: part, encoding: .windowsCP1252) ?? String(decoding: part, as: UTF8.self)
        }
    }
}
