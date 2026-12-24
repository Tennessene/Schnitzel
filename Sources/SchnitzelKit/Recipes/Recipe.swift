//
//  Recipe.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation

/// A preset: the tested settings for one game or launcher, and what to install for it.
/// One JSON file per preset in `recipes/` (format in `recipes/README.md`).
public struct Recipe: Codable, Equatable, Sendable, Identifiable {
    /// The format this version of Schnitzel reads. A file with a higher number is skipped.
    public static let currentFormatVersion = 1

    public var formatVersion: Int
    /// The file name without `.json`: lowercase letters, digits and dashes.
    public var id: String
    public var name: String
    public var kind: Kind
    /// Where the game comes from, for example "Steam". Shown next to the name.
    public var store: String?
    public var rating: Rating
    /// One or two sentences for the list.
    public var summary: String
    public var settings: Settings
    /// Launcher presets to install first, in this order (their `id`s).
    public var installs: [String]
    /// The launcher's own installer; only for launcher presets.
    public var installer: Installer?
    /// Winetricks verbs, installed before the launchers, in order.
    public var dependencies: [String]
    /// What the user does after Schnitzel is done, in order.
    public var steps: [String]
    /// Things worth knowing: limits, workarounds.
    public var notes: [String]
    public var tested: Tested

    public enum Kind: String, Codable, Sendable {
        case game, launcher
    }

    /// Plain labels (docs/findings.md, Phase 4: Install).
    public enum Rating: String, Codable, Sendable, CaseIterable {
        case works, worksWithExtraSteps, doesntWork, notTested

        public func pretty() -> String {
            switch self {
            case .works: return "Works"
            case .worksWithExtraSteps: return "Works with extra steps"
            case .doesntWork: return "Doesn't work"
            case .notTested: return "Not tested yet"
            }
        }
    }

    /// The Pfanne settings the preset sets. Anything left out keeps the default of a new Pfanne.
    public struct Settings: Codable, Equatable, Sendable {
        public var windowsVersion: WinVersion?
        public var graphics: GraphicsLayer?
        public var sync: EnhancedSync?
        public var highResolutionMode: Bool?
        public var dlss: Bool?
        public var forceVSync: Bool?
        /// With `forceVSync`: at half the display's refresh rate.
        public var halfVSync: Bool?
        public var metalHud: Bool?
        /// Settings for single programs, by file name (`game.exe`), as in `PfanneSettings.programs`.
        public var programs: [String: ProgramSettings]?
    }

    /// A launcher's installer, downloaded from its maker each time (they replace the file
    /// without changing its name, so it can't be pinned by checksum).
    public struct Installer: Codable, Equatable, Sendable {
        public var url: URL
        public var arguments: [String]
        /// The program the install leaves behind, as a Windows path (`C:\…`). The install
        /// counts as done when it exists and nothing in `waitWhileRunning` runs any more.
        public var installs: String
        /// Parts of process names that still belong to the install, besides the installer
        /// itself: some installers exit at once and go on in other processes.
        public var waitWhileRunning: [String]
        /// Start the installed program afterwards (a silent install may not start it).
        public var startAfterInstall: Bool
    }

    public struct Tested: Codable, Equatable, Sendable {
        /// `YYYY-MM-DD`; nil if nobody has tested it yet.
        public var date: String?
        public var engine: String?
        public var graphics: String?
        public var mac: String?
        public var macOS: String?
    }

    /// Writes the preset's settings over a new Pfanne's.
    public func apply(to settings: inout PfanneSettings) {
        if let value = self.settings.windowsVersion { settings.wine.windowsVersion = value }
        if let value = self.settings.graphics { settings.graphics.layer = value }
        if let value = self.settings.sync { settings.wine.enhancedSync = value }
        if let value = self.settings.highResolutionMode { settings.wine.highResolutionMode = value }
        if let value = self.settings.dlss { settings.metal.dlssEnabled = value }
        if let value = self.settings.forceVSync { settings.metal.forceVSync = value }
        if let value = self.settings.halfVSync { settings.metal.halfVSync = value }
        if let value = self.settings.metalHud { settings.metal.metalHud = value }
        for (program, own) in self.settings.programs ?? [:] {
            settings.changeSettings(of: program) { $0 = own.filled(from: $0) }
        }
    }
}

/// All presets, read from a folder of JSON files.
public struct RecipeBook: Sendable, Equatable {
    public let recipes: [Recipe]

    public init(recipes: [Recipe]) {
        self.recipes = recipes
    }

