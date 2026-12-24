//
//  ComponentUpdatesTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct ComponentUpdatesTests {
    func available(_ kind: ComponentKind, _ version: String, tag: String, prerelease: Bool = false, recommended: Bool = true) -> AvailableComponent {
        AvailableComponent(
            source: ComponentSourceID(id: ComponentSource.defaultSourceIDs[kind]!), kind: kind, version: version, assetName: version + ".tar.xz",
            downloadURL: URL(string: "https://example.com/\(version)")!, size: 1, sha256: nil, published: .now, releaseTag: tag,
            isRecommended: recommended, isPrerelease: prerelease)
    }

    func installed(_ kind: ComponentKind, _ versions: String...) -> [InstalledComponent] {
        versions.map { InstalledComponent(manifest: ComponentManifest(kind: kind, version: $0, source: "test", sourceID: ComponentSource.defaultSourceIDs[kind]),
                                          folder: URL(filePath: "/\($0)")) }
    }

    var targets: [ComponentKind: AvailableComponent] {
        ComponentUpdates.targets(in: [
            available(.engine, "schnitzel-engine-26.3.0-11", tag: "engine-26.3.0-11"),
            available(.engine, "schnitzel-engine-26.3.0-12", tag: "engine-26.3.0-12", prerelease: true),
            available(.dxvk, "schnitzel-dxvk-26.3.0-11", tag: "engine-26.3.0-11"),
            available(.dxmt, "dxmt-v0.81", tag: "v0.81", recommended: false),
            available(.dxmt, "dxmt-v0.80", tag: "v0.80")
        ])
    }

    func updates(_ installed: [InstalledComponent]) -> [ComponentUpdate] {
        ComponentUpdates.updates(to: targets) { kind in installed.filter { $0.kind == kind } }
    }

    @Test func offersTheEngineAndItsDXVKTogether() {
        let found = updates(installed(.engine, "schnitzel-engine-26.3.0-7", "schnitzel-engine-26.3.0-9") + installed(.dxvk, "schnitzel-dxvk-26.3.0-9"))
        #expect(found.map { $0.components.map(\.version) } == [["schnitzel-engine-26.3.0-11", "schnitzel-dxvk-26.3.0-11"]])
        #expect(found.first?.current == "schnitzel-engine-26.3.0-9")
        #expect(found.first?.components[0].releasePage?.absoluteString == "https://github.com/Tennessene/Schnitzel/releases/tag/engine-26.3.0-11")
    }

    @Test func offersNothingOlderAndNothingTheUserDoesntHave() {
        // Up to date; a newer draft installed from a file; a newer DXMT chosen by hand.
        #expect(updates(installed(.engine, "schnitzel-engine-26.3.0-11")).isEmpty)
        #expect(updates(installed(.engine, "schnitzel-engine-26.3.0-12")).isEmpty)
        #expect(updates(installed(.dxmt, "dxmt-v0.81")).isEmpty)
        #expect(updates([]).isEmpty)
        // Only an engine from elsewhere: Schnitzel's own is worth offering.
        let other = updates(installed(.engine, "winehq-devel-10.0"))
        #expect(other.map { $0.components.map(\.version) } == [["schnitzel-engine-26.3.0-11"]] && other[0].current == nil)
    }

    @Test func updatesOnlyWhatAPfanneReallyUses() {
        let pins = ComponentPins(engine: "schnitzel-engine-26.3.0-9", dxvk: "schnitzel-dxvk-26.3.0-9", dxmt: "mullion-v0.5.1", d3dMetal: "gptk-3.0")
        let new = ComponentUpdates.pins(updating: pins, to: targets)
        #expect(new == ComponentPins(engine: "schnitzel-engine-26.3.0-11", dxvk: "schnitzel-dxvk-26.3.0-11", dxmt: "mullion-v0.5.1", d3dMetal: "gptk-3.0"))
        #expect(ComponentUpdates.pins(updating: new!, to: targets) == nil)
        #expect(ComponentUpdates.pins(updating: ComponentPins(engine: "schnitzel-engine-26.3.0-11"), to: targets) == nil)

        var settings = PfanneSettings(name: "P")
        settings.skippedUpdate = new
        #expect(settings.skips(new!))
        #expect(!settings.skips(ComponentPins(engine: "schnitzel-engine-26.3.0-12")))
    }

    @Test func findsVersionsNobodyNeeds() {
        var first = PfanneSettings(name: "A"), second = PfanneSettings(name: "B")
        first.pins = ComponentPins(engine: "schnitzel-engine-26.3.0-9")
        first.changePins { $0.engine = "schnitzel-engine-26.3.0-10" }
        second.pins = ComponentPins(engine: "schnitzel-engine-26.3.0-4")
        // The store's order: newest first. The newest is what new Pfannen use.
        let all = installed(.engine, "schnitzel-engine-26.3.0-11", "schnitzel-engine-26.3.0-10", "schnitzel-engine-26.3.0-9",
                            "schnitzel-engine-26.3.0-7", "schnitzel-engine-26.3.0-4") + installed(.d3dMetal, "gptk-4.0", "gptk-3.0")
        #expect(ComponentUpdates.unused(installed: all, pfannen: [first, second]).map(\.version) == ["schnitzel-engine-26.3.0-7"])
    }

    @Test func recommendsAFinishedReleaseOverANewerTestBuild() {
        let list = [available(.engine, "schnitzel-engine-26.3.0-12", tag: "b", prerelease: true, recommended: false),
                    available(.engine, "schnitzel-engine-26.3.0-11", tag: "a", recommended: false)]
        #expect(ReleaseCatalog.order(list, isDefaultSource: true).filter(\.isRecommended).map(\.version) == ["schnitzel-engine-26.3.0-11"])
        #expect(ReleaseCatalog.order([list[0]], isDefaultSource: true)[0].isRecommended)
        #expect(ComponentUpdates.shortName("schnitzel-engine-26.3.0-11") == "26.3.0-11" && ComponentUpdates.shortName("odd") == "odd")
    }

    @Test func versionsHaveReadableNames() {
        #expect(ComponentUpdates.title("schnitzel-engine-26.3.0-12", kind: .engine) == "Schnitzel Engine 26.3.0-12")
        #expect(ComponentUpdates.title("schnitzel-dxvk-26.3.0-12", kind: .dxvk) == "Schnitzel DXVK 26.3.0-12")
        // Both are installed as DXMT, so the name has to tell them apart.
        #expect(ComponentUpdates.title("dxmt-v0.80", kind: .dxmt) == "DXMT v0.80")
        #expect(ComponentUpdates.title("mullion-v0.5.1", kind: .dxmt) == "Mullion v0.5.1")
        #expect(ComponentUpdates.title("gptk-4.0b4", kind: .d3dMetal) == "D3DMetal 4.0b4")
        #expect(ComponentUpdates.title("sikarugir-engine-WS12WineSikarugir10.0_8", kind: .engine) == "sikarugir-engine-WS12WineSikarugir10.0_8")
    }
}
