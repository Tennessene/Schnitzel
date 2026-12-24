//
//  ProgramSettings.swift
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

/// Settings for one Windows program inside a Pfanne, applied every time that program starts.
///
/// Programs are identified by their file name (`steamwebhelper.exe`), the way Wine's own
/// per-program settings (`HKCU\Software\Wine\AppDefaults\<file name>`) identify them.
/// Recipes (Phase 5) add entries for single games; `ProgramDefaults` holds the ones every
/// Pfanne needs.
public struct ProgramSettings: Codable, Equatable, Sendable {
    /// Options added to the end of the program's command line whenever it starts, even when
    /// another program starts it (Steam starting its web helper, for example). Needs an
    /// engine with Schnitzel's Wine patch 0001 (`engines/patches/wine`). An empty string
    /// turns off a built-in default.
    public var commandLineAppend: String?
    /// Run the program with Wine's own d3d DLLs (WineD3D) when the Pfanne's builtin slot holds
    /// D3DMetal or DXMT. Other programs in the Pfanne, the ones it starts included, keep the
    /// Pfanne's graphics. Needs an engine with Schnitzel's Wine patch 0002.
    public var usesWineGraphics: Bool?
    /// For generic file names such as `launcher.exe`: `usesWineGraphics` only applies when the
    /// program's Windows path ends with this (for example `Rockstar Games\Launcher\Launcher.exe`).
    public var pathEnding: String?
    /// Keep the program off DXVK: in a Pfanne whose graphics setting is DXVK it gets Wine's
    /// own d3d DLLs (WineD3D). By file name only (`pathEnding` doesn't apply), through
    /// the registry, so it works with every engine.
    public var avoidsDXVK: Bool?
    /// Run the program with DXVK (DirectX 9, 10 and 11) in a Pfanne whose graphics setting is
    /// something else, for example an older game next to ones that need D3DMetal. It then also
    /// gets Wine's own d3d DLLs for the rest, because DXVK draws through Wine's `dxgi`. By file
    /// name only (`pathEnding` doesn't apply); `avoidsDXVK` wins. `false` takes it back: a
    /// missing entry leaves what the registry already has. Needs an engine with Wine patch 0002.
    public var usesDXVK: Bool?
    /// Run the program with LegacyMetal's DLLs (DirectDraw for now) in place of Wine's own. By file
    /// name only. Which version is pinned in the Pfanne; see `WineRuntime.legacyMetalEnvironment`.
    public var usesLegacyMetal: Bool?
    /// Run the program with DXMT's DLLs (DirectX 10 and 11 straight with Metal) in a Pfanne that uses
    /// something else. By file name only; needs an engine with Wine patch 0009
    /// (`WineRuntime.dllPathEnvironment`).
    public var usesDXMT: Bool?
    /// Calculate the old floating point of 32-bit programs (x87) fast. Rosetta does it in software; how
    /// it gets faster is the engine's business (`WineRuntime.fastMathEnvironment`). By file name only.
    /// 32-bit programs have it on by themselves (`DetectedGraphics.fastMathPrograms`); `false` turns it off.
    public var fastMath: Bool?
    /// The Pfanne's switches of the same name (`PfanneMetalConfig`), for this program alone. Nil: as
    /// the Pfanne has it. By file name only; see `PfanneSettings.environmentChanges`.
    public var dlss: Bool?
    public var forceVSync: Bool?
    /// Only counts next to `forceVSync`; `vSync` is both as one choice.
    public var halfVSync: Bool?
    public var metalHud: Bool?
    /// More environment variables for this program alone; an empty value removes one. Names that
    /// `ProgramEnvironment.isAllowed` refuses are left out. By file name only.
    public var environment: [String: String]?
    /// Why the program needs this, for logs and the interface.
    public var reason: String?

