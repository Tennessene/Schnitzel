//
//  ProgramDXMTTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

/// DXMT for single programs, and Auto's rule: DirectX 10 and 11 with DXMT, 12 with D3DMetal.
@Suite struct ProgramDXMTTests {
    static let pins = ComponentPins(engine: "schnitzel-engine-26.3.0-12", dxvk: "x", dxmt: "t", d3dMetal: "m", legacyMetal: "l")

    @Test func directX10And11ButNot12() {
        #expect(GameGraphics(imported: [.d3d11]).prefersDXMT && GameGraphics(imported: [.d3d10]).prefersDXMT)
        #expect(GameGraphics(imported: [.d3d9], mentioned: [.d3d11]).prefersDXMT)
        #expect(!GameGraphics(imported: [.d3d12]).prefersDXMT && !GameGraphics(imported: [.d3d9]).prefersDXMT && !GameGraphics().prefersDXMT)
        // GTA V as its files show it. With DXMT its world washed out to white (December 18, 2026).
        #expect(!GameGraphics(imported: [.d3d9, .openGL], mentioned: [.d3d10, .d3d11, .d3d12, .directDraw]).prefersDXMT)
        // No game gets two layers.
        for found in [GameGraphics(imported: [.d3d9]), GameGraphics(imported: [.d3d11, .d3d9]), GameGraphics(imported: [.d3d12, .d3d9])] {
            #expect(!(found.prefersDXMT && found.prefersLegacyMetal))
        }
    }

    @Test func comesBeforeDXVKAndGivesWayToAChoice() throws {
        var settings = PfanneSettings(name: "P")
        settings.pins = Self.pins
        settings.detectedDXMT = ["ten.exe"]
        settings.detectedDXVK = ["ten.exe": true]
        #expect(settings.drawsWithDXMT("Ten.exe") && settings.drawsWithDXVK("ten.exe") == false)
        let copy = try PropertyListDecoder().decode(PfanneSettings.self, from: PropertyListEncoder().encode(settings))
        #expect(copy == settings)
        for choice in [ProgramGraphics.own, .dxvk, .legacyMetal] {
            settings.setGraphicsChoice(choice, for: "ten.exe")
            #expect(settings.graphicsChoice(for: "ten.exe") == choice && !settings.drawsWithDXMT("ten.exe"))
        }
        settings.setGraphicsChoice(nil, for: "ten.exe")
        #expect(settings.drawsWithDXMT("ten.exe"))

        // Where DXMT isn't possible, DirectX 10 keeps DXVK.
        var older = settings; older.pins.engine = "schnitzel-engine-26.3.0-11"
        var without = settings; without.pins.dxmt = nil
        for other in [older, without] { #expect(!other.drawsWithDXMT("ten.exe") && other.drawsWithDXVK("ten.exe") == true) }
        var plain = settings; plain.graphics.layer = .wineD3D
        #expect(!plain.drawsWithDXMT("ten.exe") && plain.drawsWithDXVK("ten.exe") == false)
        plain.setGraphicsChoice(.dxmt, for: "other.exe")
        #expect(plain.drawsWithDXMT("other.exe"))
    }

    /// D3DMetal replaces Wine's `d3d10.dll` with one that can't create a device, and DXMT has none.
    @Test func theRestOfDirectX10ComesFromWineNotD3DMetal() throws {
        var settings = PfanneSettings(name: "P")
        settings.pins = Self.pins
        settings.detectedDXMT = ["ten.exe"]
        let graphics = try ResolvedGraphics.resolve(layer: .auto, pins: settings.pins)
        #expect(ProgramDefaults.wineGraphicsList(settings.effectivePrograms, graphics: graphics).split(separator: ";").contains("ten.exe"))
    }

    /// Tested December 24, 2026: the launcher's window is the same with DXMT 0.81 as with WineD3D.
    @Test func theRockstarLauncherGetsDXMTFrom081On() throws {
        let launcher = #"Rockstar Games\Launcher\Launcher.exe"#
        for (dxmt, gets) in [("dxmt-v0.80", false), ("dxmt-v0.81", true), ("dxmt-v0.100", true), ("mullion-v0.5.1", false)] {
            var settings = PfanneSettings(name: "P")
            settings.pins = Self.pins
            settings.pins.dxmt = dxmt
            // By its path: other programs are called launcher.exe too.
            #expect(ProgramDefaults.dxmtList(settings.effectivePrograms) == (gets ? launcher : ""), "\(dxmt)")
            let graphics = try ResolvedGraphics.resolve(layer: .auto, pins: settings.pins)
            #expect(ProgramDefaults.wineGraphicsList(settings.effectivePrograms, graphics: graphics) == launcher)
            settings.graphics.layer = .wineD3D
            #expect(ProgramDefaults.dxmtList(settings.effectivePrograms).isEmpty)
        }
    }

    @Test func wineGetsItsFolderBesideLegacyMetals() async throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let store = ComponentStore(root: scratch.url.appending(path: "Components"))
        let engine = "schnitzel-engine-26.3.0-12", dll = LegacyMetalTests.builtin
        _ = try await store.install(.engine, version: engine, archive: try await scratch.archive(
            try scratch.tree("e", ComponentStoreTests.sikarugirStyleEngine), name: "e.tar.gz"), source: "test")
        let files = ["d3d11", "dxgi", "d3d10core", "winemetal"].flatMap { name in ["x86_64-windows", "i386-windows"].map { ("v1/\($0)/\(name).dll", dll) } }
        let dxmt = try await store.install(.dxmt, version: "dxmt-v0.80", archive: try await scratch.archive(
            try scratch.tree("t", Dictionary(uniqueKeysWithValues: files + [("v1/x86_64-unix/winemetal.so", "mac")])), name: "t.tar.gz"), source: "test")
        let legacy = try await LegacyMetalImport.importLegacyMetal(from: LegacyMetalTests().repository(scratch, "lm"), store: store)
        var pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "P", engine: engine)
        pfanne.settings.pins = ComponentPins(engine: engine, dxmt: dxmt.version, legacyMetal: legacy.version)
        #expect(try WineRuntime.prepare(for: pfanne, store: store).dxmt == nil)

