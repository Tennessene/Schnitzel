//
//  ImportedLibraries.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation

extension PEFile {
    /// The DLLs this program or DLL asks Windows for, in lowercase: its import table and its
    /// delay-load table. Every offset comes from the file, so all are checked; a damaged table
    /// gives what could be read before the damage.
    public func importedLibraries() -> Set<String> {
        guard let directories = optionalHeader?.dataDirectories, let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        var names = Set<String>()
        // Entry sizes and where the name's address is in an entry (PE format, .idata and delay-load).
        for (index, entrySize, nameOffset) in [(1, 20, 12), (13, 32, 4)] where index < directories.count {
            guard directories[index].virtualAddress != 0,
                  let table = fileOffset(of: directories[index].virtualAddress) else { continue }
            for entry in 0..<1024 {
                let position = table + UInt64(entry * entrySize)
                guard let address = handle.extract(UInt32.self, offset: position + UInt64(nameOffset)), address != 0,
                      let offset = fileOffset(of: address), let name = Self.string(at: offset, in: handle) else { break }
                names.insert(name.lowercased())
            }
        }
        return names
    }

    /// Where an address in memory is in the file.
    private func fileOffset(of address: UInt32) -> UInt64? {
        for section in sections {
            let start = UInt64(section.virtualAddress), address = UInt64(address)
            guard address >= start, address - start < UInt64(section.sizeOfRawData) else { continue }
            return UInt64(section.pointerToRawData) + address - start
        }
        return nil
    }

    /// A file name of plain ASCII characters that ends with a zero byte.
    private static func string(at offset: UInt64, in handle: FileHandle) -> String? {
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.read(upToCount: 260),
              let end = data.firstIndex(of: 0), end > data.startIndex else { return nil }
        let bytes = data[data.startIndex..<end]
        guard bytes.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }
}