    public init(commandLineAppend: String? = nil, usesWineGraphics: Bool? = nil, pathEnding: String? = nil,
                avoidsDXVK: Bool? = nil, usesDXVK: Bool? = nil, usesLegacyMetal: Bool? = nil, usesDXMT: Bool? = nil,
                fastMath: Bool? = nil, dlss: Bool? = nil, forceVSync: Bool? = nil, halfVSync: Bool? = nil, metalHud: Bool? = nil,
                environment: [String: String]? = nil, reason: String? = nil) {
        self.commandLineAppend = commandLineAppend
        self.usesWineGraphics = usesWineGraphics
        self.pathEnding = pathEnding
        self.avoidsDXVK = avoidsDXVK
        self.usesDXVK = usesDXVK
        self.usesLegacyMetal = usesLegacyMetal
        self.usesDXMT = usesDXMT
        self.fastMath = fastMath
        self.dlss = dlss
        self.forceVSync = forceVSync
        self.halfVSync = halfVSync
        self.metalHud = metalHud
        self.environment = environment
        self.reason = reason
    }

    /// Nil: as the Pfanne has it.
    public var vSync: ForcedVSync? {
        get { forceVSync.map { ForcedVSync(forceVSync: $0, halfVSync: halfVSync == true) } }
        set { (forceVSync, halfVSync) = (newValue.map { $0 != .off }, newValue == .half ? true : nil) }
    }

    /// These settings, with everything not set here taken from `other`.
    func filled(from other: ProgramSettings?) -> ProgramSettings {
        ProgramSettings(commandLineAppend: commandLineAppend ?? other?.commandLineAppend,
                        usesWineGraphics: usesWineGraphics ?? other?.usesWineGraphics,
                        pathEnding: pathEnding ?? other?.pathEnding,
                        avoidsDXVK: avoidsDXVK ?? other?.avoidsDXVK,
                        usesDXVK: usesDXVK ?? other?.usesDXVK,
                        usesLegacyMetal: usesLegacyMetal ?? other?.usesLegacyMetal,
                        usesDXMT: usesDXMT ?? other?.usesDXMT,
                        fastMath: fastMath ?? other?.fastMath,
                        dlss: dlss ?? other?.dlss,
                        forceVSync: forceVSync ?? other?.forceVSync,
                        // They belong together: "on" must not pick up someone else's "half".
                        halfVSync: forceVSync == nil ? other?.halfVSync : halfVSync,
                        metalHud: metalHud ?? other?.metalHud,
                        environment: environment.map { $0.merging(other?.environment ?? [:]) { own, _ in own } } ?? other?.environment,
                        reason: reason ?? other?.reason)
    }

    /// Normalizes a program name the way Wine compares them: file name only, lowercased.
    public static func key(for program: String) -> String {
        let name = program.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? program
        return name.lowercased()
    }
}

/// Program settings every Pfanne gets, for programs known to need them on Wine for macOS.
///
/// Each entry except `avoidsDXVK` and Social Club's options was observed in CrossOver 26.3 (November
/// 2026), which adds the same options through its closed compatibility layer; see docs/findings.md, "Program settings".
public enum ProgramDefaults {
    public static let builtIn: [String: ProgramSettings] = [
        // Steam's interface is a Chromium browser. On Wine for macOS its sandbox and its
        // separate GPU process can't show anything: the window stays invisible or black.
        // CrossOver runs it without the sandbox, with the GPU part in-process, drawing in
        // software. Checked with CrossOver 26.3 and Steam's client of November 2026.
        // It also brings its own Vulkan loader, which asks dxgi for the graphics cards. With
        // DXVK's dxgi the two call each other until the stack overflows and Steam never opens.
        "steamwebhelper.exe": ProgramSettings(
            commandLineAppend: "--no-sandbox --in-process-gpu --disable-gpu",
            avoidsDXVK: true,
            reason: "Steam's window stays invisible or black without these on Wine for macOS"),
        // Rockstar's Social Club (Rockstar Games Launcher, GTA V) is Chromium too. CrossOver
        // keeps its GPU part in-process and draws it with ANGLE's software renderer
        // (--use-gl=angle --use-angle=swiftshader). That imitates a graphics chip and redraws
        // constantly: 2.5 cores for an idle launcher, heat a running game has to share. Without
        // any GPU, Chromium's own software drawing needs about a tenth and looks the same.
        // It brings its own Vulkan loader too (see above).
        "socialclubhelper.exe": ProgramSettings(
            commandLineAppend: "--in-process-gpu --disable-gpu --disable-gpu-compositing",
            avoidsDXVK: true,
            reason: "Rockstar's launcher and Social Club overlay need these on Wine for macOS"),
        // Not DXMT either: with 0.81 its loading window stays black (December 24, 2026).
        // The Rockstar Games Launcher draws with Direct2D, which needs a Direct3D 10.1 device;
        // D3DMetal's dxgi doesn't implement that, so the launcher fails to initialize.
        // CrossOver 26.3 gives this launcher Wine's own d3d DLLs and Social Club D3DMetal's
        // (observed with lsof, November 25, 2026). The file name alone is too generic.
        "launcher.exe": ProgramSettings(
            usesWineGraphics: true, pathEnding: #"Rockstar Games\Launcher\Launcher.exe"#,
            reason: "The Rockstar Games Launcher fails to initialize with D3DMetal's DLLs")
    ]

