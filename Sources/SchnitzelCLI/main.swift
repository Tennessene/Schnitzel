//
//  main.swift
//  schnitzel-cli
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
//  Drives SchnitzelKit from the command line: installs components, creates Pfannen and runs
//  programs through exactly the code the app's buttons use (Install from File, Download,
//  New Pfanne, Run). The CI checks use it so they test what users get, not a copy of it.
//  Set SCHNITZEL_DATA_DIR to keep everything out of the user's own Schnitzel folders.
//

import Foundation
import SchnitzelKit

let usage = """
    Usage: schnitzel-cli <command> ...
      install KIND FILE [--unverified]   Install from File (KIND: engine, dxvk, dxmt, libraries)
      download KIND [VERSION]            download from KIND's default source (default: the recommended version)
      import-d3dmetal FOLDER             import D3DMetal from a Game Porting Toolkit folder, as Components does
      import-legacymetal FOLDER          import a LegacyMetal build (its repository after "make component", or build/component)
      create NAME --engine VERSION       new Pfanne with the app's default components, then its Windows environment
      import FOLDER NAME --engine VERSION
                                         new Pfanne from a copy of a CrossOver bottle or a Sikarugir wrapper, as the app does
      run NAME FILE [ARGS...]            run a Windows program as the app does; waits until it exits
      run [--winedebug CHANNELS] [--env KEY=VALUE]... NAME FILE [ARGS...]
                                         the same with WINEDEBUG or other variables changed (for diagnosis only;
                                         KEY= sets it empty, which Wine treats like unset for its own variables)
      set NAME graphics LAYER            change the graphics layer as the app's setting does (auto, d3dMetal, dxmt, dxvk, wineD3D)
      set NAME program EXE CHOICE        one program's graphics, as on its page (auto, own, dxvk, legacyMetal);
                                         or fastmath, nofastmath
      set NAME legacymetal VERSION       the LegacyMetal version its programs use
      winetricks SCRIPT NAME VERB...     install Winetricks verbs as the app does (SCRIPT: Resources/winetricks/winetricks)
      programs NAME                      list the programs the app shows for NAME (reads files only)
      graphics FILE...                   what DirectX versions programs use, from their files (reads only)
      env NAME                           print the environment programs in NAME get
      stop NAME                          stop every Wine process in NAME
      wait NAME [SECONDS]                wait until every Wine process in NAME has exited
    Data folder: \(SchnitzelInfo.applicationSupportFolder().path)
    """

struct Failure: Error, CustomStringConvertible {
    let description: String
}

func kind(_ text: String) throws -> ComponentKind {
    guard let kind = ComponentKind(rawValue: text) else { throw Failure(description: "unknown kind \(text)") }
    return kind
}

let componentStore = ComponentStore()
let pfanneStore = PfanneStore()

func pfanne(named name: String) throws -> Pfanne {
    guard let pfanne = pfanneStore.list().first(where: { $0.name == name }) else {
        throw Failure(description: "no Pfanne named \(name)")
    }
    return pfanne
}

