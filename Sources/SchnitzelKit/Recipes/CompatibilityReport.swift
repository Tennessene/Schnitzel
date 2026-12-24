//
//  CompatibilityReport.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import IOKit

/// Turns a game that works in a Pfanne into a preset others can use: a file like those in
/// `recipes/`. Only made and shown; nothing is sent anywhere.
public struct CompatibilityReport: Sendable, Equatable {
    /// What the user says about the game.
    public struct Answers: Sendable, Equatable {
        public var rating: Recipe.Rating
        public var summary: String
        /// What else has to be done to get it running, one step per line.
        public var steps: String
        public var notes: String

        public init(rating: Recipe.Rating = .works, summary: String = "", steps: String = "", notes: String = "") {
            self.rating = rating
            self.summary = summary
            self.steps = steps
            self.notes = notes
        }
    }

    /// Where presets are collected.
    public static let submitPage = SchnitzelInfo.repositoryURL.appending(path: "issues/new")

    public let recipe: Recipe
    /// Settings left out because they name the user or a folder of theirs, for example "DXVK_LOG_PATH".
    public let omitted: [String]

    /// `graphics` is what the game draws with ("D3DMetal 3.0"); `book` holds the known presets: one for the
    /// same game keeps its id, steps and launchers.
    public init(for program: InstalledProgram, in pfanne: Pfanne, answers: Answers, graphics: String?, book: RecipeBook,
                date: Date = .now, mac: String? = Self.macName(), macOS: String? = Self.macOSVersion(),
                home: String = NSHomeDirectory(), user: String = NSUserName()) {
        let store = program.isSteamGame ? "Steam" : nil
        let known = book.recipes.first {
            $0.kind == .game && $0.store == store && $0.name.caseInsensitiveCompare(program.name) == .orderedSame
        }
        let settings = pfanne.settings
        var omitted: [String] = []
        func isPrivate(_ text: String) -> Bool {
            [home, user].contains { !$0.isEmpty && text.localizedCaseInsensitiveContains($0) }
        }

        var programs: [String: ProgramSettings]?
        if let file = program.executable?.lastPathComponent {
            var own = settings.ownSettings(of: file)
            // The HUD is for looking at a game, not for playing it.
            own.metalHud = nil
            own.reason = nil
            for (name, value) in own.environment ?? [:] where isPrivate(value) || !ProgramEnvironment.isAllowed(name) {
                own.environment?[name] = nil
                omitted.append(name)
            }
            if own.environment?.isEmpty == true { own.environment = nil }
            if let options = own.commandLineAppend, isPrivate(options) {
                own.commandLineAppend = nil
                omitted.append("command line options")
            }
            if own != ProgramSettings() { programs = [ProgramSettings.key(for: file): own] }
        }

        // The preset the Pfanne was made from may be the launcher the game needs.
        let base = settings.preset.flatMap(book.recipe)
        let launchers = program.isSteamGame ? ["steam"] : base?.kind == .launcher ? [base!.id] : []
        let name = program.name
        let steps = known?.steps ?? (program.isSteamGame
            ? ["Sign in to Steam and install \(name).", "Start it from Steam or the sidebar."]
            : ["Install \(name) in this \(SchnitzelInfo.pfanneSingular).", "Start it from the sidebar."])
        let summary = answers.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only with the same rating: "Not tested yet" would be wrong next to "Works".
        let usual = known?.rating == answers.rating ? known?.summary : nil
        recipe = Recipe(
            formatVersion: Recipe.currentFormatVersion,
            id: known?.id ?? Self.id(for: program), name: name, kind: .game, store: store, rating: answers.rating,
            summary: summary.isEmpty ? usual ?? "\(answers.rating.pretty())." : summary,
            settings: Recipe.Settings(
                windowsVersion: settings.wine.windowsVersion, graphics: settings.graphics.layer,
                sync: settings.wine.enhancedSync, highResolutionMode: settings.wine.highResolutionMode,
                dlss: settings.metal.dlssEnabled, forceVSync: settings.metal.forceVSync, halfVSync: settings.metal.vSync == .half ? true : nil, programs: programs),
            installs: known?.installs.filter { book.recipe($0) != nil } ?? launchers.filter { book.recipe($0) != nil },
            installer: nil, dependencies: Self.extras(in: pfanne),
            steps: steps + Self.lines(answers.steps), notes: (known?.notes ?? []) + Self.lines(answers.notes),
            tested: Recipe.Tested(date: Self.day(date), engine: settings.pins.engine, graphics: graphics, mac: mac, macOS: macOS))
        self.omitted = omitted.sorted()
    }

    public var fileName: String { recipe.id + ".json" }

    /// The preset file's text.
    public var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(recipe)).map { String(decoding: $0, as: UTF8.self) + "\n" } ?? ""
    }

    /// The Winetricks verbs installed in the Pfanne, in order, from Winetricks' own list.
    static func extras(in pfanne: Pfanne) -> [String] {
        let text = (try? String(contentsOf: pfanne.prefixURL.appending(path: "winetricks.log"), encoding: .utf8)) ?? ""
        return lines(text).reduce(into: []) { verbs, line in
            let isVerb = line.range(of: "^[a-z0-9_]+(=[a-z0-9_]+)?$", options: .regularExpression) != nil
            if isVerb, !verbs.contains(line) { verbs.append(line) }
        }
    }

    /// "Halo: Reach" from Steam → "halo-reach-steam".
    static func id(for program: InstalledProgram) -> String {
        let latin = program.name.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false)
        let words = (latin ?? program.name).lowercased().filter { $0 != "'" && $0 != "’" }
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        guard !words.isEmpty else {
            if case .steam(let appID, _) = program.launch { return "steam-\(appID)" }
            return "game"
        }
        return (words + (program.isSteamGame ? ["steam"] : [])).joined(separator: "-")
    }

    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func day(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "MacBook Air (13-inch, M5)": the model, not the name its owner gave it.
    public static func macName() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        let value = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        return (value as? Data).map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    public static func macOSVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "")
    }
}
