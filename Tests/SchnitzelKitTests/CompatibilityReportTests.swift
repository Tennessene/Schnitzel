//
//  CompatibilityReportTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct CompatibilityReportTests {
    let book = RecipeBook.load(from: RecipeTests.folder).book

    func game(_ name: String, steam: Bool = true, file: String = "Game.exe") -> InstalledProgram {
        let url = URL(filePath: "/Users/someone/P/drive_c/\(file)")
        return InstalledProgram(id: name, name: name, launch: steam ? .steam(appID: 12, steam: url) : .file(url),
                                executable: url, isLauncher: false)
    }

    func report(_ program: InstalledProgram, _ pfanne: Pfanne, _ answers: CompatibilityReport.Answers = .init()) -> CompatibilityReport {
        CompatibilityReport(for: program, in: pfanne, answers: answers, graphics: "DXMT 0.81", book: book,
                            date: Date(timeIntervalSince1970: 1_798_100_000), mac: "MacBook Air (13-inch, M5)", macOS: "27.2",
                            home: "/Users/someone", user: "someone")
    }

    @Test func whatWorksHereComesBackFromTheFile() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        var pfanne = Pfanne(url: scratch.url.appending(path: "P"), settings: PfanneSettings(name: "Private name"))
        pfanne.settings.wine.windowsVersion = .win7
        pfanne.settings.metal.forceVSync = true
        pfanne.settings.metal.metalHud = true
        pfanne.settings.pins.engine = "schnitzel-engine-26.3.0-14"
        pfanne.settings.setGraphicsChoice(.dxvk, for: "Game.exe")
        pfanne.settings.changeSettings(of: "game.exe") { $0.dlss = true; $0.metalHud = true; $0.environment = ["A": "1", "LOG": "/Users/someone/x"] }
        pfanne.settings.changeSettings(of: "other.exe") { $0.dlss = true }
        try FileManager.default.createDirectory(at: pfanne.prefixURL, withIntermediateDirectories: true)
        try "vcrun2022\ncorefonts\nvcrun2022\n/Users/someone/odd\n".write(
            to: pfanne.prefixURL.appending(path: "winetricks.log"), atomically: true, encoding: .utf8)

        let report = report(game("Some Game: Émile's 2nd"), pfanne, .init(rating: .worksWithExtraSteps, summary: " Fine. ", steps: "One\n\n Two ", notes: "Note"))
        let recipe = try RecipeBook.decode(Data(report.text.utf8))
        #expect(recipe == report.recipe && book.problems(with: recipe).isEmpty)
        #expect(recipe.id == "some-game-emiles-2nd-steam" && report.fileName == "some-game-emiles-2nd-steam.json")
        #expect(recipe.installs == ["steam"] && recipe.dependencies == ["vcrun2022", "corefonts"])
        #expect(recipe.summary == "Fine." && recipe.steps.suffix(2) == ["One", "Two"] && recipe.notes == ["Note"])
        #expect(recipe.tested.engine == "schnitzel-engine-26.3.0-14" && recipe.tested.graphics == "DXMT 0.81" && recipe.tested.macOS == "27.2")
        #expect(recipe.tested.date?.hasPrefix("2026-12-2") == true)
        // Only this game's settings; nothing about whoever made it.
        #expect(recipe.settings.programs == ["game.exe": ProgramSettings(usesDXVK: true, dlss: true, environment: ["A": "1"])])
        #expect(report.omitted == ["LOG"])
        #expect(!report.text.contains("someone") && !report.text.contains("Private name"))

        var new = PfanneSettings(name: "New")
        recipe.apply(to: &new)
        #expect(new.wine.windowsVersion == .win7 && new.metal.forceVSync && !new.metal.metalHud)
        #expect(new.graphicsChoice(for: "GAME.exe") == .dxvk && new.ownSettings(of: "game.exe").dlss == true)
    }

    @Test func aKnownGameKeepsItsPresetsIdAndSteps() throws {
        let known = try #require(book.recipe("gta-v-legacy-steam"))
        let pfanne = Pfanne(url: URL(filePath: "/nowhere"), settings: PfanneSettings(name: "P"))
        let recipe = report(game("Grand Theft Auto V Legacy"), pfanne, .init(rating: known.rating, steps: "More")).recipe
        #expect(recipe.id == known.id && recipe.installs == known.installs && recipe.steps == known.steps + ["More"])
        #expect(recipe.summary == known.summary && recipe.notes == known.notes && recipe.settings.programs == nil)
        #expect(report(game("Grand Theft Auto V Legacy"), pfanne, .init(rating: .doesntWork)).recipe.summary == "Doesn't work.")
    }

    @Test func gamesWithoutSteamOrLatinNames() {
        var pfanne = Pfanne(url: URL(filePath: "/nowhere"), settings: PfanneSettings(name: "P"))
        #expect(report(game("Old Game", steam: false), pfanne).recipe.installs.isEmpty)
        pfanne.settings.preset = "rockstar-games-launcher"
        let recipe = report(game("Old Game", steam: false), pfanne).recipe
        #expect(recipe.installs == ["rockstar-games-launcher"] && recipe.id == "old-game" && recipe.store == nil)
        #expect(report(game("!!!"), pfanne).recipe.id == "steam-12")
        #expect(book.problems(with: report(game("塊魂"), pfanne).recipe).isEmpty)
    }

    @Test func presetsCantSetWhatThePfanneNeeds() {
        let pfanne = Pfanne(url: URL(filePath: "/nowhere"), settings: PfanneSettings(name: "P"))
        var recipe = report(game("Game"), pfanne).recipe
        recipe.settings.programs = ["game.exe": ProgramSettings(environment: ["WINEPREFIX": "/"])]
        #expect(!book.problems(with: recipe).isEmpty)
        recipe.settings.programs = [#"C:\game.exe"#: ProgramSettings(dlss: true)]
        #expect(!book.problems(with: recipe).isEmpty)
    }
}
