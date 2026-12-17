//
//  IconResource.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import AppKit
import ImageIO

/// Reads a program's main icon from the resources of its `.exe`.
///
/// It looks up the first icon group, as Windows does, and puts its images into an `.ico`
/// file in memory, which macOS decodes. Replaces Whisky's reader, which crashed on damaged
/// files and couldn't show icons with fewer colors. Every offset and size comes from the
/// file, so each is checked before it is used.
///
/// https://learn.microsoft.com/en-us/windows/win32/debug/pe-format#the-rsrc-section
enum IconResource {
    private static let iconType: UInt32 = 3
    private static let groupType: UInt32 = 14
    private static let largestImage = 8 << 20
    private static let largestSide = 1024

    static func image(of file: URL) -> NSImage? {
        ico(from: file).flatMap(image(ico:))
    }

    /// The largest image in an `.ico` file, with the most colors.
    static func image(ico: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(ico as CFData, nil) else { return nil }
        var best: (index: Int, width: Int, depth: Int)?
        for index in 0..<min(CGImageSourceGetCount(source), 64) {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...largestSide).contains(width),
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...largestSide).contains(height) else { continue }
            let depth = properties[kCGImagePropertyDepth] as? Int ?? 0
            if best == nil || (width, depth) > (best!.width, best!.depth) { best = (index, width, depth) }
        }
        guard let best, let image = CGImageSourceCreateImageAtIndex(source, best.index, nil) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// The main icon group of a program as the contents of an `.ico` file.
    static func ico(from file: URL) -> Data? {
        guard let program = try? PEFile(url: file), let section = program.sections.first(where: { $0.name == ".rsrc" }),
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let reader = Reader(handle: handle, start: UInt64(section.pointerToRawData), size: UInt64(section.sizeOfRawData),
                            address: UInt64(section.virtualAddress))

        let types = reader.entries(at: 0)
        guard let groups = types.first(where: { $0.id == groupType && $0.isDirectory }),
              let icons = types.first(where: { $0.id == iconType && $0.isDirectory }),
              let first = reader.entries(at: groups.offset).first, let group = reader.data(of: first) else { return nil }
        var images: [UInt32: Reader.Entry] = [:]
        for entry in reader.entries(at: icons.offset) where images[entry.id] == nil { images[entry.id] = entry }

        // A group has a 6-byte header and 14 bytes per image, ending in the image's number;
        // an .ico file has the image's position there instead.
        guard group.count >= 6 else { return nil }
        let bytes = [UInt8](group)
        var found: [(description: ArraySlice<UInt8>, image: Data)] = []
        for start in stride(from: 6, to: bytes.count - 13, by: 14).prefix(64) {
            let number = UInt32(bytes[start + 12]) | UInt32(bytes[start + 13]) << 8
            guard let image = images[number].flatMap(reader.data(of:)) else { continue }
            found.append((bytes[start..<(start + 8)], image))
        }
        guard !found.isEmpty else { return nil }

        var ico = Data([0, 0, 1, 0, UInt8(found.count), 0])
        var position = UInt32(6 + 16 * found.count)
        for (description, image) in found {
            ico.append(contentsOf: description)
            for value in [UInt32(image.count), position] { withUnsafeBytes(of: value.littleEndian) { ico.append(contentsOf: $0) } }
            position += UInt32(image.count)
        }
        for (_, image) in found { ico.append(image) }
        return ico
    }

    /// Reads inside the resource section only.
    private struct Reader {
        struct Entry {
            let id: UInt32
            let offset: UInt64
            let isDirectory: Bool
        }

        let handle: FileHandle
        let start: UInt64
        let size: UInt64
        /// Where the section is in memory; resource data is given by that address.
        let address: UInt64

        func bytes(_ offset: UInt64, _ count: Int) -> Data? {
            guard count > 0, offset < size, UInt64(count) <= size - offset,
                  (try? handle.seek(toOffset: start + offset)) != nil,
                  let data = try? handle.read(upToCount: count), data.count == count else { return nil }
            return data
        }

        private func values(_ data: Data) -> [UInt32] {
            let bytes = [UInt8](data)
            // In steps: some compiler versions give up on it as one expression.
            return stride(from: 0, to: bytes.count - 3, by: 4).map { (start: Int) -> UInt32 in
                let low = UInt32(bytes[start]) | UInt32(bytes[start + 1]) << 8
                let high = UInt32(bytes[start + 2]) | UInt32(bytes[start + 3]) << 8
                return low | high << 16
            }
        }

        /// The rows of one directory; at most 4096.
        func entries(at offset: UInt64) -> [Entry] {
            guard let header = bytes(offset, 16).map(values) else { return [] }
            let count = min(Int(header[3] & 0xFFFF) + Int(header[3] >> 16), 4096)
            guard let rows = bytes(offset + 16, count * 8).map(values) else { return [] }
            return (0..<count).map { row in
                let target = rows[row * 2 + 1]
                return Entry(id: rows[row * 2], offset: UInt64(target & 0x7FFF_FFFF), isDirectory: target & 0x8000_0000 != 0)
            }
        }

        /// The contents of a resource: its first language if there are several.
        func data(of entry: Entry) -> Data? {
            var entry = entry
            if entry.isDirectory {
                guard let language = entries(at: entry.offset).first, !language.isDirectory else { return nil }
                entry = language
            }
            guard let description = bytes(entry.offset, 16).map(values) else { return nil }
            let position = UInt64(description[0]), count = Int(description[1])
            guard position >= address, count <= largestImage else { return nil }
            return bytes(position - address, count)
        }
    }
}
