//
//  ProgramEnvironment.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel.
//
//  Schnitzel is free software: you can redistribute it and/or modify it under the terms
//  of the GNU General Public License as published by the Free Software Foundation,
//  either version 3 of the License, or (at your option) any later version.
//
//  Schnitzel is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with Schnitzel.
//  If not, see https://www.gnu.org/licenses/.
//

import Foundation

/// Environment variables for single programs (`ProgramSettings.dlss` and so on, `.environment`).
///
/// A program inherits its variables from the one that starts it, so a game Steam starts would have
/// Steam's. Wine patch 0021 sets each program's own right before it starts. With older engines they only
/// reach programs that Schnitzel starts itself, and whatever those start.
public enum ProgramEnvironment {
    /// Whether the engine reads `SCHNITZEL_ENV_1` and so on (Wine patch 0021).
    static func isRead(byEngine version: String) -> Bool {
        WineRuntime.isSchnitzelEngine(version, atLeast: "26.3.0-14")
    }

    /// What a single program may not change: what every program in a Pfanne has to agree on (the prefix, the
    /// sync method, Wine's folders), and what Schnitzel's other settings are for.
    static let reserved: Set<String> = ["HOME", "PATH", "PWD", "TEMP", "TMP", "TMPDIR", "USER"]
    static let reservedPrefixes = ["WINE", "SCHNITZEL_", "CX_", "__CX_", "DYLD_", "XDG_", "X87_SIDECAR"]

    public static func isAllowed(_ name: String) -> Bool {
        let upper = name.uppercased()
        return name.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil
            && !reserved.contains(upper) && !reservedPrefixes.contains { upper.hasPrefix($0) }
    }

    /// Reads `NAME=value` lines, as the user types them; `NAME=` removes the variable. Empty lines are
    /// skipped. Returns the lines that can't be used as well.
    public static func parse(_ text: String) -> (variables: [String: String], refused: [String]) {
        var variables: [String: String] = [:], refused: [String] = []
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, isAllowed(parts[0]), !line.contains("\0") { variables[parts[0]] = parts[1] } else { refused.append(line) }
        }
        return (variables, refused)
    }

    public static func text(_ variables: [String: String]) -> String {
        variables.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
    }

    /// The numbered variables patch 0021 reads. Every variable some program has for itself first gets its
    /// value from `environment` for all programs; otherwise a program would pass its own on to those it
    /// starts. The numbers have no gaps: Wine stops at the first one that's missing.
    static func lists(_ changes: [String: [String: String?]], environment: [String: String]) -> [String: String] {
        let changes = changes.filter { ProgramDefaults.isListable($0.key) }
        var entries: [(variable: String, programs: [String]?)] = []
        for name in Set(changes.values.flatMap(\.keys)).sorted() {
            entries.append((entry(name, environment[name]), nil))
            // Programs with the same value share an entry.
            var programs: [String: [String]] = [:]
            for (program, variables) in changes {
                if let value = variables[name] { programs[entry(name, value), default: []].append(program) }
            }
            entries += programs.sorted { $0.key < $1.key }.map { ($0.key, $0.value.sorted()) }
        }
        return entries.enumerated().reduce(into: [:]) { result, item in
            result["SCHNITZEL_ENV_\(item.offset + 1)"] = item.element.variable
            result["SCHNITZEL_ENV_\(item.offset + 1)_PROGRAMS"] = item.element.programs?.joined(separator: ";")
        }
    }

    private static func entry(_ name: String, _ value: String?) -> String { value.map { "\(name)=\($0)" } ?? name }
}

extension PfanneSettings {
    /// What a program's own settings change in its environment, compared with the Pfanne's; nil removes a
    /// variable. `program` is a key of `effectivePrograms`.
    func environmentChanges(for program: ProgramSettings) -> [String: String?] {
        var own = self
        if let value = program.dlss { own.metal.dlssEnabled = value }
        if let value = program.forceVSync { own.metal.forceVSync = value }
        if let value = program.metalHud { own.metal.metalHud = value }
        var before: [String: String] = [:], after: [String: String] = [:]
        environmentVariables(wineEnv: &before)
        own.environmentVariables(wineEnv: &after)
        var changes: [String: String?] = [:]
        for name in Set(before.keys).union(after.keys) where before[name] != after[name] {
            changes.updateValue(after[name], forKey: name)
        }
        for (name, value) in program.environment ?? [:] where ProgramEnvironment.isAllowed(name) {
            changes.updateValue(value.isEmpty ? nil : value, forKey: name)
        }
        return changes
    }

    /// The same for every program that has any, by file name.
    var environmentChanges: [String: [String: String?]] {
        effectivePrograms.mapValues(environmentChanges(for:)).filter { !$0.value.isEmpty }
    }

    /// A program's own settings, without built-in and detected ones. `program` is a file name.
    public func ownSettings(of program: String) -> ProgramSettings {
        let key = ProgramSettings.key(for: program)
        return programs.first { ProgramSettings.key(for: $0.key) == key }?.value ?? ProgramSettings()
    }

    /// Changes them; one without any is dropped.
    public mutating func changeSettings(of program: String, _ change: (inout ProgramSettings) -> Void) {
        let key = ProgramSettings.key(for: program)
        let name = programs.keys.first { ProgramSettings.key(for: $0) == key } ?? key
        var settings = programs[name] ?? ProgramSettings()
        change(&settings)
        programs[name] = settings == ProgramSettings() ? nil : settings
    }

    /// Whether variables for single programs also reach games that Steam or another launcher starts.
    public var environmentReachesSteamGames: Bool {
        pins.engine.map(ProgramEnvironment.isRead(byEngine:)) == true
    }
}
