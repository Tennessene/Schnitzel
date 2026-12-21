//
//  WinetricksTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct WinetricksTests {
    /// The copy the app ships.
    static let script = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources/winetricks/winetricks")

    @Test func readsThePinnedScript() throws {
        let text = try String(contentsOf: Self.script, encoding: .utf8)
        #expect(Winetricks.version(ofScript: text) == "20260125")
        let verbs = Winetricks.verbs(inScript: text)
        // Counted from the script's w_metadata lines: 323 dlls, 42 fonts, 118 settings.
        #expect(verbs.filter { $0.category == .dlls }.count == 323)
        #expect(verbs.filter { $0.category == .fonts }.count == 42)
        #expect(verbs.filter { $0.category == .settings }.count == 118)
        let vcrun = try #require(verbs.first { $0.name == "vcrun2022" })
        #expect(vcrun.title.hasPrefix("Visual C++ 2015-2022 libraries"))
        #expect(vcrun.publisher == "Microsoft" && vcrun.year == "2022")
        #expect(verbs.contains { $0.name == "corefonts" && $0.category == .fonts })
        #expect(Set(verbs.map(\.name)).count == verbs.count)
    }

    @Test func parsesFieldsOnContinuationLines() {
        let text = """
        w_metadata example dlls \\
            title="An example (with = sign)" \\
            publisher="Someone" \\
            media="download"

        w_metadata someapp apps \\
            title="An app"
        """
        let verbs = Winetricks.verbs(inScript: text)
        #expect(verbs == [Winetricks.Verb(name: "example", category: .dlls, title: "An example (with = sign)",
                                          publisher: "Someone", year: nil)])
    }

    @Test func onlySafeVerbsReachTheShell() {
        #expect(Winetricks.isSafeVerb("vcrun2022"))
        #expect(Winetricks.isSafeVerb("renderer=vulkan"))
        #expect(Winetricks.isSafeVerb("dotnet48"))
        #expect(!Winetricks.isSafeVerb("--force"))
        #expect(!Winetricks.isSafeVerb("a;rm"))
        #expect(!Winetricks.isSafeVerb("$(x)"))
        #expect(!Winetricks.isSafeVerb(""))
    }
}
