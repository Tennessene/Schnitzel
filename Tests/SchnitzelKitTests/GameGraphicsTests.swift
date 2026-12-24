//
//  GameGraphicsTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct GameGraphicsTests {
    /// A 64-bit program with one section at 0x1000 that holds an import table for `imports`, a
    /// delay-load table for `delayed`, and `text`.
    func program(imports: [String] = [], delayed: [String] = [], text: Data = Data()) -> Data {
        let base: UInt32 = 0x1000
        let importSize = UInt32((imports.count + 1) * 20), delaySize = UInt32((delayed.count + 1) * 32)
        var names = Data(), addresses: [UInt32] = []
        for name in imports + delayed {
            addresses.append(base + importSize + delaySize + UInt32(names.count))
            names.append(contentsOf: Array(name.utf8) + [0])
        }
        func u32(_ values: [UInt32]) -> Data {
            values.reduce(into: Data()) { data, value in withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        }
        var body = Data()
        for index in imports.indices { body.append(u32([0, 0, 0, addresses[index], 0])) }
        body.append(Data(count: 20))
        for index in delayed.indices { body.append(u32([1, addresses[imports.count + index], 0, 0, 0, 0, 0, 0])) }
        body.append(Data(count: 32))
        body.append(names)
        body.append(text)

        var file = PEBuilder.make(pe32Plus: true, importTable: (imports.isEmpty ? 0 : base, importSize))
        let coff = 0x44, optional = coff + 20
        file.replaceSubrange((coff + 2)..<(coff + 4), with: [1, 0]) // one section
        let delayEntry = optional + 112 + 13 * 8
        if !delayed.isEmpty { file.replaceSubrange(delayEntry..<(delayEntry + 8), with: u32([base + importSize, delaySize])) }
        file.append(contentsOf: Array(".rdata\0\0".utf8))
        file.append(u32([UInt32(body.count), base, UInt32(body.count), UInt32(file.count + 32), 0, 0, 0, 0x4000_0040]))
        return file + body
    }

    func folder(_ files: [String: Data]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "game-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in files { try data.write(to: folder.appending(path: name)) }
        return folder
    }

    func detect(_ files: [String: Data]) throws -> GameGraphics {
        let folder = try folder(files)
        defer { try? FileManager.default.removeItem(at: folder) }
        return GameGraphics.detect(executable: folder.appending(path: "game.exe"))
    }

    @Test func readsImportAndDelayLoadTables() throws {
        let found = try detect(["game.exe": program(imports: ["KERNEL32.dll", "D3D9.dll"], delayed: ["d3d12.dll"])])
        #expect(found == GameGraphics(imported: [.d3d9, .d3d12]))
        #expect(!found.prefersDXVK)
    }

    /// As in GTA V: the import table says DirectX 9, the game loads 11 itself.
    @Test func aNamedNewerVersionOutweighsAnImportedOldOne() throws {
        let found = try detect(["game.exe": program(imports: ["d3d9.dll"], text: Data("x\0D3D11.dll\0".utf8))])
        #expect(found == GameGraphics(imported: [.d3d9], mentioned: [.d3d11]))
        #expect(!found.prefersDXVK)
    }

    @Test func followsTheGamesOwnDLLsButNotAGraphicsDLLNextToIt() throws {
        let found = try detect([
            "game.exe": program(imports: ["Engine.dll", "d3d9.dll"]),
            "engine.DLL": program(imports: ["renderer.dll"]),
            "Renderer.dll": program(text: Data("d3d10_1.dll".utf16.flatMap { [UInt8($0 & 0xFF), 0] })),
            "d3d9.dll": program(imports: ["vulkan-1.dll"]), // DXVK put there by hand
            "unused.dll": program(imports: ["d3d12.dll"])
        ])
        #expect(found == GameGraphics(imported: [.d3d9], mentioned: [.d3d10]))
        #expect(found.prefersDXVK)
    }

    /// As in Unreal Tournament: the program shows nothing, and nothing points to its renderers.
    @Test func aProgramThatShowsNothingIsJudgedByTheDLLsNextToIt() throws {
        let found = try detect(["game.exe": program(imports: ["core.dll"]), "core.dll": program(),
                                "glidedrv.dll": program(imports: ["glide2x.dll"]), "ddraw.dll": program(imports: ["d3d11.dll"])])
        #expect(found == GameGraphics(imported: [.glide]) && found.prefersLegacyMetal)
        #expect(try detect(["game.exe": program(imports: ["d3d8.dll"]), "other.dll": program(imports: ["d3d11.dll"])])
            == GameGraphics(imported: [.d3d8]))
    }

    @Test func survivesDamagedAndEmptyFiles() throws {
        #expect(try detect(["game.exe": Data()]) == GameGraphics())
        #expect(try detect(["game.exe": Data("MZ not a program".utf8)]) == GameGraphics())
        let whole = program(imports: ["d3d9.dll", "d3d11.dll"])
        for length in stride(from: 0, to: whole.count, by: 7) { _ = try detect(["game.exe": whole.prefix(length)]) }
        #expect(!GameGraphics().prefersDXVK)
    }

    @Test func picksDXVKOnlyForOlderGames() throws {
        let old = program(imports: ["d3d10.dll"]), new = program(imports: ["d3d11.dll"])
        let first = try folder(["Old.exe": old, "new.exe": new, "launcher.exe": old]), second = try folder(["old.exe": new])
        defer { for folder in [first, second] { try? FileManager.default.removeItem(at: folder) } }
        func installed(_ folder: URL, _ name: String, isLauncher: Bool = false) -> InstalledProgram {
            InstalledProgram(id: folder.path + name, name: name, launch: .file(folder.appending(path: name)),
                             executable: folder.appending(path: name), isLauncher: isLauncher)
        }
        let programs = [installed(first, "Old.exe"), installed(first, "new.exe"), installed(first, "launcher.exe", isLauncher: true)]
        #expect(DetectedGraphics.dxvkPrograms(among: programs, known: [:]) == ["old.exe": true])

        // One that no longer suits says so; one that's gone or can't be read keeps its answer.
        let known = ["new.exe": true, "launcher.exe": true, "gone.exe": true, "away.exe": true]
        #expect(DetectedGraphics.dxvkPrograms(among: programs + [installed(first, "away.exe")], known: known)
            == ["old.exe": true, "new.exe": false, "launcher.exe": false, "gone.exe": true, "away.exe": true])

        // Wine's settings go by file name, so games that share one have to agree.
        #expect(DetectedGraphics.dxvkPrograms(among: programs + [installed(second, "old.exe")], known: [:]) == [:])

        // An update that brings DirectX 11 counts, although the file was read before.
        try program(imports: ["d3d10.dll", "d3d11.dll"]).write(to: first.appending(path: "Old.exe"))
        #expect(DetectedGraphics.dxvkPrograms(among: programs, known: ["old.exe": true]) == ["old.exe": false])
    }

    /// DXVK hung the graphics chip in TrackMania. A game that got DXVK before loses it again, unless
    /// the user chose it.
    @Test func gamesForDirectX9AloneStayOnWineD3D() throws {
        #expect(!GameGraphics(imported: [.d3d9]).prefersDXVK)
        #expect(GameGraphics(imported: [.d3d10]).prefersDXVK)
        #expect(GameGraphics(imported: [.d3d9], mentioned: [.d3d10]).prefersDXVK)
        let game = try folder(["nine.exe": program(imports: ["d3d9.dll"])])
        defer { try? FileManager.default.removeItem(at: game) }
        let file = game.appending(path: "nine.exe")
        let programs = [InstalledProgram(id: "nine", name: "nine", launch: .file(file), executable: file, isLauncher: false)]
        #expect(DetectedGraphics.dxvkPrograms(among: programs, known: [:]) == [:])
        let found = DetectedGraphics.dxvkPrograms(among: programs, known: ["nine.exe": true])
        #expect(found == ["nine.exe": false])

        var settings = PfanneSettings(name: "P")
        settings.pins = ComponentPins(engine: "schnitzel-engine-26.3.0-11", dxvk: "x", d3dMetal: "m")
        settings.detectedDXVK = found
        #expect(settings.drawsWithDXVK("nine.exe") == false)
        settings.setGraphicsChoice(.dxvk, for: "nine.exe")
        #expect(settings.drawsWithDXVK("nine.exe") == true)
    }

    @Test func theUsersChoiceWinsOverTheDetection() throws {
        var settings = PfanneSettings(name: "P")
        settings.pins.engine = "schnitzel-engine-26.3.0-11"
        settings.detectedDXVK = ["old.exe": true, "mine.exe": true, "steamwebhelper.exe": true, "was.exe": false]
        settings.programs["Mine.exe"] = ProgramSettings(usesDXVK: false)
        #expect(settings.effectivePrograms["old.exe"]?.usesDXVK == true)
        #expect(settings.effectivePrograms["mine.exe"]?.usesDXVK == false)
        #expect(settings.effectivePrograms["was.exe"]?.usesDXVK == false)
        #expect(settings.effectivePrograms["steamwebhelper.exe"]?.avoidsDXVK == true)
        settings.graphics.layer = .wineD3D
        #expect(settings.effectivePrograms["old.exe"]?.usesDXVK == false)

        let copy = try PropertyListDecoder().decode(PfanneSettings.self, from: PropertyListEncoder().encode(settings))
        #expect(copy == settings)
    }

    @Test func aChoiceForOneProgramCanBeMadeAndTakenBack() {
        var settings = PfanneSettings(name: "P")
        settings.pins = ComponentPins(engine: "schnitzel-engine-26.3.0-11", dxvk: "x", d3dMetal: "m")
        #expect(settings.graphicsChoice(for: "Game.exe") == nil)
        #expect(settings.drawsWithDXVK("Game.exe") == false)

        settings.setGraphicsChoice(.dxvk, for: "Game.exe")
        #expect(settings.graphicsChoice(for: "GAME.exe") == .dxvk)
        #expect(settings.drawsWithDXVK("Game.exe") == true)

        // Back to automatic: no entry of its own, but one that clears the registry.
        settings.setGraphicsChoice(nil, for: "game.EXE")
        #expect(settings.programs.isEmpty && settings.detectedDXVK == ["game.exe": false])

        // Other settings of the same program stay, also under a name spelled differently.
        settings.programs["Game.exe"] = ProgramSettings(commandLineAppend: "-x")
        settings.detectedDXVK["game.exe"] = true
        settings.setGraphicsChoice(.own, for: "game.exe")
        #expect(settings.programs == ["Game.exe": ProgramSettings(commandLineAppend: "-x", usesDXVK: false)])
        #expect(settings.drawsWithDXVK("game.exe") == false)
        settings.setGraphicsChoice(nil, for: "game.exe")
        #expect(settings.programs == ["Game.exe": ProgramSettings(commandLineAppend: "-x")])
        #expect(settings.drawsWithDXVK("game.exe") == true)

        settings.graphics.layer = .dxvk
        #expect(settings.drawsWithDXVK("other.exe") == true)
        #expect(settings.drawsWithDXVK("steamwebhelper.exe") == false)
        settings.pins.dxvk = nil
        #expect(settings.drawsWithDXVK("other.exe") == nil)
    }

    @Test func olderEnginesDontGetDXVKByThemselves() {
        for (engine, works) in [("schnitzel-engine-26.3.0-9", false), ("schnitzel-engine-26.3.0-10", false),
                                ("schnitzel-engine-26.3.0-11", true), ("schnitzel-engine-26.3.0-12", true),
                                ("schnitzel-engine-26.4.0-1", true), ("sikarugir-engine-WS12WineSikarugir10.0_8", false)] {
            var settings = PfanneSettings(name: "P")
            settings.pins = ComponentPins(engine: engine, dxvk: "x", d3dMetal: "m")
            settings.detectedDXVK = ["old.exe": true]
            #expect(settings.drawsWithDXVK("old.exe") == works, "\(engine)")
            // Chosen by hand it's used anyway.
            settings.setGraphicsChoice(.dxvk, for: "old.exe")
            #expect(settings.drawsWithDXVK("old.exe") == true)
        }
        #expect(!DetectedGraphics.isSupported(byEngine: nil))
    }

    /// D3DMetal has no DirectX 9 and nothing for 32-bit programs, whatever the setting says.
    @Test func saysWhatAGameReallyDrawsWith() throws {
        let nine = GameGraphics(imported: [.d3d9]), eleven = GameGraphics(imported: [.d3d9], mentioned: [.d3d11])
        #expect(nine.builtin(for: .d3dMetal) == .wineD3D && nine.builtin(for: .dxmt) == .wineD3D)
        #expect(eleven.builtin(for: .d3dMetal) == .d3dMetal && eleven.builtin(for: .dxmt) == .dxmt)
        #expect(GameGraphics(imported: [.d3d11], is32Bit: true).builtin(for: .d3dMetal) == .wineD3D)
        #expect(GameGraphics(imported: [.d3d11], is32Bit: true).builtin(for: .dxmt) == .dxmt)
        #expect(GameGraphics().builtin(for: .d3dMetal) == .d3dMetal)
        #expect(try detect(["game.exe": PEBuilder.make(pe32Plus: false, importTable: (0, 0))]).is32Bit)
        #expect(try !detect(["game.exe": program()]).is32Bit)
    }

    @Test func findsTheRendererOfSourceEngineGames() throws {
        let game = try folder(["hl2.exe": program(imports: ["KERNEL32.dll"])])
        defer { try? FileManager.default.removeItem(at: game) }
        let executable = game.appending(path: "hl2.exe")
        #expect(GameGraphics.detect(executable: executable) == GameGraphics())
        for folder in ["bin", "bin/x64"] {
            try FileManager.default.createDirectory(at: game.appending(path: folder), withIntermediateDirectories: true)
            try program(imports: ["tier0.dll", "d3d9.dll"]).write(to: game.appending(path: "\(folder)/shaderapidx9.dll"))
            // What else is in there doesn't count.
            try program(imports: ["d3d11.dll"]).write(to: game.appending(path: "\(folder)/video.dll"))
            #expect(GameGraphics.detect(executable: executable) == GameGraphics(imported: [.d3d9]))
        }
        #expect(!GameGraphics.detect(executable: executable).prefersDXVK)
    }
}
