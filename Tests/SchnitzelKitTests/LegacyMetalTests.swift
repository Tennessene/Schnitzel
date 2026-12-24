//
//  LegacyMetalTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct LegacyMetalTests {
    static let builtin = String(repeating: "x", count: 0x40) + "Wine builtin DLL" + String(repeating: "y", count: 64)
    static let build = ["i386-windows/ddraw.dll": builtin, "x86_64-windows/ddraw.dll": builtin, "x86_64-unix/ddraw.so": "mac"]

    func repository(_ scratch: Scratch, _ name: String, _ files: [String: String] = build) throws -> URL {
        try scratch.tree(name, Dictionary(uniqueKeysWithValues: files.map { ("build/component/\($0.key)", $0.value) }))
    }

    @Test func importsABuildOnceAndANewOneBesideIt() async throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let store = ComponentStore(root: scratch.url.appending(path: "Components"))
        let first = try repository(scratch, "one")
        let imported = try await LegacyMetalImport.importLegacyMetal(from: first, store: store)
        #expect(imported.version.hasPrefix("legacymetal-") && imported.manifest.dlls == ["ddraw"])
        #expect(ComponentInspector.isFile(imported.root.appending(path: "x86_64-unix/ddraw.so")))
        // The same build again, this time by its inner folder.
        let again = try await LegacyMetalImport.importLegacyMetal(from: first.appending(path: "build/component"), store: store)
        #expect(again.version == imported.version && store.installed(.legacyMetal).count == 1)

        var changed = Self.build
        changed["x86_64-unix/ddraw.so"] = "mac 2"
        let second = try await LegacyMetalImport.importLegacyMetal(from: repository(scratch, "two", changed), store: store)
        #expect(second.version != imported.version && store.installed(.legacyMetal).count == 2)
    }

    @Test func refusesWhatWineWouldNotLoad() async throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let store = ComponentStore(root: scratch.url.appending(path: "Components"))
        var unmarked = Self.build, half = Self.build
        unmarked["i386-windows/ddraw.dll"] = String(repeating: "x", count: 200)
        half["x86_64-unix/ddraw.so"] = nil
        for (name, files) in [("unmarked", unmarked), ("half", half), ("none", ["readme.txt": "x"])] {
            let folder = try repository(scratch, name, files)
            await #expect(throws: ComponentError.self) { try await LegacyMetalImport.importLegacyMetal(from: folder, store: store) }
        }
        #expect(store.installed(.legacyMetal).isEmpty)
    }

    /// Where DXVK draws for everything, Wine prefers its DLLs. LegacyMetal's are builtin ones, so a program that
    /// uses it needs "builtin", and taking the choice back has to remove that again.
    @Test func comesBeforeDXVKForTheWholePfanne() throws {
        var settings = PfanneSettings(name: "P")
        settings.pins = ComponentPins(engine: "schnitzel-engine-26.3.0-11", dxvk: "x", legacyMetal: "l")
        settings.graphics.layer = .dxvk
        settings.setGraphicsChoice(.legacyMetal, for: "old.exe")
        #expect(settings.drawsWithDXVK("old.exe") == false && settings.drawsWithDXVK("other.exe") == true)
        let graphics = try ResolvedGraphics.resolve(layer: .dxvk, pins: settings.pins)
        func value(_ settings: PfanneSettings) -> RegistryValue? {
            PfanneRegistry.plan(graphics: graphics, dxvkDLLs: ["d3d9"], highResolutionMode: false, programs: settings.effectivePrograms)
                .value(PfanneRegistry.appDefaultsKey + "\\old.exe\\DllOverrides", "d3d9")
        }
        #expect(value(settings) == .string("builtin"))
        settings.setGraphicsChoice(nil, for: "old.exe")
        #expect(value(settings) == .delete)
    }

    @Test func aChoiceReplacesTheOneBefore() throws {
        var settings = PfanneSettings(name: "P")
        settings.pins = ComponentPins(engine: "schnitzel-engine-26.3.0-11", dxvk: "x", d3dMetal: "m", legacyMetal: "l")
        settings.detectedDXVK = ["old.exe": true]
        #expect(settings.drawsWithDXVK("old.exe") == true)
        settings.setGraphicsChoice(.legacyMetal, for: "Old.exe")
        #expect(settings.graphicsChoice(for: "OLD.EXE") == .legacyMetal && settings.drawsWithLegacyMetal("old.exe"))
        #expect(settings.drawsWithDXVK("old.exe") == false)
        let copy = try PropertyListDecoder().decode(PfanneSettings.self, from: PropertyListEncoder().encode(settings))
        #expect(copy == settings)
        settings.pins.legacyMetal = nil
        #expect(!settings.drawsWithLegacyMetal("old.exe"))
        settings.setGraphicsChoice(.dxvk, for: "old.exe")
        #expect(settings.graphicsChoice(for: "old.exe") == .dxvk && settings.programs["old.exe"]?.usesLegacyMetal == nil)
        settings.setGraphicsChoice(nil, for: "old.exe")
        #expect(settings.programs.isEmpty && settings.drawsWithDXVK("old.exe") == true)
    }

    @Test func recognizesDirectDrawGames() {
        let old = GameGraphics(imported: [.directDraw], is32Bit: true)
        #expect(old.builtin(for: .d3dMetal) == .wineD3D && old.builtin(for: .dxmt) == .wineD3D)
        #expect(!old.prefersDXVK && old.couldUse(["ddraw"]) && !old.couldUse(["d3d9"]))
        #expect(!GameGraphics(imported: [.d3d11]).couldUse(["ddraw"]))
        #expect(GameGraphics().couldUse(["ddraw"]))
        // A new game that also names DirectDraw stays with the Pfanne's graphics.
        #expect(GameGraphics(imported: [.d3d11], mentioned: [.directDraw]).builtin(for: .d3dMetal) == .d3dMetal)
    }

    @Test func drawsOldGamesByItselfUnlessSomethingElseWasChosen() throws {
        for api in [GameGraphics.API.d3d9, .d3d8, .directDraw, .glide] {
            #expect(GameGraphics(imported: [api]).prefersLegacyMetal && GameGraphics(mentioned: [api]).prefersLegacyMetal)
            // GTA V imports DirectX 9 and names 11.
            #expect(!GameGraphics(imported: [api], mentioned: [.d3d11]).prefersLegacyMetal)
        }
        #expect(!GameGraphics().prefersLegacyMetal && !GameGraphics(imported: [.d3d9], mentioned: [.d3d10]).prefersLegacyMetal)
        #expect(!GameGraphics(imported: [.openGL], mentioned: [.directDraw]).prefersLegacyMetal)
        #expect(GameGraphics(imported: [.openGL, .glide]).prefersLegacyMetal)

        var settings = PfanneSettings(name: "P")
        settings.pins = ComponentPins(engine: "schnitzel-engine-26.3.0-12", dxvk: "x", d3dMetal: "m", legacyMetal: "l")
        settings.detectedLegacyMetal = ["old.exe"]
        #expect(settings.drawsWithLegacyMetal("Old.exe") && settings.drawsWithDXVK("old.exe") == false)
        #expect(ProgramDefaults.legacyMetalList(settings.effectivePrograms) == "old.exe")
        let copy = try PropertyListDecoder().decode(PfanneSettings.self, from: PropertyListEncoder().encode(settings))
        #expect(copy == settings)
        for choice in [ProgramGraphics.own, .dxvk] {
            settings.setGraphicsChoice(choice, for: "old.exe")
            #expect(!settings.drawsWithLegacyMetal("old.exe") && settings.drawsWithDXVK("old.exe") == (choice == .dxvk))
        }
        settings.setGraphicsChoice(nil, for: "old.exe")
        #expect(settings.drawsWithLegacyMetal("old.exe"))
        // Chosen for the whole Pfanne, an engine that can't give it to Steam's games, or no version of it.
        for layer in [GraphicsLayer.wineD3D, .dxvk] {
            var other = settings; other.graphics.layer = layer
            #expect(!other.drawsWithLegacyMetal("old.exe"))
        }
        var older = settings; older.pins.engine = "schnitzel-engine-26.3.0-11"
        var without = settings; without.pins.legacyMetal = nil
        #expect(!older.drawsWithLegacyMetal("old.exe") && !without.drawsWithLegacyMetal("old.exe"))
        #expect(ProgramDefaults.legacyMetalList(without.effectivePrograms).isEmpty)
    }

    @Test func recognizesGlideGames() {
        let glide = GameGraphics(imported: [.glide], is32Bit: true)
        #expect(glide.couldUse(["ddraw", "glide2x"]) && !glide.couldUse(["ddraw"]) && glide.builtin(for: .d3dMetal) == .wineD3D)
        #expect(!glide.prefersDXVK)
    }

    static let placeholder = String(repeating: "x", count: 0x40) + "Wine placeholder DLL" + String(repeating: "y", count: 64)
    static let glideBuild = build.merging([
        "i386-windows/glide2x.dll": builtin, "x86_64-unix/glide2x.so": "mac", "i386-windows/glide3x.dll": builtin, "x86_64-unix/glide3x.so": "mac",
        "placeholders/glide2x.dll": placeholder, "placeholders/glide3x.dll": placeholder, "placeholders/other.dll": "not a stand-in"
    ]) { $1 }

    @Test func glideGetsItsStandInsAndTheyGoAgain() async throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let store = ComponentStore(root: scratch.url.appending(path: "Components"))
        let build = try await LegacyMetalImport.importLegacyMetal(from: repository(scratch, "lm", Self.glideBuild), store: store)
        #expect(build.manifest.dlls == ["ddraw", "glide2x", "glide3x"])
        let prefix = try scratch.tree("prefix", ["drive_c/windows/syswow64/other.txt": "x"])
        let system = prefix.appending(path: LegacyMetalPlaceholders.target)
        func text(_ name: String) -> String? { try? String(contentsOf: system.appending(path: name), encoding: .utf8) }

        // A Glide that a game installed stays.
        try "3dfx".write(to: system.appending(path: "glide3x.dll"), atomically: true, encoding: .utf8)
        try LegacyMetalPlaceholders.sync(build, prefix: prefix)
        #expect(text("glide2x.dll") == Self.placeholder && text("glide3x.dll") == "3dfx" && text("other.dll") == nil)
        #expect(LegacyMetalPlaceholders.record(prefix: prefix) == ["glide2x.dll"])
        // Again: nothing changes, and a lost one comes back.
        try FileManager.default.removeItem(at: system.appending(path: "glide2x.dll"))
        try LegacyMetalPlaceholders.sync(build, prefix: prefix)
        #expect(text("glide2x.dll") == Self.placeholder && LegacyMetalPlaceholders.record(prefix: prefix) == ["glide2x.dll"])

        try LegacyMetalPlaceholders.sync(nil, prefix: prefix)
        #expect(text("glide2x.dll") == nil && text("glide3x.dll") == "3dfx" && text("other.txt") == "x")
        #expect(!ComponentInspector.isFile(prefix.appending(path: LegacyMetalPlaceholders.recordName)))

        // One that a game's installer replaced meanwhile is the game's.
        try LegacyMetalPlaceholders.sync(build, prefix: prefix)
        try "3dfx".write(to: system.appending(path: "glide2x.dll"), atomically: true, encoding: .utf8)
        try LegacyMetalPlaceholders.sync(nil, prefix: prefix)
        #expect(text("glide2x.dll") == "3dfx")
    }

    @Test func onlyAPfanneThatNeedsStandInsIsSetUpAgain() async throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let store = ComponentStore(root: scratch.url.appending(path: "Components"))
        let engine = "schnitzel-engine-26.3.0-12"
        _ = try await store.install(.engine, version: engine, archive: try await scratch.archive(
            try scratch.tree("e", ComponentStoreTests.sikarugirStyleEngine), name: "e.tar.gz"), source: "test")
        let plain = try await LegacyMetalImport.importLegacyMetal(from: repository(scratch, "plain"), store: store)
        let glide = try await LegacyMetalImport.importLegacyMetal(from: repository(scratch, "glide", Self.glideBuild), store: store)
        var pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "P", engine: engine)
        pfanne.settings.graphics.layer = .wineD3D
        func fingerprint(_ version: String) throws -> String {
            pfanne.settings.pins.legacyMetal = version
            return try WineRuntime.prepare(for: pfanne, store: store).appliedFingerprint
        }
        // Installed, but no game uses it.
        #expect(try fingerprint(glide.version) == fingerprint(plain.version))
        pfanne.settings.setGraphicsChoice(.legacyMetal, for: "ut.exe")
        #expect(try !fingerprint(plain.version).contains("placeholders"))
        #expect(try fingerprint(glide.version).hasSuffix("placeholders=glide2x.dll,glide3x.dll"))
    }

    @Test func wineGetsTheFolderForTheChosenProgramsOnly() async throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let store = ComponentStore(root: scratch.url.appending(path: "Components"))
        for version in ["schnitzel-engine-26.3.0-11", "schnitzel-engine-26.3.0-12"] {
            let files = Dictionary(uniqueKeysWithValues: ComponentStoreTests.sikarugirStyleEngine.map { ($0.key, $0.value) })
            _ = try await store.install(.engine, version: version,
                                        archive: try await scratch.archive(try scratch.tree(version, files), name: "\(version).tar.gz"), source: "test")
        }
        let build = try await LegacyMetalImport.importLegacyMetal(from: repository(scratch, "lm"), store: store)
        var pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "P", engine: "schnitzel-engine-26.3.0-12")
        pfanne.settings.graphics.layer = .wineD3D
        pfanne.settings.pins.legacyMetal = build.version
        #expect(try WineRuntime.prepare(for: pfanne, store: store).legacyMetal == nil)
        pfanne.settings.setGraphicsChoice(.legacyMetal, for: "StarCraft.exe")

        // From -12 on it has variables of its own.
        var env = try WineRuntime.prepare(for: pfanne, store: store).environment()
        #expect(env["SCHNITZEL_DLLPATH_1"] == build.root.path && env["SCHNITZEL_DLLPATH_1_PROGRAMS"] == "starcraft.exe")
        #expect(env["SCHNITZEL_WINE_GRAPHICS_DLLPATH"] == nil)
        // Before, it borrows patch 0002's, which are free in a WineD3D Pfanne.
        pfanne.settings.pins.engine = "schnitzel-engine-26.3.0-11"
        env = try WineRuntime.prepare(for: pfanne, store: store).environment()
        #expect(env["SCHNITZEL_DLLPATH_1"] == nil && env["SCHNITZEL_WINE_GRAPHICS_DLLPATH"] == build.root.path)
        #expect(env["SCHNITZEL_WINE_GRAPHICS_PROGRAMS"] == "starcraft.exe" && pfanne.settings.legacyMetalReachesSteamGames)

        // A version that's gone is an error, not a quiet change of graphics.
        pfanne.settings.pins.legacyMetal = "legacymetal-gone"
        #expect(throws: PfanneError.self) { try WineRuntime.prepare(for: pfanne, store: store) }
    }

    @Test func onOlderEnginesOnlyTheStartedGameCanTakeTheFolder() async throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let store = ComponentStore(root: scratch.url.appending(path: "Components"))
        let engine = "schnitzel-engine-26.3.0-11"
        _ = try await store.install(.engine, version: engine, archive: try await scratch.archive(
            try scratch.tree("e", ComponentStoreTests.sikarugirStyleEngine), name: "e.tar.gz"), source: "test")
        let d3d = try scratch.tree("d3d", ["lib/external/D3DMetal.framework/Versions/A/D3DMetal": "a",
                                           "lib/wine/x86_64-windows/d3d11.dll": "apple"])
        _ = try await store.importFolder(.d3dMetal, version: "m", from: d3d.appending(path: "lib"), sourceDescription: "test")
        let build = try await LegacyMetalImport.importLegacyMetal(from: repository(scratch, "lm"), store: store)
        var pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "P", engine: engine)
        pfanne.settings.graphics.layer = .d3dMetal
        pfanne.settings.pins.d3dMetal = "m"
        pfanne.settings.pins.legacyMetal = build.version
        pfanne.settings.setGraphicsChoice(.legacyMetal, for: "starcraft.exe")
        let runtime = try WineRuntime.prepare(for: pfanne, store: store)
        try #require(!runtime.wineGraphicsEnvironment.isEmpty)
        // The Rockstar launcher keeps Wine's own graphics DLLs.
        #expect(runtime.environment()["SCHNITZEL_WINE_GRAPHICS_PROGRAMS"] == #"Rockstar Games\Launcher\Launcher.exe"#)
        #expect(runtime.legacyMetalEnvironment(launched: "steam.exe").isEmpty && !pfanne.settings.legacyMetalReachesSteamGames)
        #expect(runtime.legacyMetalEnvironment(launched: "StarCraft.exe")
            == ["SCHNITZEL_WINE_GRAPHICS_DLLPATH": build.root.path, "SCHNITZEL_WINE_GRAPHICS_PROGRAMS": "starcraft.exe"])
    }

    @Test func enginesFromTwelveOnReadTheirOwnVariables() {
        for (engine, reads) in [("schnitzel-engine-26.3.0-11", false), ("schnitzel-engine-26.3.0-11-soundtest", false),
                                ("schnitzel-engine-26.3.0-12", true), ("schnitzel-engine-26.4.0-1", true),
                                ("sikarugir-engine-WS12WineSikarugir10.0_8", false)] {
            #expect(WineRuntime.readsDLLPaths(engine: engine) == reads, "\(engine)")
        }
    }
}
