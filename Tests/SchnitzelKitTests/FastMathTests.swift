//
//  FastMathTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct FastMathTests {
    @Test func theSwitchKeepsTheProgramsOtherSettings() throws {
        var settings = PfanneSettings(name: "P")
        settings.setGraphicsChoice(.dxvk, for: "Old.exe")
        settings.setFastMath(true, for: "OLD.EXE")
        #expect(settings.hasFastMath("old.exe") && settings.graphicsChoice(for: "old.exe") == .dxvk)
        settings.setGraphicsChoice(nil, for: "old.exe")
        #expect(settings.hasFastMath("old.exe"))
        let copy = try PropertyListDecoder().decode(PfanneSettings.self, from: PropertyListEncoder().encode(settings))
        #expect(copy == settings)
        settings.setFastMath(false, for: "old.exe")
        #expect(!settings.hasFastMath("old.exe"))
    }

    @Test func programsWith32BitsHaveItOnUntilItIsTurnedOff() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        func installed(_ name: String, is32Bit: Bool?, isLauncher: Bool = false, id: String? = nil) throws -> InstalledProgram {
            let file = scratch.url.appending(path: (id ?? "") + name)
            if let is32Bit { try PEBuilder.make(pe32Plus: !is32Bit, importTable: (0, 0)).write(to: file) }
            return InstalledProgram(id: id ?? name, name: name, launch: .file(file), executable: file, isLauncher: isLauncher)
        }
        let programs = [try installed("Old.exe", is32Bit: true), try installed("new.exe", is32Bit: false),
                        try installed("launcher.exe", is32Bit: true, isLauncher: true), try installed("away.exe", is32Bit: nil)]
        #expect(DetectedGraphics.fastMathPrograms(among: programs, known: []) == ["old.exe"])
        // One that became 64-bit or a launcher loses it; one that's gone or can't be read keeps it.
        #expect(DetectedGraphics.fastMathPrograms(among: programs, known: ["new.exe", "launcher.exe", "away.exe", "gone.exe"])
            == ["old.exe", "away.exe", "gone.exe"])

        var settings = PfanneSettings(name: "P")
        settings.detected = DetectedGraphics.find(among: programs, known: settings.detected)
        #expect(settings.hasFastMath("OLD.exe") && !settings.hasFastMath("new.exe"))
        #expect(ProgramDefaults.fastMathList(settings.effectivePrograms) == "old.exe")
        settings.setFastMath(false, for: "Old.exe")
        settings.detected = DetectedGraphics.find(among: programs, known: settings.detected)
        #expect(!settings.hasFastMath("old.exe"))
        let copy = try PropertyListDecoder().decode(PfanneSettings.self, from: PropertyListEncoder().encode(settings))
        #expect(copy == settings && !copy.hasFastMath("old.exe"))
        settings.setFastMath(true, for: "old.exe")
        #expect(settings.hasFastMath("old.exe"))
    }

    @Test func wineHearsOfItOnlyWithAnEngineThatCanDoIt() async throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let store = ComponentStore(root: scratch.url.appending(path: "Components"))
        for name in ["plain", "fast"] {
            _ = try await store.install(.engine, version: name, archive: try await scratch.archive(
                try scratch.tree(name, ComponentStoreTests.sikarugirStyleEngine), name: "\(name).tar.gz"), source: "test")
        }
        let sidecar = store.component(.engine, "fast")!.root.appending(path: WineRuntime.x87Sidecar)
        try Data("tool".utf8).write(to: sidecar)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sidecar.path)
        #expect(store.component(.engine, "fast")!.hasFastMath && !store.component(.engine, "plain")!.hasFastMath)

        var pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "P", engine: "fast")
        pfanne.settings.graphics.layer = .wineD3D
        #expect(try WineRuntime.prepare(for: pfanne, store: store).environment()["SCHNITZEL_FAST_X87"] == nil)
        pfanne.settings.setFastMath(true, for: "Tool.exe")
        let env = try WineRuntime.prepare(for: pfanne, store: store).environment()
        #expect(env["SCHNITZEL_FAST_X87"] == sidecar.path && env["SCHNITZEL_FAST_X87_PROGRAMS"] == "tool.exe")
        pfanne.settings.pins.engine = "plain"
        #expect(try WineRuntime.prepare(for: pfanne, store: store).environment()["SCHNITZEL_FAST_X87"] == nil)
    }
}
