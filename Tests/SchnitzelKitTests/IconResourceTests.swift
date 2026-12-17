//
//  IconResourceTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import AppKit
import Testing
@testable import SchnitzelKit

@Suite struct IconResourceTests {
    /// An 8-bit 16x16 icon in solid red, stored as most old programs do: "0 colors used" means all 256.
    static func bitmap(width: Int32 = 16, height: Int32 = 32, colorsUsed: UInt32 = 0) -> Data {
        var builder = PEBuilder()
        builder.u32(40); builder.u32(UInt32(bitPattern: width)); builder.u32(UInt32(bitPattern: height))
        builder.u16(1); builder.u16(8); builder.u32(0); builder.u32(0); builder.u32(0); builder.u32(0)
        builder.u32(colorsUsed); builder.u32(0)
        for _ in 0..<256 { builder.bytes.append(contentsOf: [0, 0, 255, 0]) }
        builder.bytes.append(Data(count: 16 * 16)) // pixels: all color 0
        builder.bytes.append(Data(count: 4 * 16))  // mask: nothing transparent
        return builder.bytes
    }

    /// A program with one icon. Offsets within the resource section are fixed, so tests can damage them.
    static func program(icon: Data) -> Data {
        let address: UInt32 = 0x1000
        var section = PEBuilder()
        func directory(_ entries: [(UInt32, UInt32)]) {
            section.u32(0); section.u32(0); section.u32(0); section.u16(0); section.u16(UInt16(entries.count))
            for (id, offset) in entries { section.u32(id); section.u32(offset) }
        }
        let sub: UInt32 = 0x8000_0000
        directory([(3, sub | 32), (14, sub | 56)]) // 0: types
        directory([(1, sub | 80)])                 // 32: icons
        directory([(1, sub | 104)])                // 56: groups
        directory([(1033, 128)])                   // 80: languages of icon 1
        directory([(1033, 144)])                   // 104: languages of group 1
        section.u32(address + 180); section.u32(UInt32(icon.count)); section.u32(0); section.u32(0) // 128
        section.u32(address + 160); section.u32(20); section.u32(0); section.u32(0)                 // 144
        section.u16(0); section.u16(1); section.u16(1)                                              // 160: group
        section.u8(16); section.u8(16); section.u8(0); section.u8(0); section.u16(1); section.u16(8)
        section.u32(UInt32(icon.count)); section.u16(1)
        section.bytes.append(icon)                                                                  // 180

        var file = PEBuilder()
        file.bytes = PEBuilder.make(pe32Plus: true, importTable: (0, 0))
        file.bytes[0x40 + 6] = 1 // one section
        file.bytes.append(Data(".rsrc\0\0\0".utf8))
        file.u32(UInt32(section.bytes.count)); file.u32(address)
        file.u32(UInt32(section.bytes.count)); file.u32(0x400)
        file.bytes.append(Data(count: 0x400 - file.bytes.count))
        file.bytes.append(section.bytes)
        return file.bytes
    }

    func image(_ data: Data) throws -> NSImage? {
        let url = FileManager.default.temporaryDirectory.appending(path: "schnitzel-test-\(UUID().uuidString).exe")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return IconResource.image(of: url)
    }

    @Test func readsAnOldIconWith256Colors() throws {
        let image = try #require(try image(Self.program(icon: Self.bitmap())))
        #expect(image.size == NSSize(width: 16, height: 16))
        let picture = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try #require(context.data)
        let pixel = (0..<4).map { data.load(fromByteOffset: $0, as: UInt8.self) }
        #expect(pixel[0] > 200 && pixel[1] < 60 && pixel[2] < 60 && pixel[3] > 200, "\(pixel)")
    }

    @Test func survivesDamagedPrograms() throws {
        let good = Self.program(icon: Self.bitmap())
        // Every value of the headers and resource directories, set to the extremes.
        for offset in stride(from: 0x40, to: 0x400 + 180 + 40, by: 2) {
            for bytes: [UInt8] in [[0xFF, 0xFF, 0xFF, 0xFF], [0xFF, 0xFF, 0xFF, 0x7F], [0, 0, 0, 0x80], [0, 0, 0, 0]] {
                var damaged = good
                damaged.replaceSubrange(offset..<(offset + 4), with: bytes)
                _ = try image(damaged)
            }
        }
        for length in stride(from: 0, to: good.count, by: 37) { _ = try image(good.prefix(length)) }
        for (width, height) in [(-16, 32), (16, -32), (2_000_000_000, 32), (0, 0)] as [(Int32, Int32)] {
            _ = try image(Self.program(icon: Self.bitmap(width: width, height: height, colorsUsed: .max)))
        }
    }
}
