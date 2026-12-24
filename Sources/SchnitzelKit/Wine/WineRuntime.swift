//
//  WineRuntime.swift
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

/// Everything needed to run Wine for one Pfanne: the engine folder to run from (with the
/// graphics overlay applied), the resolved graphics choice and the environment.
public struct WineRuntime: Sendable {
    public let pfanne: Pfanne
    public let engine: InstalledComponent
    /// The folder holding `bin/` and `lib/`: the engine itself or an assembly.
    public let engineRoot: URL
    public let wineBinary: URL
    public let wineserverBinary: URL
    public let graphics: ResolvedGraphics
    public let dxvk: InstalledComponent?
    public let overlay: InstalledComponent?
    /// Shared libraries Wine loads at runtime (only older engines need them as a component).
    public let libraries: InstalledComponent?
    /// Set only if a program in the Pfanne uses it.
    public let legacyMetal: InstalledComponent?
    /// Set only if a program uses it for itself; `overlay` is the one for the whole Pfanne.
    public let dxmt: InstalledComponent?

    /// Resolves a Pfanne's pins against the store and builds the engine assembly if needed.
    public static func prepare(for pfanne: Pfanne, store: ComponentStore) throws -> WineRuntime {
        let pins = pfanne.settings.pins
        guard let engineVersion = pins.engine else { throw PfanneError.engineNotPinned }
        let engine = try store.require(.engine, engineVersion)
        let graphics = try ResolvedGraphics.resolve(layer: pfanne.settings.graphics.layer, pins: pins)

        var overlay: InstalledComponent?
        if let kind = graphics.provider.component, let version = pins.version(of: kind) {
            overlay = try store.require(kind, version)
        }
        let dxvk = try graphics.installsDXVK ? pins.dxvk.map { try store.require(.dxvk, $0) } : nil
        let libraries = try pins.libraries.map { try store.require(.libraries, $0) }
        let wantsLegacyMetal = !ProgramDefaults.legacyMetalList(pfanne.settings.effectivePrograms).isEmpty
        let legacyMetal = try wantsLegacyMetal ? pins.legacyMetal.map { try store.require(.legacyMetal, $0) } : nil

        let wantsDXMT = graphics.provider != .dxmt && pfanne.settings.canGiveDXMTToPrograms
            && !ProgramDefaults.dxmtList(pfanne.settings.effectivePrograms).isEmpty
        let dxmt = try wantsDXMT ? pins.dxmt.map { try store.require(.dxmt, $0) } : nil

        let root = try store.engineRoot(engine: engine, provider: graphics.provider, overlay: overlay)
        let binary = root.appending(path: engine.manifest.wineBinary ?? "bin/wine")
        return WineRuntime(
            pfanne: pfanne, engine: engine, engineRoot: root, wineBinary: binary,
            wineserverBinary: root.appending(path: "bin/wineserver"),
            graphics: graphics, dxvk: dxvk, overlay: overlay, libraries: libraries, legacyMetal: legacyMetal, dxmt: dxmt)
    }

    /// The same with the engine in another folder, for joining programs that run from there.
    func running(from root: URL) -> WineRuntime {
        let binary = root.appending(path: engine.manifest.wineBinary ?? "bin/wine")
        guard root != engineRoot, FileManager.default.isExecutableFile(atPath: binary.path) else { return self }
        return WineRuntime(
            pfanne: pfanne, engine: engine, engineRoot: root, wineBinary: binary,
            wineserverBinary: root.appending(path: "bin/wineserver"),
            graphics: graphics, dxvk: dxvk, overlay: overlay, libraries: libraries, legacyMetal: legacyMetal, dxmt: dxmt)
    }

