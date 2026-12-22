//
//  PfanneSettingsTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct PfanneSettingsTests {
    @Test func defaultsMatchThePlan() {
        let settings = PfanneSettings(name: "Test")
        #expect(settings.wine.windowsVersion == .win10)
        #expect(settings.wine.enhancedSync == .msync)
        #expect(settings.graphics.layer == .auto)
        #expect(settings.metal.dlssEnabled == false)
        #expect(settings.wine.highResolutionMode == false)
    }

    @Test func roundTripsThroughAPropertyList() throws {
        var settings = PfanneSettings(name: "GTA V Pfanne")
        settings.wine.windowsVersion = .win11
        settings.graphics.layer = .dxvk
        settings.changePins { $0.engine = "WS12WineSikarugir11.0_1"; $0.dxvk = "v1.10.3" }

        let url = FileManager.default.temporaryDirectory.appending(path: "pfanne-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: url) }
        try settings.encode(to: url)
        #expect(try PfanneSettings.decode(from: url) == settings)
    }

    @Test func missingKeysFallBackToDefaults() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["name": "Old"], format: .xml, options: 0)
        let settings = try PropertyListDecoder().decode(PfanneSettings.self, from: data)
        #expect(settings.name == "Old")
        #expect(settings.wine.windowsVersion == .win10)
        #expect(settings.pins == ComponentPins())
    }

    @Test func refusesFilesFromANewerSchnitzel() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["name": "Future", "fileVersion": 99], format: .xml, options: 0)
        #expect(throws: PfanneError.newerFileVersion(99)) {
            try PropertyListDecoder().decode(PfanneSettings.self, from: data)
        }
    }

    @Test func changingPinsKeepsThePreviousOnesForRollback() {
        var settings = PfanneSettings(name: "Test")
        settings.changePins { $0.engine = "A" }
        settings.changePins { $0.engine = "B" }
        #expect(settings.pins.engine == "B")
        #expect(settings.previousPins?.engine == "A")

        let rolledBack = settings.rollBack()
        #expect(rolledBack)
        #expect(settings.pins.engine == "A")
        #expect(settings.previousPins?.engine == "B")
    }

    @Test func unchangedPinsDoNotOverwriteRollback() {
        var settings = PfanneSettings(name: "Test")
        settings.changePins { $0.engine = "A" }
        settings.changePins { $0.engine = "B" }
        settings.changePins { $0.engine = "B" }
        #expect(settings.previousPins?.engine == "A")
    }

    @Test func environmentNeverOverridesDLLs() {
        for sync in EnhancedSync.allCases {
            for layer in GraphicsLayer.allCases {
                var settings = PfanneSettings(name: "Test")
                settings.wine.enhancedSync = sync
                settings.graphics.layer = layer
                settings.metal.metalHud = true
                var env: [String: String] = [:]
                settings.environmentVariables(wineEnv: &env)
                #expect(env["WINEDLLOVERRIDES"] == nil)
            }
        }
    }

    @Test func metalHUDAlsoLogsFrameTimes() {
        var settings = PfanneSettings(name: "Test")
        var env: [String: String] = [:]
        settings.environmentVariables(wineEnv: &env)
        #expect(env["MTL_HUD_ENABLED"] == nil && env["MTL_HUD_LOG_ENABLED"] == nil)
        settings.metal.metalHud = true
        settings.environmentVariables(wineEnv: &env)
        #expect(env["MTL_HUD_ENABLED"] == "1" && env["MTL_HUD_LOG_ENABLED"] == "1")
    }

    @Test func forceVSyncIsOffUnlessTurnedOn() throws {
        var settings = PfanneSettings(name: "Test")
        #expect(!settings.metal.forceVSync)
        var env: [String: String] = [:]
        settings.environmentVariables(wineEnv: &env)
        #expect(env["SCHNITZEL_DISPLAY_SYNC"] == "0")
        settings.metal.forceVSync = true
        env = [:]
        settings.environmentVariables(wineEnv: &env)
        #expect(env["SCHNITZEL_DISPLAY_SYNC"] == nil)
        // Older files don't have the setting.
        let old = try PropertyListDecoder().decode(PfanneMetalConfig.self, from: PropertyListEncoder().encode(["metalHud": true]))
        #expect(!old.forceVSync && old.metalHud)
    }

    @Test func msyncAlsoSetsESyncForD3DMetal() {
        var env: [String: String] = [:]
        PfanneSettings(name: "Test").environmentVariables(wineEnv: &env)
        #expect(env["WINEMSYNC"] == "1")
        #expect(env["WINEESYNC"] == "1")
    }
}