func run(_ arguments: [String]) async throws -> Int32 {
    guard let command = arguments.first else { throw Failure(description: usage) }
    let rest = Array(arguments.dropFirst())
    switch (command, rest.count) {
    case ("install", 2...):
        let archive = try LocalArchive.inspect(URL(filePath: rest[1]), kind: try kind(rest[0]))
        let installed = try await componentStore.installLocal(archive, confirmedUnverified: rest.contains("--unverified"))
        print("installed \(installed.version) (SHA-256 \(archive.sha256), \(archive.checksum))")

    case ("download", 1...):
        let kind = try kind(rest[0])
        guard let source = ComponentSource.defaultSource(for: kind) else { throw Failure(description: "no default source for \(kind)") }
        let available = try await ReleaseCatalog().available(from: source)
        let chosen = rest.count > 1 ? available.first { $0.version == rest[1] } : available.first(where: \.isRecommended)
        guard let chosen else { throw Failure(description: "\(rest.count > 1 ? rest[1] : "no recommended version") not found in \(source.displayName)") }
        if componentStore.component(kind, chosen.version) != nil {
            print("already installed: \(chosen.version)")
        } else {
            let installed = try await ComponentDownloader(store: componentStore).download(chosen) { _ in }
            print("installed \(installed.version) from \(chosen.downloadURL.absoluteString)")
        }

    case ("import-d3dmetal", 1):
        let imported = try await D3DMetalImport.importD3DMetal(from: URL(filePath: rest[0]), store: componentStore)
        print("imported \(imported.version)")

    case ("import-legacymetal", 1):
        let imported = try await LegacyMetalImport.importLegacyMetal(from: URL(filePath: rest[0]), store: componentStore)
        print("imported \(imported.version)")

    case ("create", 3...) where rest[1] == "--engine":
        var pfanne = try pfanneStore.create(name: rest[0], engine: rest[2])
        do {
            pfanne.settings.pins = componentStore.defaultPins(engine: rest[2])
            pfanne.settings.wine.highResolutionMode = PfanneDefaults.highResolutionMode
            try pfanne.save()
            try await PfanneSetup(store: componentStore).createPrefix(for: pfanne)
        } catch {
            // Same as the app: no broken Pfanne is left behind.
            if let runtime = try? WineRuntime.prepare(for: pfanne, store: componentStore) {
                try? await Wine.kill(runtime: runtime)
            }
            try? FileManager.default.removeItem(at: pfanne.url)
            throw error
        }
        print("created \(pfanne.name) at \(pfanne.url.path)")
        print("pins: engine \(pfanne.settings.pins.engine ?? "-"), DXMT \(pfanne.settings.pins.dxmt ?? "-"), DXVK \(pfanne.settings.pins.dxvk ?? "-"), D3DMetal \(pfanne.settings.pins.d3dMetal ?? "-")")

    case ("import", 4...) where rest[2] == "--engine":
        guard let source = ImportSource.inspect(URL(filePath: rest[0])) else { throw Failure(description: "\(rest[0]) is neither a CrossOver bottle nor a Sikarugir wrapper") }
        let found = try source.settings()
        var pfanne = try pfanneStore.create(name: rest[1], engine: rest[3])
        do {
            pfanne.settings.pins = componentStore.defaultPins(engine: rest[3])
            PrefixImport.apply(found, name: source.name, to: &pfanne.settings)
            try pfanne.save()
            try PrefixImport.copy(source, to: pfanne.prefixURL)
            try await PfanneSetup(store: componentStore).adoptPrefix(for: pfanne)
        } catch {
            if let runtime = try? WineRuntime.prepare(for: pfanne, store: componentStore) { try? await Wine.kill(runtime: runtime) }
            try? FileManager.default.removeItem(at: pfanne.url)
            throw error
        }
        print("imported \(source.name) as \(pfanne.name) at \(pfanne.url.path)")
        for note in found.notes { print("note: \(note)") }

    case ("run", 2...):
        var rest = rest
        var debug: [String: String] = [:]
        while rest.count >= 4, rest.first == "--winedebug" || rest.first == "--env" {
            if rest[0] == "--winedebug" {
                debug["WINEDEBUG"] = rest[1]
            } else {
                let pair = rest[1].split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2 else { throw Failure(description: "--env needs KEY=VALUE") }
                debug[String(pair[0])] = String(pair[1])
            }
            rest.removeFirst(2)
        }
        var pfanne = try pfanne(named: rest[0])
        // The same steps as the app's Run: look for games that need DXVK, apply changed
        // settings, then start the program.
        if let detected = DetectedGraphics.refreshed(for: pfanne) {
            pfanne.settings.detected = detected
            try pfanne.save()
        }
        let runtime = try await PfanneSetup(store: componentStore).applyIfNeeded(to: pfanne)
        let file = URL(filePath: rest[1])
        let run = try await Wine.runProgram(
            at: file, arguments: Array(rest.dropFirst(2)), runtime: runtime,
            logName: debug.isEmpty ? nil : file.deletingPathExtension().lastPathComponent + " (debug)", environment: debug)
        print("log: \(run.log.path)")
        var status: Int32 = -1
        for await event in run.events {
            if case .terminated(let code) = event { status = code }
        }
        print("exited with status \(status)")
        return status

    case ("winetricks", 3...):
        let runtime = try await PfanneSetup(store: componentStore).applyIfNeeded(to: try pfanne(named: rest[1]))
        let run = try Winetricks.run(Array(rest.dropFirst(2)), script: URL(filePath: rest[0]), runtime: runtime)
        print("log: \(run.log.path)")
        var status: Int32 = -1
        for await event in run.events {
            if case .terminated(let code) = event { status = code }
        }
        print("exited with status \(status)")
        return status

    case ("set", 3) where rest[1] == "graphics":
        guard let layer = GraphicsLayer(rawValue: rest[2]) else { throw Failure(description: "unknown graphics layer \(rest[2])") }
        var pfanne = try pfanne(named: rest[0])
        pfanne.settings.graphics.layer = layer
        try pfanne.save()
        print("\(pfanne.name): graphics \(layer.pretty()); applied before the next run")

    case ("set", 3) where rest[1] == "legacymetal":
        _ = try componentStore.require(.legacyMetal, rest[2])
        var pfanne = try pfanne(named: rest[0])
        pfanne.settings.changePins { $0.legacyMetal = rest[2] }
        try pfanne.save()
        print("\(pfanne.name): LegacyMetal \(rest[2])")

    case ("set", 4) where rest[1] == "program":
        if let on = ["fastmath": true, "nofastmath": false][rest[3]] {
            var pfanne = try pfanne(named: rest[0])
            pfanne.settings.setFastMath(on, for: rest[2])
            try pfanne.save()
            print("\(pfanne.name): \(rest[2]) \(rest[3])")
            return 0
        }
        let choice = ProgramGraphics(rawValue: rest[3])
        guard choice != nil || rest[3] == "auto" else { throw Failure(description: "unknown graphics \(rest[3])") }
        var pfanne = try pfanne(named: rest[0])
        pfanne.settings.setGraphicsChoice(choice, for: rest[2])
        try pfanne.save()
        print("\(pfanne.name): \(rest[2]) uses \(rest[3])")

    case ("programs", 1):
        let pfanne = try pfanne(named: rest[0])
        for program in ProgramScanner.programs(in: pfanne) {
            let icon = ProgramIcon.load(for: program).map { "\(Int($0.size.width)) px icon" } ?? "no icon"
            print("\(program.name)\(program.isLauncher ? " [launcher]" : "")\(program.isHidden ? " [hidden]" : "") (\(icon))")
            print("    \(program.id)  \(program.executable?.lastPathComponent ?? "-")")
        }

    case ("graphics", 1...):
        for path in rest {
            let found = GameGraphics.detect(executable: URL(filePath: path))
            func list(_ apis: Set<GameGraphics.API>) -> String { apis.isEmpty ? "-" : apis.map(\.rawValue).sorted().joined(separator: ", ") }
            print("\(URL(filePath: path).lastPathComponent): imported \(list(found.imported)); mentioned \(list(found.mentioned))")
        }

    case ("env", 1):
        let runtime = try WineRuntime.prepare(for: try pfanne(named: rest[0]), store: componentStore)
        let environment = runtime.environment(extra: ProgramNames.environment(for: runtime.pfanne))
        for (key, value) in environment.sorted(by: { $0.key < $1.key }) { print("\(key)=\(value)") }
        print("engine root: \(runtime.engineRoot.path)")

    case ("stop", 1):
        try await Wine.kill(runtime: try WineRuntime.prepare(for: try pfanne(named: rest[0]), store: componentStore))

    case ("wait", 1...2):
        let runtime = try WineRuntime.prepare(for: try pfanne(named: rest[0]), store: componentStore)
        try await Wine.waitForExit(runtime: runtime, timeout: .seconds(Int(rest.count > 1 ? rest[1] : "120") ?? 120))

    default:
        throw Failure(description: usage)
    }
    return 0
}

do {
    exit(try await run(Array(CommandLine.arguments.dropFirst())))
} catch {
    FileHandle.standardError.write(Data("error: \((error as? LocalizedError)?.errorDescription ?? "\(error)")\n".utf8))
    exit(1)
}
