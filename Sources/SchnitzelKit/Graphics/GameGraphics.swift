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
        case d3d12, d3d11, d3d10, d3d9, d3d8, directDraw, glide, openGL, vulkan

        /// The DLL names that stand for it.
        var libraries: [String] {
            switch self {
            case .d3d12: return ["d3d12.dll"]
            case .d3d11: return ["d3d11.dll"]
            case .d3d10: return ["d3d10.dll", "d3d10_1.dll", "d3d10core.dll"]
            case .d3d9: return ["d3d9.dll"]
            case .d3d8: return ["d3d8.dll"]
            // Direct3D 1 to 7 come through it as well.
            case .directDraw: return ["ddraw.dll"]
            // 3dfx's own interface, in its three versions. Only LegacyMetal has it.
            case .glide: return ["glide.dll", "glide2x.dll", "glide3x.dll"]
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

    /// The game itself is a 32-bit program.
    public var is32Bit = false

    public init(imported: Set<API> = [], mentioned: Set<API> = [], is32Bit: Bool = false) {
        self.imported = imported
        self.mentioned = mentioned
        self.is32Bit = is32Bit
    }

    /// What the game draws with where `provider` fills the builtin slot and it doesn't get DXVK.
    /// D3DMetal and DXMT have no DirectX 9 or DirectDraw, and D3DMetal nothing for 32-bit programs;
    /// Wine's own WineD3D does those.
    public func builtin(for provider: BuiltinProvider) -> BuiltinProvider {
        let directX = imported.union(mentioned).intersection([.directDraw, .d3d8, .d3d9, .d3d10, .d3d11, .d3d12])
        if !directX.isEmpty, directX.isSubset(of: [.directDraw, .d3d8, .d3d9]) { return .wineD3D }
        return provider == .d3dMetal && is32Bit ? .wineD3D : provider
    }

    /// Whether DXVK suits the game better than the Pfanne's own graphics: only for games that show
    /// DirectX 10, which D3DMetal mostly lacks, and no sign of 11 or 12. The import table alone
    /// isn't enough: GTA V draws with DirectX 11, but imports only `d3d9.dll` and names `d3d11.dll`
    /// as text. When in doubt, false: the game then runs as it does without detection.
    ///
    /// Games for DirectX 9 alone don't get it: with DXVK, TrackMania Nations Forever froze and
    /// hung the graphics chip (December 21, 2026). DXVK can still be chosen for them by hand.
    public var prefersDXVK: Bool {
        let found = imported.union(mentioned)
        return found.contains(.d3d10) && found.isDisjoint(with: [.d3d11, .d3d12])
    }

    /// Whether LegacyMetal draws the game by itself: everything for DirectX 1 to 9, DirectDraw or
    /// Glide, without a sign of anything newer (Anston, December 24, 2026).
    public var prefersLegacyMetal: Bool {
        let found = imported.union(mentioned)
        guard !found.isDisjoint(with: [.directDraw, .d3d8, .d3d9, .glide]) else { return false }
        // An OpenGL game may name DirectDraw as well, to ask for the size of the video memory.
        let isOpenGL = imported.contains(.openGL) && imported.isDisjoint(with: [.directDraw, .d3d8, .d3d9, .glide])
        return found.isDisjoint(with: [.d3d10, .d3d11, .d3d12, .vulkan]) && !isOpenGL
    }

    /// Whether DXMT draws the game by itself: DirectX 10 or 11 and no sign of 12, which D3DMetal draws
    /// (Anston, December 24, 2026). GTA V names 12 as well and stays with D3DMetal.
    public var prefersDXMT: Bool {
        let found = imported.union(mentioned)
        return !found.isDisjoint(with: [.d3d10, .d3d11]) && !found.contains(.d3d12)
    }

    /// Whether one of `dlls` (base names, such as LegacyMetal's "ddraw") is for a game like this.
    /// Yes if the files show nothing at all: old games often hide what they use.
    public func couldUse(_ dlls: [String]) -> Bool {
        let found = imported.union(mentioned)
        return found.isEmpty || found.contains { $0.libraries.contains { dlls.contains(String($0.dropLast(4))) } }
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
        var result = GameGraphics(is32Bit: (try? PEFile(url: executable))?.architecture == .x32)
        // Valve's Source engine (Half-Life 2, Portal, Left 4 Dead 2) picks its renderer from a
        // folder of its own while it runs, so nothing in the program itself points to it.
        let renderers = ["bin/shaderapidx9.dll", "bin/x64/shaderapidx9.dll"].map { folder.appending(path: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        var waiting = [executable] + renderers, seen = Set(waiting)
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
        // Nothing at all: some old games (Unreal Tournament) load renderers from their folder that
        // nothing points to. Then every DLL there counts, except graphics DLLs themselves.
        if result.imported.isEmpty, result.mentioned.isEmpty {
            for (name, library) in siblings where !API.allCases.contains(where: { $0.libraries.contains(name) }) {
                guard let libraries = (try? PEFile(url: library))?.importedLibraries() else { continue }
                for api in API.allCases where !libraries.isDisjoint(with: api.libraries) { result.imported.insert(api) }
                result.mentioned.formUnion(apisNamed(in: library))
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
