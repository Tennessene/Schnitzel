//
//  RecipeTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct RecipeTests {
    /// The repository's own `recipes/` folder.
    static let folder = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "recipes")

    func recipe(_ id: String = "game", kind: Recipe.Kind = .game, graphics: GraphicsLayer? = nil,
                installs: [String] = [], installer: Recipe.Installer? = nil,
                rating: Recipe.Rating = .notTested, date: String? = nil) -> Recipe {
        Recipe(formatVersion: 1, id: id, name: id, kind: kind, store: nil, rating: rating, summary: "",
               settings: Recipe.Settings(graphics: graphics), installs: installs, installer: installer,
               dependencies: [], steps: [], notes: [], tested: Recipe.Tested(date: date))
    }

    func installer(_ path: String = "C:\\Launcher\\launcher.exe") -> Recipe.Installer {
        Recipe.Installer(url: URL(string: "https://example.com/setup.exe")!, arguments: [], installs: path,
                         waitWhileRunning: [], startAfterInstall: true)
    }

    @Test func everyPresetInTheRepositoryIsValid() {
        let (book, skipped) = RecipeBook.load(from: Self.folder)
        #expect(skipped.isEmpty, "\(skipped)")
        #expect(Set(book.recipes.map(\.id)) == ["steam", "rockstar-games-launcher", "gta-v-legacy-steam", "halo-mcc-steam"])
    }

    @Test func gtaVInstallsRockstarThenSteamWithD3DMetal() throws {
        let book = RecipeBook.load(from: Self.folder).book
        let gta = try #require(book.recipe("gta-v-legacy-steam"))
        #expect(book.installers(for: gta).map(\.recipe.id) == ["rockstar-games-launcher", "steam"])
        #expect(gta.needsD3DMetal)
        var settings = PfanneSettings(name: "GTA V")
        gta.apply(to: &settings)
        #expect(settings.graphics.layer == .d3dMetal)
        #expect(settings.wine.windowsVersion == .win10)
        #expect(settings.wine.enhancedSync == .msync)
        #expect(settings.wine.highResolutionMode)
        #expect(!settings.metal.dlssEnabled)
        // Not in the preset: stays as in a new Pfanne.
        #expect(!settings.metal.forceVSync)
        // Games first, then launchers.
        #expect(book.sorted.first?.kind == .game && book.sorted.last?.kind == .launcher)
    }

    @Test func launchersInstallThemselves() throws {
        let book = RecipeBook.load(from: Self.folder).book
        let steam = try #require(book.recipe("steam"))
        #expect(book.installers(for: steam).map(\.recipe.id) == ["steam"])
        #expect(steam.installer?.arguments == ["/S"])
    }

    @Test func findsWhatsWrong() {
        let launcher = recipe("launcher", kind: .launcher, installer: installer())
        let rockstar = recipe("rockstar-games-launcher", kind: .launcher, installer: installer())
        let book = RecipeBook(recipes: [launcher, rockstar])
        #expect(book.problems(with: launcher).isEmpty)
        #expect(!book.problems(with: recipe("Bad ID")).isEmpty)
        #expect(!book.problems(with: recipe("l", kind: .launcher)).isEmpty) // no installer
        #expect(!book.problems(with: recipe(installer: installer())).isEmpty) // a game with an installer
        #expect(!book.problems(with: recipe("l", kind: .launcher, installer: installer("D:\\x.exe"))).isEmpty)
        #expect(!book.problems(with: recipe(installs: ["missing"])).isEmpty)
        #expect(!book.problems(with: recipe(graphics: .dxmt, installs: ["rockstar-games-launcher"])).isEmpty)
        #expect(book.problems(with: recipe(graphics: .dxmt, installs: ["launcher"])).isEmpty)
        #expect(!book.problems(with: recipe(rating: .works)).isEmpty) // rated without a test date
        #expect(book.problems(with: recipe(rating: .works, date: "2026-12-18")).isEmpty)
        #expect(!book.problems(with: recipe(rating: .works, date: "18.12.2026")).isEmpty)
    }

    @Test func skipsBadFilesAndTheGamesThatNeedThem() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "recipes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let encoder = JSONEncoder()
        func write(_ recipe: Recipe, as name: String? = nil) throws {
            try encoder.encode(recipe).write(to: folder.appending(path: name ?? recipe.id + ".json"))
        }
        try write(recipe("good"))
        try write(recipe("broken-launcher", kind: .launcher)) // no installer
        try write(recipe("needs-broken", installs: ["broken-launcher"]))
        try write(recipe("other-id"), as: "renamed.json")
        try Data(#"{"formatVersion": 2, "id": "future"}"#.utf8).write(to: folder.appending(path: "future.json"))
        try Data("not json".utf8).write(to: folder.appending(path: "garbage.json"))
        try Data("ignored".utf8).write(to: folder.appending(path: "README.md"))

        let (book, skipped) = RecipeBook.load(from: folder)
        #expect(book.recipes.map(\.id) == ["good"])
        #expect(skipped.count == 5)
        #expect(skipped.contains { $0.hasPrefix("future.json") && $0.contains("format 2") })
        #expect(skipped.contains { $0.hasPrefix("needs-broken.json") })
    }
}

@Suite struct PresetInstallTests {
    @Test func doneWhenTheProgramExistsAndTheInstallerHasExited() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "preset-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let pfanne = Pfanne(url: root, settings: PfanneSettings(name: "Test"))
        let installer = Recipe.Installer(
            url: URL(string: "https://example.com/installer/Rockstar-Games-Launcher.exe")!, arguments: [],
            installs: "C:\\Program Files\\Rockstar Games\\Launcher\\Launcher.exe",
            waitWhileRunning: ["vc_redist"], startAfterInstall: true)
        #expect(PresetInstall.fileName(of: installer) == "Rockstar-Games-Launcher.exe")
        #expect(!PresetInstall.isDone(installer, in: pfanne, processes: [])) // nothing installed yet

        let launcher = pfanne.driveC.appending(path: "Program Files/Rockstar Games/Launcher/Launcher.exe")
        try FileManager.default.createDirectory(at: launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: launcher)
        #expect(!PresetInstall.isDone(installer, in: pfanne, processes: ["Z:\\Users\\me\\Library\\Caches\\Schnitzel\\Installers\\Rockstar-Games-Launcher.exe"]))
        #expect(!PresetInstall.isDone(installer, in: pfanne, processes: ["C:\\users\\me\\Temp\\VC_redist.x64.exe"]))
        // The installed launcher itself may already run.
        #expect(PresetInstall.isDone(installer, in: pfanne, processes: ["C:\\Program Files\\Rockstar Games\\Launcher\\Launcher.exe", "C:\\windows\\system32\\services.exe"]))
    }
}