@Suite struct GraphicsTests {
    @Test func autoPrefersD3DMetalThenWineD3D() throws {
        let all = ComponentPins(engine: "E", dxvk: "V", dxmt: "M", d3dMetal: "D")
        #expect(try ResolvedGraphics.resolve(layer: .auto, pins: all).provider == .d3dMetal)

        // A Pfanne with DXMT installed but no D3DMetal (what every new Pfanne gets once DXMT
        // is downloaded) must not use DXMT for everything: the Rockstar Games Launcher stops
        // at DXMT's missing SwapDeviceContextState (November 2026, Schnitzel engine 26.3.0-3).
        let noD3DMetal = ComponentPins(engine: "E", dxvk: "V", dxmt: "M")
        #expect(try ResolvedGraphics.resolve(layer: .auto, pins: noD3DMetal)
            == ResolvedGraphics(provider: .wineD3D, defaultSlot: .builtin, installsDXVK: true))
        // DXMT is still there when chosen.
        #expect(try ResolvedGraphics.resolve(layer: .dxmt, pins: noD3DMetal).provider == .dxmt)
        // The DXVK layer keeps Auto's builtin provider for the other DLLs, so not DXMT either.
        #expect(try ResolvedGraphics.resolve(layer: .dxvk, pins: noD3DMetal).provider == .wineD3D)

        let nothing = ComponentPins(engine: "E")
        let resolved = try ResolvedGraphics.resolve(layer: .auto, pins: nothing)
        #expect(resolved == ResolvedGraphics(provider: .wineD3D, defaultSlot: .builtin, installsDXVK: false))
    }

    @Test func layersThatNeedAMissingComponentThrow() {
        let pins = ComponentPins(engine: "E")
        #expect(throws: GraphicsError.notPinned(.dxvk)) { try ResolvedGraphics.resolve(layer: .dxvk, pins: pins) }
        #expect(throws: GraphicsError.notPinned(.d3dMetal)) { try ResolvedGraphics.resolve(layer: .d3dMetal, pins: pins) }
        #expect(throws: GraphicsError.notPinned(.dxmt)) { try ResolvedGraphics.resolve(layer: .dxmt, pins: pins) }
    }

    @Test func dxvkLayerUsesWinesOwnBuiltins() throws {
        let pins = ComponentPins(engine: "E", dxvk: "V", d3dMetal: "D")
        let resolved = try ResolvedGraphics.resolve(layer: .dxvk, pins: pins)
        #expect(resolved == ResolvedGraphics(provider: .wineD3D, defaultSlot: .native, installsDXVK: true))
    }
}

@Suite struct RegistryPlanTests {
    let dxvkDLLs = ["d3d9", "d3d10", "d3d10_1", "d3d10core", "d3d11", "dxgi"]