    /// Reads every `*.json` in `folder`. A file that can't be read, has a newer format or
    /// doesn't pass `problems` is skipped and named in `skipped`, so one bad file never
    /// hides the others.
    public static func load(from folder: URL) -> (book: RecipeBook, skipped: [String]) {
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var recipes: [Recipe] = [], skipped: [String] = []
        for file in files {
            do {
                let recipe = try decode(Data(contentsOf: file))
                guard recipe.id + ".json" == file.lastPathComponent else {
                    skipped.append("\(file.lastPathComponent): its id is \(recipe.id)")
                    continue
                }
                recipes.append(recipe)
            } catch {
                skipped.append("\(file.lastPathComponent): \(error.localizedDescription)")
            }
        }
        // Checks that need all files: launchers a preset installs must exist.
        let all = RecipeBook(recipes: recipes)
        var bad = Set<String>()
        for recipe in recipes {
            let problems = all.problems(with: recipe)
            if !problems.isEmpty {
                bad.insert(recipe.id)
                skipped.append("\(recipe.id).json: \(problems.joined(separator: "; "))")
            }
        }
        // A game whose launcher was skipped can't be installed either.
        for recipe in recipes where !bad.contains(recipe.id) {
            if let launcher = recipe.installs.first(where: bad.contains) {
                bad.insert(recipe.id)
                skipped.append("\(recipe.id).json: installs \(launcher), which was skipped")
            }
        }
        return (RecipeBook(recipes: recipes.filter { !bad.contains($0.id) }), skipped)
    }

    public static func decode(_ data: Data) throws -> Recipe {
        // Only the format version first, so a newer file says so instead of failing on a field.
        struct Header: Decodable { let formatVersion: Int }
        let version = try JSONDecoder().decode(Header.self, from: data).formatVersion
        guard version <= Recipe.currentFormatVersion else { throw RecipeError.newerFormat(version) }
        return try JSONDecoder().decode(Recipe.self, from: data)
    }

    public func recipe(_ id: String) -> Recipe? {
        recipes.first { $0.id == id }
    }

    /// Games first, then launchers, each by name.
    public var sorted: [Recipe] {
        recipes.sorted { ($0.kind == .launcher ? 1 : 0, $0.name) < ($1.kind == .launcher ? 1 : 0, $1.name) }
    }

    /// The installers a preset runs, in order: its launchers', then its own. Each launcher once.
    public func installers(for recipe: Recipe) -> [(recipe: Recipe, installer: Recipe.Installer)] {
        var result: [(Recipe, Recipe.Installer)] = []
        for id in recipe.installs {
            if let launcher = self.recipe(id), let installer = launcher.installer,
               !result.contains(where: { $0.0.id == id }) {
                result.append((launcher, installer))
            }
        }
        if let installer = recipe.installer, !result.contains(where: { $0.0.id == recipe.id }) {
            result.append((recipe, installer))
        }
        return result
    }

    /// What's wrong with a preset, in words for whoever wrote it. Empty if nothing.
    public func problems(with recipe: Recipe) -> [String] {
        var problems: [String] = []
        if recipe.id.isEmpty || recipe.id.contains(where: { !($0.isLowercase || $0.isNumber || $0 == "-") || !$0.isASCII }) {
            problems.append("id must be lowercase letters, digits and dashes")
        }
        if recipe.name.trimmingCharacters(in: .whitespaces).isEmpty { problems.append("name is empty") }
        switch recipe.kind {
        case .launcher where recipe.installer == nil:
            problems.append("a launcher needs an installer")
        case .game where recipe.installer != nil:
            problems.append("a game is installed through its launcher; only launchers have an installer")
        default: break
        }
        if let installer = recipe.installer {
            if installer.url.scheme != "https" { problems.append("the installer must be downloaded over https") }
            if !installer.installs.hasPrefix("C:\\") { problems.append("installs must be a C:\\ path") }
        }
        for id in recipe.installs {
            guard let launcher = self.recipe(id) else { problems.append("installs \(id), which doesn't exist"); continue }
            if launcher.kind != .launcher { problems.append("installs \(id), which isn't a launcher") }
        }
        // docs/findings.md, Phase 6: DXMT stops the Rockstar Games Launcher.
        if recipe.settings.graphics == .dxmt,
           (recipe.installs + [recipe.id]).contains(where: { self.recipe($0)?.blocksDXMT == true }) {
            problems.append("DXMT can't be used with the Rockstar Games Launcher")
        }
        for (program, own) in (recipe.settings.programs ?? [:]).sorted(by: { $0.key < $1.key }) {
            if program.isEmpty || program.contains(where: { "/\\;".contains($0) }) {
                problems.append("programs are named by file name, not \(program)")
            }
            for name in (own.environment ?? [:]).keys.sorted() where !ProgramEnvironment.isAllowed(name) {
                problems.append("\(program) can't set \(name)")
            }
        }
        if let date = recipe.tested.date, date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil {
            problems.append("tested.date must be YYYY-MM-DD")
        }
        if recipe.rating != .notTested && recipe.tested.date == nil {
            problems.append("a rating other than notTested needs tested.date")
        }
        return problems
    }
}

extension Recipe {
    /// Launchers that DXMT stops (docs/findings.md, "Rockstar Games Launcher with 26.3.0-3").
    var blocksDXMT: Bool { id == "rockstar-games-launcher" }

    /// The component a preset's graphics need before it can be installed: D3DMetal, which
    /// Schnitzel can't download for the user.
    public var needsD3DMetal: Bool { settings.graphics == .d3dMetal }
}

public enum RecipeError: Error, LocalizedError, Equatable {
    case newerFormat(Int)

    public var errorDescription: String? {
        switch self {
        case .newerFormat(let version):
            return "it uses preset format \(version); this version of Schnitzel reads up to \(Recipe.currentFormatVersion)"
        }
    }
}
