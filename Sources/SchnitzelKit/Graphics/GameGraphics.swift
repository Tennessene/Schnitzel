//
//  GameGraphics.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation

/// Which graphics interfaces a game uses, found by reading its files (Phase 6). Nothing is run.
public struct GameGraphics: Equatable, Sendable {
    public enum API: String, CaseIterable, Sendable {
        case d3d12, d3d11, d3d10, d3d9, openGL, vulkan

        /// The DLL names that stand for it.
        var libraries: [String] {
            switch self {
            case .d3d12: return ["d3d12.dll"]
            case .d3d11: return ["d3d11.dll"]
            case .d3d10: return ["d3d10.dll", "d3d10_1.dll", "d3d10core.dll"]
            case .d3d9: return ["d3d9.dll"]
            case .openGL: return ["opengl32.dll"]
            case .vulkan: return ["vulkan-1.dll"]
            }
        }
    }

    /// In the import tables of the game or of its own DLLs: Windows loads these.
    public var imported: Set<API> = []
    /// Only named somewhere in those files: the game may load them itself, as engines that offer
    /// several versions do. Weaker than `imported`.
    public var mentioned: Set<API> = []

    public init(imported: Set<API> = [], mentioned: Set<API> = []) {
        self.imported = imported
        self.mentioned = mentioned
    }

    /// Whether DXVK suits the game better than the Pfanne's own graphics: only for games that show
    /// DirectX 9 or 10 and no sign of 11 or 12. The import table alone isn't enough: GTA V draws
    /// with DirectX 11, but imports only `d3d9.dll` and names `d3d11.dll` as text. When in doubt,
    /// false: the game then runs as it does without detection.
    public var prefersDXVK: Bool {
        let found = imported.union(mentioned)
        return !found.isDisjoint(with: [.d3d9, .d3d10]) && found.isDisjoint(with: [.d3d11, .d3d12])
    }

    /// Reads `executable` and the DLLs next to it that it needs, directly or through each other.
    /// Reads whole files, so it belongs off the main thread.
    public static func detect(executable: URL) -> GameGraphics {
        let folder = executable.deletingLastPathComponent()
        var siblings: [String: URL] = [:]
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension.lowercased() == "dll" {
            siblings[file.lastPathComponent.lowercased()] = file
        }
        var result = GameGraphics()
        var waiting = [executable], seen: Set<URL> = [executable]
        while !waiting.isEmpty, seen.count <= 128 {
            let file = waiting.removeFirst()
            guard let program = try? PEFile(url: file) else { continue }
            let libraries = program.importedLibraries()
            for api in API.allCases where !libraries.isDisjoint(with: api.libraries) { result.imported.insert(api) }
            result.mentioned.formUnion(apisNamed(in: file))
            // A graphics DLL next to the game (DXVK, ReShade) says nothing about the game itself.
            for name in libraries.sorted() where !API.allCases.contains(where: { $0.libraries.contains(name) }) {
                if let library = siblings[name], seen.insert(library).inserted { waiting.append(library) }
            }
        }
        result.mentioned.subtract(result.imported)
        return result
    }

    /// The interfaces whose DLL names appear in the file as text, in one or two bytes per letter.
    static func apisNamed(in file: URL) -> Set<API> {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped), !data.isEmpty else { return [] }
        return data.withUnsafeBytes { bytes in
            func contains(_ text: [UInt8]) -> Bool {
                memmem(bytes.baseAddress!, bytes.count, text, text.count) != nil
            }
            return Set(API.allCases.filter { api in
                api.libraries.contains { name in
                    // As engines write it: "d3d11.dll", "D3D11.dll" or "D3D11.DLL".
                    let upper = name.uppercased()
                    return [name, upper.dropLast(3) + "dll", upper].contains { spelling in
                        let narrow = Array(String(spelling).utf8)
                        return contains(narrow) || contains(narrow.flatMap { [$0, 0] })
                    }
                }
            })
        }
    }
}