    /// The programs that use Wine's own graphics DLLs, as patch 0002 reads them from
    /// `SCHNITZEL_WINE_GRAPHICS_PROGRAMS` (`;`-separated path endings or file names). Those that
    /// get DXVK or DXMT for themselves are among them: DXMT has no `d3d10.dll`, and D3DMetal's can't
    /// create a device. Wine searches DXMT's folder first.
    public static func wineGraphicsList(_ programs: [String: ProgramSettings], graphics: ResolvedGraphics) -> String {
        programs.keys.sorted().compactMap { key -> String? in
            guard let settings = programs[key] else { return nil }
            if usesDXVK(key, programs, graphics: graphics) { return key }
            return settings.usesWineGraphics == true || settings.usesDXMT == true ? listEntry(key, settings) : nil
        }.joined(separator: ";")
    }

    /// How Wine's lists name a program: by the end of its path if it has one, else by file name.
    /// Nil for a name the lists can't hold.
    private static func listEntry(_ key: String, _ settings: ProgramSettings) -> String? {
        let ending = settings.pathEnding?.trimmingCharacters(in: .whitespaces) ?? ""
        let entry = ending.isEmpty ? key : ending
        return isListable(entry) ? entry : nil
    }

    /// Whether `program` gets DXVK for itself, in a Pfanne that doesn't use it for everything.
    /// Never for a name patch 0002 can't match: DXVK would meet D3DMetal's `dxgi`.
    public static func usesDXVK(_ program: String, _ programs: [String: ProgramSettings],
                                graphics: ResolvedGraphics) -> Bool {
        guard let settings = programs[program] else { return false }
        return settings.usesDXVK == true && settings.avoidsDXVK != true && isListable(program)
            && graphics.installsDXVK && graphics.defaultSlot == .builtin
    }

    /// The programs that use LegacyMetal, as Wine reads them from its variable.
    public static func legacyMetalList(_ programs: [String: ProgramSettings]) -> String {
        programs.keys.sorted().filter { programs[$0]?.usesLegacyMetal == true && isListable($0) }.joined(separator: ";")
    }

    /// The programs that use DXMT for themselves, as Wine reads them from its variable.
    public static func dxmtList(_ programs: [String: ProgramSettings]) -> String {
        programs.keys.sorted().compactMap { key in
            programs[key].flatMap { $0.usesDXMT == true ? listEntry(key, $0) : nil }
        }.joined(separator: ";")
    }

    /// The programs with `fastMath`, as Wine patch 0020 reads them.
    public static func fastMathList(_ programs: [String: ProgramSettings]) -> String {
        programs.keys.sorted().filter { programs[$0]?.fastMath == true && isListable($0) }.joined(separator: ";")
    }

    static func isListable(_ entry: String) -> Bool {
        !entry.contains(";") && entry.allSatisfy(\.isASCII)
    }

    /// The built-in settings with a Pfanne's own entries laid over them (the Pfanne's win;
    /// an empty `commandLineAppend` turns a built-in one off). Keys are normalized.
    public static func effective(_ pfanne: [String: ProgramSettings]) -> [String: ProgramSettings] {
        var result = builtIn
        for (program, settings) in pfanne {
            let key = ProgramSettings.key(for: program)
            // Field by field, so changing one setting doesn't drop the others.
            result[key] = settings.filled(from: result[key])
        }
        return result
    }
}
