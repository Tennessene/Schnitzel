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
        #expect(settings.programs.isEmpty && !settings.hasFastMath("old.exe"))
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
