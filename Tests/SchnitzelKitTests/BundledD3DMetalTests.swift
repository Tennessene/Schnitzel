//
//  BundledD3DMetalTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct BundledD3DMetalTests {
    /// An app's Resources folder with these D3DMetal versions.
    func resources(_ scratch: Scratch, _ versions: [String], license: Bool = true) throws -> URL {
        var files = ["LICENSE": "gpl"]
        for version in versions {
            let root = "D3DMetal/\(version)"
            files["\(root)/redist/lib/external/D3DMetal.framework/D3DMetal"] = "apple \(version)"
            files["\(root)/redist/lib/external/D3DMetal.framework/Resources/Info.plist"] = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>\(version)</string></dict></plist>
            """
            files["\(root)/redist/lib/wine/x86_64-windows/d3d11.dll"] = "apple d3d11"
            if license { files["\(root)/License.rtf"] = "Apple's terms" }
        }
        return try scratch.tree("Resources-\(UUID().uuidString)", files)
    }

    @Test func findsTheTestedVersionAndOnlyWithItsLicense() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        #expect(BundledD3DMetal.find(inResources: try resources(scratch, ["3.0", "4.0"]))?.version == "3.0")
        #expect(BundledD3DMetal.find(inResources: try resources(scratch, ["4.0", "10.0"]))?.version == "10.0")
        #expect(BundledD3DMetal.find(inResources: try resources(scratch, ["3.0"], license: false)) == nil)
        #expect(BundledD3DMetal.find(inResources: try resources(scratch, [])) == nil)
        #expect(BundledD3DMetal.find(inResources: nil) == nil)
    }

    @Test func installsOnceAndLeavesAnImportedCopyAlone() async throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let bundled = try #require(BundledD3DMetal.find(inResources: try resources(scratch, ["3.0"])))
        let store = ComponentStore(root: scratch.url.appending(path: "Components"))
        #expect(!bundled.isInstalled(in: store))
        let installed = try await bundled.install(in: store)
        #expect(installed.version == "gptk-3.0" && bundled.isInstalled(in: store))
        #expect(scratch.contents(installed.root.appending(path: "external/D3DMetal.framework/D3DMetal")) == "apple 3.0")
        #expect(store.defaultPins(engine: "E").d3dMetal == "gptk-3.0")

        // The user's own import of the same version, for example GTA V's, stays as it is.
        let other = ComponentStore(root: scratch.url.appending(path: "Other"))
        let imported = try await D3DMetalImport.importD3DMetal(from: bundled.folder, store: other)
        let again = try await bundled.install(in: other)
        #expect(again.manifest.source == imported.manifest.source)
        #expect(other.installed(.d3dMetal).count == 1)
    }

    @Test func newPfannenKeepTheTestedVersion() {
        func component(_ version: String) -> InstalledComponent {
            InstalledComponent(manifest: ComponentManifest(kind: .d3dMetal, version: version, source: "test"),
                               folder: URL(filePath: "/nonexistent/\(version)"))
        }
        #expect(PfanneDefaults.preferred(.d3dMetal, among: [component("gptk-4.0"), component("gptk-3.0")])?.version == "gptk-3.0")
        #expect(PfanneDefaults.preferred(.d3dMetal, among: [component("gptk-4.0")])?.version == "gptk-4.0")
    }

    @Test func remembersTheAnswerUntilAppleChangesTheLicense() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let bundled = try #require(BundledD3DMetal.find(inResources: try resources(scratch, ["3.0"])))
        let folder = scratch.url.appending(path: "Support")
        #expect(bundled.choice(in: folder) == nil)
        try bundled.saveChoice(false, in: folder)
        #expect(bundled.choice(in: folder) == false)
        try bundled.saveChoice(true, in: folder)
        #expect(bundled.choice(in: folder) == true)
        try Data("New terms".utf8).write(to: bundled.license)
        #expect(bundled.choice(in: folder) == nil)
    }
}