    @Test func everyPfanneGivesSteamsWebHelperItsOptions() {
        let graphics = ResolvedGraphics(provider: .dxmt, defaultSlot: .builtin, installsDXVK: false)
        let plan = PfanneRegistry.plan(graphics: graphics, dxvkDLLs: [], highResolutionMode: false,
                                       programs: PfanneSettings(name: "P").effectivePrograms)
        let key = PfanneRegistry.appDefaultsKey + #"\steamwebhelper.exe"#
        #expect(plan.value(key, "CommandLineAppend") == .string("--no-sandbox --in-process-gpu --disable-gpu"))
        #expect(plan.value(PfanneRegistry.appDefaultsKey + #"\socialclubhelper.exe"#, "CommandLineAppend")
                == .string("--in-process-gpu --disable-gpu --disable-gpu-compositing"))
        #expect(plan.regFileText.contains(#"[HKEY_CURRENT_USER\Software\Wine\AppDefaults\steamwebhelper.exe]"#))
    }

    @Test func browserHelpersStayOffDXVK() {
        let programs = PfanneSettings(name: "P").effectivePrograms
        for helper in ["steamwebhelper.exe", "socialclubhelper.exe"] {
            let key = PfanneRegistry.appDefaultsKey + "\\" + helper + #"\DllOverrides"#
            let dxvk = PfanneRegistry.plan(
                graphics: ResolvedGraphics(provider: .wineD3D, defaultSlot: .native, installsDXVK: true),
                dxvkDLLs: dxvkDLLs, highResolutionMode: false, programs: programs)
            for dll in dxvkDLLs {
                #expect(dxvk.value(PfanneRegistry.dllOverridesKey, dll) == .string(dll == "dxgi" ? "builtin" : "native,builtin"))
                #expect(dxvk.value(key, dll) == .string("builtin"))
            }
            // Back on Auto the entries go away again.
            let auto = PfanneRegistry.plan(
                graphics: ResolvedGraphics(provider: .d3dMetal, defaultSlot: .builtin, installsDXVK: true),
                dxvkDLLs: dxvkDLLs, highResolutionMode: false, programs: programs)
            for dll in dxvkDLLs { #expect(auto.value(key, dll) == .delete) }
        }
    }

    @Test func changingOneProgramSettingKeepsTheOthers() {
        var settings = PfanneSettings(name: "P")
        settings.programs["steamwebhelper.exe"] = ProgramSettings(commandLineAppend: "--x")
        #expect(settings.effectivePrograms["steamwebhelper.exe"]?.commandLineAppend == "--x")
        #expect(settings.effectivePrograms["steamwebhelper.exe"]?.avoidsDXVK == true)

        settings.programs["steamwebhelper.exe"] = ProgramSettings(avoidsDXVK: false)
        let plan = PfanneRegistry.plan(
            graphics: ResolvedGraphics(provider: .wineD3D, defaultSlot: .native, installsDXVK: true),
            dxvkDLLs: dxvkDLLs, highResolutionMode: false, programs: settings.effectivePrograms)
        let key = PfanneRegistry.appDefaultsKey + #"\steamwebhelper.exe"#
        #expect(plan.value(key + #"\DllOverrides"#, "dxgi") == .delete)
        #expect(plan.value(key, "CommandLineAppend") == .string("--no-sandbox --in-process-gpu --disable-gpu"))
    }

    @Test func aProgramCanUseDXVKInAD3DMetalPfanne() {
        var settings = PfanneSettings(name: "P")
        settings.programs[#"C:\Games\Old.exe"#] = ProgramSettings(usesDXVK: true)
        settings.programs["both.exe"] = ProgramSettings(avoidsDXVK: true, usesDXVK: true)
        settings.programs["möwe.exe"] = ProgramSettings(usesDXVK: true)
        settings.programs["back.exe"] = ProgramSettings(usesDXVK: false)
        let programs = settings.effectivePrograms
        func plan(_ graphics: ResolvedGraphics) -> (String, String) -> RegistryValue? {
            let plan = PfanneRegistry.plan(graphics: graphics, dxvkDLLs: dxvkDLLs, highResolutionMode: false, programs: programs)
            return { plan.value(PfanneRegistry.appDefaultsKey + "\\" + $0 + #"\DllOverrides"#, $1) }
        }

        let metal = ResolvedGraphics(provider: .d3dMetal, defaultSlot: .builtin, installsDXVK: true)
        let value = plan(metal)
        #expect(value("old.exe", "d3d9") == .string("native,builtin"))
        #expect(value("old.exe", "d3d11") == .string("native,builtin"))
        // DXVK draws through Wine's own dxgi, which patch 0002 gives this program.
        #expect(value("old.exe", "dxgi") == .delete)
        #expect(value("old.exe", "d3d12") == .delete)
        for other in ["both.exe", "möwe.exe", "back.exe"] { #expect(value(other, "d3d9") == .delete) }
        #expect(ProgramDefaults.wineGraphicsList(programs, graphics: metal)
            == #"Rockstar Games\Launcher\Launcher.exe;old.exe"#)

        // Without DXVK installed, or where everything uses it already, nothing is set.
        for graphics in [ResolvedGraphics(provider: .d3dMetal, defaultSlot: .builtin, installsDXVK: false),
                         ResolvedGraphics(provider: .wineD3D, defaultSlot: .native, installsDXVK: true)] {
            #expect(plan(graphics)("old.exe", "d3d9") == .delete)
            #expect(ProgramDefaults.wineGraphicsList(programs, graphics: graphics)
                == #"Rockstar Games\Launcher\Launcher.exe"#)
        }
    }

    @Test func aPfanneCanChangeOrTurnOffAProgramSetting() {
        var settings = PfanneSettings(name: "P")
        settings.programs[#"C:\Games\Steam\SteamWebHelper.EXE"#] = ProgramSettings(commandLineAppend: "  ")
        settings.programs["game.exe"] = ProgramSettings(commandLineAppend: " -dx11 ", reason: "test")
        let graphics = ResolvedGraphics(provider: .wineD3D, defaultSlot: .builtin, installsDXVK: false)
        let plan = PfanneRegistry.plan(graphics: graphics, dxvkDLLs: [], highResolutionMode: false,
                                       programs: settings.effectivePrograms)
        #expect(plan.value(PfanneRegistry.appDefaultsKey + #"\steamwebhelper.exe"#, "CommandLineAppend") == .delete)
        #expect(plan.value(PfanneRegistry.appDefaultsKey + #"\game.exe"#, "CommandLineAppend") == .string("-dx11"))
        #expect(ProgramSettings.key(for: "/x/Y/Launcher.exe") == "launcher.exe")
    }

    @Test func avxIsOnByDefaultAndVersion1FilesAreMigrated() throws {
        #expect(PfanneSettings(name: "New").wine.avxEnabled)
        var env: [String: String] = [:]
        PfanneSettings(name: "New").environmentVariables(wineEnv: &env)
        #expect(env["ROSETTA_ADVERTISE_AVX"] == "1")

        // Version 1 saved false only because it was the default: migrated to on.
        let v1 = try PropertyListSerialization.data(
            fromPropertyList: ["fileVersion": 1, "name": "Old", "wine": ["avxEnabled": false]], format: .xml, options: 0)
        let migrated = try PropertyListDecoder().decode(PfanneSettings.self, from: v1)
        #expect(migrated.wine.avxEnabled)
        #expect(migrated.fileVersion == PfanneSettings.currentFileVersion)

        // From version 2 on, false is the user's choice and stays.
        var off = PfanneSettings(name: "Off")
        off.wine.avxEnabled = false
        let saved = try PropertyListEncoder().encode(off)
        #expect(try PropertyListDecoder().decode(PfanneSettings.self, from: saved).wine.avxEnabled == false)
        var offEnv: [String: String] = [:]
        off.environmentVariables(wineEnv: &offEnv)
        #expect(offEnv["ROSETTA_ADVERTISE_AVX"] == nil)
    }

    @Test func olderSettingsFilesHaveNoProgramsButGetTheDefaults() throws {
        let old = Data(#"""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>fileVersion</key><integer>1</integer><key>name</key><string>Old</string></dict></plist>
        """#.utf8)
        let settings = try PropertyListDecoder().decode(PfanneSettings.self, from: old)
        #expect(settings.programs.isEmpty)
        #expect(settings.effectivePrograms["steamwebhelper.exe"] != nil)
        var changed = settings
        changed.programs["game.exe"] = ProgramSettings(commandLineAppend: "-x")
        let encoded = try PropertyListEncoder().encode(changed)
        #expect(try PropertyListDecoder().decode(PfanneSettings.self, from: encoded).programs == changed.programs)
    }

    @Test func builtinSlotSetsEveryGraphicsDLLToBuiltin() {
        let graphics = ResolvedGraphics(provider: .d3dMetal, defaultSlot: .builtin, installsDXVK: true)
        let plan = PfanneRegistry.plan(graphics: graphics, dxvkDLLs: dxvkDLLs, highResolutionMode: false)
        for dll in PfanneRegistry.managedGraphicsDLLs {
            #expect(plan.value(PfanneRegistry.dllOverridesKey, dll) == .string("builtin"))
        }
    }

    @Test func nativeSlotUsesDXVKOnlyForItsOwnDLLs() {
        let graphics = ResolvedGraphics(provider: .wineD3D, defaultSlot: .native, installsDXVK: true)
        let plan = PfanneRegistry.plan(graphics: graphics, dxvkDLLs: dxvkDLLs, highResolutionMode: false)
        #expect(plan.value(PfanneRegistry.dllOverridesKey, "d3d11") == .string("native,builtin"))
        #expect(plan.value(PfanneRegistry.dllOverridesKey, "dxgi") == .string("builtin"))
        #expect(plan.value(PfanneRegistry.dllOverridesKey, "d3d12") == .string("builtin"))
    }

    @Test func highResolutionModeSetsRetinaAndDPI() {
        let graphics = ResolvedGraphics(provider: .wineD3D, defaultSlot: .builtin, installsDXVK: false)
        let on = PfanneRegistry.plan(graphics: graphics, dxvkDLLs: [], highResolutionMode: true)
        #expect(on.value(PfanneRegistry.macDriverKey, "RetinaMode") == .string("y"))
        #expect(on.value(PfanneRegistry.desktopKey, "LogPixels") == .dword(192))
        let off = PfanneRegistry.plan(graphics: graphics, dxvkDLLs: [], highResolutionMode: false)
        #expect(off.value(PfanneRegistry.macDriverKey, "RetinaMode") == .string("n"))
        #expect(off.value(PfanneRegistry.desktopKey, "LogPixels") == .dword(96))
    }

    @Test func writesAValidRegFile() {
        var plan = RegistryPlan()
        plan.set(#"HKEY_CURRENT_USER\Software\Test"#, "Path", .string(#"C:\Games\"Quoted""#))
        plan.set(#"HKEY_CURRENT_USER\Software\Test"#, "Count", .dword(0xC0))
        plan.set(#"HKEY_CURRENT_USER\Software\Test"#, "Old", .delete)
        #expect(plan.regFileText == #"""
        REGEDIT4

        [HKEY_CURRENT_USER\Software\Test]
        "Path"="C:\\Games\\\"Quoted\""
        "Count"=dword:000000c0
        "Old"=-

        """#)
    }
}

@Suite struct WineGraphicsProgramTests {
    @Test func listsPathEndingsOrFileNames() {
        let programs = ProgramDefaults.effective([
            "C:\\Games\\Old.exe": ProgramSettings(usesWineGraphics: true),
            "odd.exe": ProgramSettings(usesWineGraphics: true, pathEnding: "a;b.exe"),
            "steam.exe": ProgramSettings(commandLineAppend: "-x")
        ])
        let graphics = ResolvedGraphics(provider: .d3dMetal, defaultSlot: .builtin, installsDXVK: true)
        #expect(ProgramDefaults.wineGraphicsList(programs, graphics: graphics) == #"Rockstar Games\Launcher\Launcher.exe;old.exe"#)
    }

    @Test func oldSettingsFilesStillDecode() throws {
        let json = #"{"commandLineAppend":"--a","reason":"r"}"#
        let settings = try JSONDecoder().decode(ProgramSettings.self, from: Data(json.utf8))
        #expect(settings.commandLineAppend == "--a")
        #expect(settings.usesWineGraphics == nil)
    }
}