        // Alone it takes the first number, because Wine stops at a gap.
        pfanne.settings.detectedDXMT = ["new.exe"]
        var runtime = try WineRuntime.prepare(for: pfanne, store: store)
        #expect(runtime.dllPathEnvironment() == ["SCHNITZEL_DLLPATH_1": dxmt.root.path, "SCHNITZEL_DLLPATH_1_PROGRAMS": "new.exe"])
        #expect(runtime.appliedFingerprint.contains("new.exe:") && runtime.appliedFingerprint.contains(":usesDXMT"))
        pfanne.settings.setGraphicsChoice(.legacyMetal, for: "old.exe")
        runtime = try WineRuntime.prepare(for: pfanne, store: store)
        let env = runtime.environment()
        #expect(env["SCHNITZEL_DLLPATH_1"] == legacy.root.path && env["SCHNITZEL_DLLPATH_1_PROGRAMS"] == "old.exe")
        #expect(env["SCHNITZEL_DLLPATH_2"] == dxmt.root.path && env["SCHNITZEL_DLLPATH_2_PROGRAMS"] == "new.exe")

        // Wine needs a copy of winemetal.dll in Windows' folders to find it.
        let prefix = try scratch.tree("prefix", ["drive_c/windows/system32/a.txt": "x", "drive_c/windows/syswow64/winemetal.dll": "there"])
        try PfanneSetup.addWineMetal(of: dxmt, prefix: prefix)
        func text(_ path: String) -> String? { try? String(contentsOf: prefix.appending(path: "drive_c/windows/\(path)"), encoding: .utf8) }
        #expect(text("system32/winemetal.dll") == dll && text("syswow64/winemetal.dll") == "there" && text("system32/d3d11.dll") == nil)
    }
}