    /// The environment for Wine processes in this Pfanne.
    ///
    /// Built from scratch rather than inherited, so the user's shell settings can't change
    /// how games run. `WINEDLLOVERRIDES` is only ever set through `extra`, and never for
    /// graphics DLLs (see `PfanneRegistry`).
    ///
    /// `launched` is the file name of the program about to start. Only engines without Wine patch 0021
    /// need it: with them, its own variables (`ProgramEnvironment`) are set here.
    public func environment(extra: [String: String] = [:], launched: String? = nil) -> [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var env: [String: String] = [
            "HOME": home,
            "USER": NSUserName(),
            "LANG": ProcessInfo.processInfo.environment["LANG"] ?? "en_US.UTF-8",
            "TMPDIR": FileManager.default.temporaryDirectory.path,
            "PATH": [engineRoot.appending(path: "bin").path, "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
                .joined(separator: ":"),
            "WINEPREFIX": pfanne.prefixURL.path,
            "WINEDEBUG": "fixme-all",
            // Where Wine looks anyway. Set because CodeWeavers' Wine only gives each program its
            // own name in the Dock ("steam" instead of "wine") when it is (CW Hack 22144: it starts
            // programs through a link with their name). CrossOver sets it too.
            "WINEDLLPATH": engineRoot.appending(path: "lib/wine").path,
            // Wine finds its own libraries relative to its binary; this covers bundled
            // extras such as MoltenVK and D3DMetal's shared library.
            "DYLD_FALLBACK_LIBRARY_PATH": ([
                engineRoot.appending(path: "lib").path,
                engineRoot.appending(path: "lib/external").path
            ] + [libraries?.root.path].compactMap { $0 } + ["/usr/lib"]).joined(separator: ":")
        ]
        if let libraries {
            env.merge(RuntimeLibraries.environment(for: libraries)) { $1 }
        }
        env.merge(graphicsEnvironment) { $1 }
        env.merge(wineGraphicsEnvironment) { $1 }
        env.merge(dllPathEnvironment()) { $1 }
        env.merge(fastMathEnvironment) { $1 }
        env.merge(gstreamerEnvironment) { $1 }
        pfanne.settings.environmentVariables(wineEnv: &env)
        env.merge(extra) { $1 }
        let changes = pfanne.settings.environmentChanges
        if ProgramEnvironment.isRead(byEngine: engine.version) {
            env.merge(ProgramEnvironment.lists(changes, environment: env)) { $1 }
        } else if let launched, let own = changes[ProgramSettings.key(for: launched)] {
            for (name, value) in own { env[name] = value }
        }
        return env
    }

    /// Variables CodeWeavers' Wine reads to work with the active graphics layer (found in
    /// the CrossOver 26.3.0 source). `CX_APPLEGPTK_LIBD3DSHARED_PATH` lets ntdll register
    /// D3DMetal's code regions with Rosetta; without it D3DMetal can misbehave.
    /// `CX_ACTIVE_GRAPHICS_BACKEND` tells win32u which layer is active.
    var graphicsEnvironment: [String: String] {
        switch graphics.provider {
        case .d3dMetal:
            return [
                "CX_APPLEGPTK_LIBD3DSHARED_PATH": engineRoot.appending(path: "lib/external/libd3dshared.dylib").path,
                "CX_ACTIVE_GRAPHICS_BACKEND": "d3dmetal"
            ]
        case .dxmt:
            return ["CX_ACTIVE_GRAPHICS_BACKEND": "dxmt"]
        case .wineD3D:
            return [:]
        }
    }

    /// Read by Schnitzel's Wine patch 0002: programs with `ProgramSettings.usesWineGraphics`
    /// load Wine's own d3d DLLs, kept in the assembly, instead of D3DMetal's or DXMT's. Empty
    /// when the Pfanne runs on WineD3D or the assembly has no such folder.
    var wineGraphicsEnvironment: [String: String] {
        guard graphics.provider != .wineD3D else { return [:] }
        let folder = engineRoot.appending(path: ComponentStore.wineGraphicsFolder)
        let programs = ProgramDefaults.wineGraphicsList(pfanne.settings.effectivePrograms, graphics: graphics)
        guard !programs.isEmpty, ComponentInspector.isDirectory(folder) else { return [:] }
        return ["SCHNITZEL_WINE_GRAPHICS_DLLPATH": folder.path, "SCHNITZEL_WINE_GRAPHICS_PROGRAMS": programs]
    }

    /// Whether the engine reads `SCHNITZEL_DLLPATH_1` and so on (Wine patch 0009).
    static func readsDLLPaths(engine version: String) -> Bool { isSchnitzelEngine(version, atLeast: "26.3.0-12") }

    static func isSchnitzelEngine(_ version: String, atLeast oldest: String) -> Bool {
        let prefix = "schnitzel-engine-"
        return version.hasPrefix(prefix)
            && version.dropFirst(prefix.count).compare(oldest, options: .numeric) != .orderedAscending
    }

    /// Points the programs that use LegacyMetal or DXMT for themselves to its folder, which Wine then
    /// searches before its own for builtin DLLs, in those programs only. The numbers have no gaps:
    /// Wine stops at the first one that's missing.
    ///
    /// Older engines know only one such folder (Wine patch 0002), and it holds Wine's own d3d DLLs
    /// when something in the Pfanne needs those. LegacyMetal can then only have it when the user
    /// starts the game itself: pass that program's file name as `launched`. A game started by Steam
    /// needs an engine with patch 0009 there.
    func dllPathEnvironment(launched: String? = nil) -> [String: String] {
        let effective = pfanne.settings.effectivePrograms
        let programs = ProgramDefaults.legacyMetalList(effective)
        if Self.readsDLLPaths(engine: engine.version) {
            let folders = [(legacyMetal, programs), (dxmt, ProgramDefaults.dxmtList(effective))]
                .compactMap { component, programs in component.map { ($0.root.path, programs) } }.filter { !$0.1.isEmpty }
            return folders.enumerated().reduce(into: [:]) { env, item in
                env["SCHNITZEL_DLLPATH_\(item.offset + 1)"] = item.element.0
                env["SCHNITZEL_DLLPATH_\(item.offset + 1)_PROGRAMS"] = item.element.1
            }
        }
        guard let legacyMetal, !programs.isEmpty else { return [:] }
        let folder = legacyMetal.root.path
        let isLaunched = launched.map { effective[ProgramSettings.key(for: $0)]?.usesLegacyMetal == true } ?? false
        guard isLaunched || wineGraphicsEnvironment.isEmpty else { return [:] }
        return ["SCHNITZEL_WINE_GRAPHICS_DLLPATH": folder, "SCHNITZEL_WINE_GRAPHICS_PROGRAMS": programs]
    }

    /// Where an engine keeps x87sidecar (https://github.com/athei/x87sidecar).
    static let x87Sidecar = "bin/x87sidecar"

    /// Read by Wine patch 0020, which starts these 32-bit programs through x87sidecar: it replaces
    /// Rosetta's slow translation of x87 while they run. An engine without Rosetta would turn on
    /// its emulator's own setting here instead. Empty for engines that have neither.
    var fastMathEnvironment: [String: String] {
        let programs = ProgramDefaults.fastMathList(pfanne.settings.effectivePrograms)
        let sidecar = engineRoot.appending(path: Self.x87Sidecar)
        guard !programs.isEmpty, FileManager.default.isExecutableFile(atPath: sidecar.path) else { return [:] }
        return ["SCHNITZEL_FAST_X87": sidecar.path, "SCHNITZEL_FAST_X87_PROGRAMS": programs]
    }

    /// For engines with GStreamer (game videos): its plugin list, which GStreamer rebuilds when
    /// missing, goes to Schnitzel's cache folder, one file per engine. By default GStreamer keeps it
    /// in ~/.cache/gstreamer-1.0, shared with every other x86_64 GStreamer on the Mac (CrossOver's,
    /// for example). GStreamer finds the plugins itself, in lib/gstreamer-1.0 next to its library.
    var gstreamerEnvironment: [String: String] {
        guard ComponentInspector.isDirectory(engineRoot.appending(path: "lib/gstreamer-1.0")) else { return [:] }
        let registry = SchnitzelInfo.cachesFolder()
            .appending(path: "GStreamer", directoryHint: .isDirectory)
            .appending(path: "\(engine.version).x86_64.bin")
        return ["GST_REGISTRY_1_0": registry.path]
    }

    /// Fingerprint of everything `PfanneSetup.apply` writes into the prefix. When it
    /// changes, the prefix needs to be updated before the next launch.
    public var appliedFingerprint: String {
        let settings = pfanne.settings
        // Only the names: a new build of LegacyMetal alone changes nothing in the prefix.
        let placeholders = legacyMetal.map(LegacyMetalPlaceholders.names(in:)) ?? []
        let parts = [
            // Raise this when applying the same settings does something new.
            "registry=5",
            "engine=\(engine.version)",
            "windows=\(settings.wine.windowsVersion.rawValue)",
            "highres=\(settings.wine.highResolutionMode)",
            "provider=\(graphics.provider.rawValue)",
            "overlay=\(overlay?.version ?? "-")",
            "slot=\(graphics.defaultSlot.rawValue)",
            "dxvk=\(dxvk?.version ?? "-")",
            "programs=" + settings.effectivePrograms.keys.sorted()
                .map { name in
                    let program = settings.effectivePrograms[name]
                    return "\(name):\(program?.commandLineAppend ?? "")" + (program?.avoidsDXVK.map { ":avoidsDXVK=\($0)" } ?? "")
                        + (program?.usesDXVK.map { ":usesDXVK=\($0)" } ?? "")
                        + (program?.usesLegacyMetal == true ? ":usesLegacyMetal" : "")
                        + (program?.usesDXMT == true ? ":usesDXMT" : "")
                }.joined(separator: ",")
        ] + (placeholders.isEmpty ? [] : ["placeholders=" + placeholders.joined(separator: ",")])
        return parts.joined(separator: ";")
    }
}
