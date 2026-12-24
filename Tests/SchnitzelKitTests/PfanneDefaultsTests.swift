//
//  PfanneDefaultsTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct PfanneDefaultsTests {
    func component(_ kind: ComponentKind, _ version: String, source: ComponentSource?) -> InstalledComponent {
        InstalledComponent(
            manifest: ComponentManifest(kind: kind, version: version, source: "test", sourceID: source?.id),
            folder: URL(filePath: "/nonexistent/\(kind.rawValue)/\(version)"))
    }

    @Test func prefersTheDefaultSource() {
        let own = component(.engine, "schnitzel-engine-26.3.0-7", source: .schnitzelEngines)
        let other = component(.engine, "wine-11.0", source: nil)
        // Newest first, as the store lists them.
        #expect(PfanneDefaults.preferred(.engine, among: [other, own])?.version == own.version)
        // An engine from a source Schnitzel no longer has still works if it's the only one.
        #expect(PfanneDefaults.preferred(.engine, among: [other])?.version == other.version)
    }

    @Test func newPfannenKeepTheTestedDXMT() {
        let tested = component(.dxmt, "dxmt-v0.80", source: .dxmt), newer = component(.dxmt, "dxmt-v0.81", source: .dxmt)
        let mullion = component(.dxmt, "mullion-v0.5.1", source: .mullion)
        #expect(PfanneDefaults.preferred(.dxmt, among: [mullion, newer, tested])?.version == "dxmt-v0.80")
        #expect(PfanneDefaults.preferred(.dxmt, among: [mullion, newer])?.version == "dxmt-v0.81")
    }

    @Test func highResolutionOnlyOnRetinaDisplays() {
        #expect(PfanneDefaults.highResolutionMode(pixelWidth: 2940, width: 1470))
        #expect(!PfanneDefaults.highResolutionMode(pixelWidth: 1920, width: 1920))
        #expect(!PfanneDefaults.highResolutionMode(pixelWidth: 0, width: 0))
    }

    @Test func pinsTheGraphicsComponentsAndLibrariesOnlyWhenNeeded() {
        let engine = component(.engine, "schnitzel-engine-26.3.0-3", source: .schnitzelEngines)
        let installed: [ComponentKind: [InstalledComponent]] = [
            .engine: [engine],
            .dxvk: [component(.dxvk, "dxvk-1", source: .schnitzelDXVK)],
            .dxmt: [component(.dxmt, "dxmt-1", source: .dxmt)],
            .libraries: [component(.libraries, "libs-1", source: nil)]
        ]
        let pins = PfanneDefaults.pins(engine: engine.version) { installed[$0] ?? [] }
        #expect(pins == ComponentPins(engine: engine.version, dxvk: "dxvk-1", dxmt: "dxmt-1", d3dMetal: nil,
                                      libraries: "libs-1"))
        // An engine that isn't installed can't bring libraries, so it gets them.
        #expect(PfanneDefaults.needsLibraries(engine: "missing", engines: [engine]))
    }
}
