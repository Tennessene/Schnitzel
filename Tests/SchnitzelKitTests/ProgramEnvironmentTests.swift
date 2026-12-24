//
//  ProgramEnvironmentTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct ProgramEnvironmentTests {
    @Test func aProgramsSwitchesChangeOnlyWhatDiffersFromThePfanne() {
        var settings = PfanneSettings(name: "P")
        settings.metal.metalHud = true
        settings.changeSettings(of: "Game.exe") { $0.metalHud = false; $0.forceVSync = true; $0.dlss = false }
        // DLSS is off in the Pfanne too, so there's nothing to change.
        #expect(settings.environmentChanges == ["game.exe": ["MTL_HUD_ENABLED": nil, "MTL_HUD_LOG_ENABLED": nil, "SCHNITZEL_DISPLAY_SYNC": nil]])
        settings.metal.metalHud = false
        settings.changeSettings(of: "GAME.EXE") { $0.metalHud = nil; $0.dlss = true }
        #expect(settings.environmentChanges == ["game.exe": ["D3DM_ENABLE_METALFX": "1", "SCHNITZEL_DISPLAY_SYNC": nil]])
        settings.changeSettings(of: "game.exe") { $0 = ProgramSettings() }
        #expect(settings.programs.isEmpty && settings.environmentChanges.isEmpty)
    }

    @Test func halfTheRefreshRateForOneProgramOrAll() throws {
        var settings = PfanneSettings(name: "P")
        settings.changeSettings(of: "game.exe") { $0.vSync = .half }
        #expect(settings.environmentChanges == ["game.exe": ["SCHNITZEL_DISPLAY_SYNC": nil, "SCHNITZEL_FRAME_DIVISOR": "2"]])
        // The other way round: the Pfanne halves, one program doesn't.
        settings.metal.vSync = .half
        #expect(settings.environmentChanges.isEmpty)
        settings.changeSettings(of: "game.exe") { $0.vSync = .on }
        #expect(settings.environmentChanges == ["game.exe": ["SCHNITZEL_FRAME_DIVISOR": nil]])
        settings.changeSettings(of: "game.exe") { $0.vSync = .off }
        #expect(settings.environmentChanges == ["game.exe": ["SCHNITZEL_FRAME_DIVISOR": nil, "SCHNITZEL_DISPLAY_SYNC": "0"]])
        #expect(ProgramSettings(forceVSync: true).filled(from: ProgramSettings(forceVSync: true, halfVSync: true)).vSync == .on)
        #expect(ProgramSettings().filled(from: ProgramSettings(forceVSync: true, halfVSync: true)).vSync == .half)
        let copy = try PropertyListDecoder().decode(PfanneSettings.self, from: PropertyListEncoder().encode(settings))
        #expect(copy == settings && copy.metal.vSync == .half)
        settings.changeSettings(of: "game.exe") { $0.vSync = nil }
        #expect(settings.programs.isEmpty)
        for (engine, can) in [("schnitzel-engine-26.3.0-14", false), ("schnitzel-engine-26.3.0-15", true)] {
            settings.pins.engine = engine
            #expect(settings.canHalveVSync == can)
        }
    }

    @Test func variablesTheWholePfanneNeedsAreRefused() {
        for name in ["WINEPREFIX", "winemsync", "DYLD_LIBRARY_PATH", "SCHNITZEL_ENV_1", "CX_ROOT", "PATH", "1A", "A B", "", "Ä"] {
            #expect(!ProgramEnvironment.isAllowed(name), "\(name)")
        }
        for name in ["DXVK_HUD", "D3DM_SUPPORT_DXR", "ROSETTA_ADVERTISE_AVX", "_x1"] { #expect(ProgramEnvironment.isAllowed(name), "\(name)") }
        // Also when they come from a file.
        var settings = PfanneSettings(name: "P")
        settings.programs["a.exe"] = ProgramSettings(environment: ["WINEPREFIX": "/", "A": "", "B": "2"])
        #expect(settings.environmentChanges == ["a.exe": ["A": nil, "B": "2"]])
    }

    @Test func linesAreReadAndWritten() {
        let (variables, refused) = ProgramEnvironment.parse("DXVK_HUD = fps\n\n A=b=c d \nOFF=\nnonsense\nWINEPREFIX=/x\n=1")
        #expect(variables == ["DXVK_HUD": "fps", "A": "b=c d", "OFF": ""])
        #expect(refused == ["nonsense", "WINEPREFIX=/x", "=1"])
        #expect(ProgramEnvironment.parse(ProgramEnvironment.text(variables)).variables == variables)
    }

    @Test func wineGetsThePfannesValueBeforeThePrograms() {
        let lists = ProgramEnvironment.lists(
            ["b.exe": ["HUD": "1", "SYNC": nil], "a.exe": ["HUD": "1"], "c.exe": ["HUD": "2"], "ü.exe": ["OTHER": "1"]],
            environment: ["SYNC": "0"])
        #expect(lists == [
            "SCHNITZEL_ENV_1": "HUD",
            "SCHNITZEL_ENV_2": "HUD=1", "SCHNITZEL_ENV_2_PROGRAMS": "a.exe;b.exe",
            "SCHNITZEL_ENV_3": "HUD=2", "SCHNITZEL_ENV_3_PROGRAMS": "c.exe",
            "SCHNITZEL_ENV_4": "SYNC=0",
            "SCHNITZEL_ENV_5": "SYNC", "SCHNITZEL_ENV_5_PROGRAMS": "b.exe"
        ])
        #expect(ProgramEnvironment.lists([:], environment: ["SYNC": "0"]).isEmpty)
    }

    @Test func settingsSurviveSavingAndLayOverOthers() throws {
        var settings = PfanneSettings(name: "P")
        settings.changeSettings(of: "game.exe") { $0.forceVSync = false; $0.environment = ["A": "1"] }
        let copy = try PropertyListDecoder().decode(PfanneSettings.self, from: PropertyListEncoder().encode(settings))
        #expect(copy == settings && copy.ownSettings(of: "GAME.exe").forceVSync == false)
        let filled = ProgramSettings(environment: ["A": "1"]).filled(from: ProgramSettings(dlss: true, environment: ["A": "2", "B": "3"]))
        #expect(filled == ProgramSettings(dlss: true, environment: ["A": "1", "B": "3"]))
        // Choosing graphics keeps them.
        settings.setGraphicsChoice(.dxvk, for: "game.exe")
        settings.setGraphicsChoice(nil, for: "game.exe")
        #expect(settings.ownSettings(of: "game.exe") == ProgramSettings(forceVSync: false, environment: ["A": "1"]))
    }

    @Test func olderEnginesGetThemOnlyForTheProgramSchnitzelStarts() async throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let store = ComponentStore(root: scratch.url.appending(path: "Components"))
        let old = "schnitzel-engine-26.3.0-13", new = "schnitzel-engine-26.3.0-14"
        for name in [old, new] {
            _ = try await store.install(.engine, version: name, archive: try await scratch.archive(
                try scratch.tree(name, ComponentStoreTests.sikarugirStyleEngine), name: "\(name).tar.gz"), source: "test")
        }
        var pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "P", engine: old)
        pfanne.settings.graphics.layer = .wineD3D
        pfanne.settings.changeSettings(of: "Game.exe") { $0.metalHud = true; $0.forceVSync = true }
        #expect(!pfanne.settings.environmentReachesSteamGames)
        var runtime = try WineRuntime.prepare(for: pfanne, store: store)
        let own = runtime.environment(launched: "game.EXE"), other = runtime.environment(launched: "steam.exe")
        #expect(own["MTL_HUD_ENABLED"] == "1" && own["SCHNITZEL_DISPLAY_SYNC"] == nil && own["SCHNITZEL_ENV_1"] == nil)
        #expect(other["MTL_HUD_ENABLED"] == nil && other["SCHNITZEL_DISPLAY_SYNC"] == "0")

        pfanne.settings.pins.engine = new
        #expect(pfanne.settings.environmentReachesSteamGames)
        runtime = try WineRuntime.prepare(for: pfanne, store: store)
        let env = runtime.environment(launched: "game.exe")
        #expect(env["MTL_HUD_ENABLED"] == nil && env["SCHNITZEL_DISPLAY_SYNC"] == "0")
        #expect(env["SCHNITZEL_ENV_1"] == "MTL_HUD_ENABLED" && env["SCHNITZEL_ENV_1_PROGRAMS"] == nil)
        #expect(env["SCHNITZEL_ENV_2"] == "MTL_HUD_ENABLED=1" && env["SCHNITZEL_ENV_2_PROGRAMS"] == "game.exe")
    }
}
