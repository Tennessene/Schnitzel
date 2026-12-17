//
//  ProgramViews.swift
//  Schnitzel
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

import SchnitzelKit
import SwiftUI

/// A program's own Windows icon, or a plain symbol if it has none.
struct ProgramIconView: View {
    let program: InstalledProgram
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? ProgramIconCache.shared.image(for: program) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: program.isSteamGame ? "gamecontroller" : "macwindow")
                    .font(.system(size: size * 0.45))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
                    .background(Palette.chip, in: .rect(cornerRadius: size * 0.23, style: .circular))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: ProgramIconCache.key(for: program)) { image = await ProgramIconCache.shared.load(program) }
    }
}

/// Keeps icons that were read once.
@MainActor
final class ProgramIconCache {
    static let shared = ProgramIconCache()
    /// Nil inside: the program has no icon.
    private var images: [String: NSImage?] = [:]

    static func key(for program: InstalledProgram) -> String {
        "\(program.icon?.path ?? "")|\(program.executable?.path ?? "")"
    }

    func image(for program: InstalledProgram) -> NSImage? {
        images[Self.key(for: program)] ?? nil
    }

    func load(_ program: InstalledProgram) async -> NSImage? {
        let key = Self.key(for: program)
        if let known = images[key] { return known }
        let image = await Task.detached(priority: .utility) { ProgramIcon.load(for: program) }.value
        images[key] = .some(image)
        return image
    }
}

/// The green dot and "Running".
struct RunningLabel: View {
    var body: some View {
        HStack(spacing: 6) {
            Circle().frame(width: 8, height: 8)
            Text("Running").fontWeight(.semibold)
        }
        .foregroundStyle(Palette.green)
    }
}

/// "12 seconds so far", counting.
struct StartingTime: View {
    let since: Date
    var prefix = ""
    var suffix = ""

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(since)))
            Text("\(prefix)\(seconds) \(seconds == 1 ? "second" : "seconds") so far\(suffix)").monospacedDigit()
        }
    }
}

extension InstalledProgram {
    /// "Steam game", "Launcher" or "Windows program".
    var kindName: String {
        isSteamGame ? "Steam game" : isLauncher ? "Launcher" : "Windows program"
    }
}

/// What can be done with a whole Pfanne, for right-clicks and the Pfanne menu.
struct PfanneMenuItems: View {
    /// Passed on, because the menu bar has no environment.
    let model: AppModel
    let pfanne: Pfanne

    var body: some View {
        Button("Rename…") {
            model.selection = .pfanne(pfanne.id)
            model.renaming = pfanne.id
        }
        Divider()
        Button("Stop All") { Task { await model.stopAll(in: pfanne) } }
            .disabled(!model.canStopAll(in: pfanne))
        Button("Force Quit All…") { Task { await model.forceQuitAll(in: pfanne) } }
            .disabled(!model.isActive(pfanne))
        Divider()
        Button("Open C: Drive") { model.openDriveC(of: pfanne) }.disabled(!pfanne.isPrefixCreated)
        Button("Show Log") { model.showLatestLog(of: pfanne) }
    }
}

/// A right-click on a program. The only place to stop a single one (Anston's choice: no
/// buttons for it, so rows and pages stay calm); Stop All is on the Pfanne's page.
struct ProgramContextMenu: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne

    var body: some View {
        let state = model.state(of: program, in: pfanne)
        Button(state.isActive ? "Open" : "Launch") { Task { await model.launch(program, in: pfanne) } }
            .disabled(model.busy[pfanne.id] != nil || !pfanne.isPrefixCreated)
        if state.isActive {
            Button("Stop") { Task { await model.stop(program, in: pfanne) } }.disabled(state == .stopping)
            Button("Force Quit…") { Task { await model.forceQuit(program, in: pfanne) } }
        }
        Divider()
        ProgramMenuItems(program: program, pfanne: pfanne)
    }
}

/// What can be done with a program besides running it, for "…" buttons and right-clicks.
struct ProgramMenuItems: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne

    var body: some View {
        if let executable = program.executable {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([executable]) }
            Divider()
        }
        if program.isHidden {
            Button("Show") { model.setHidden(false, program, in: pfanne) }
        } else {
            Button("Hide") { model.setHidden(true, program, in: pfanne) }
            // Not "Show as …": next to Show and Hide that reads like one of them.
            if program.isLauncher {
                Button("Group with Programs") { model.setLauncher(false, program, in: pfanne) }
            } else {
                Button("Group with Launchers") { model.setLauncher(true, program, in: pfanne) }
            }
        }
        if program.isAdded {
            Button("Remove from List") { model.removeFromList(program, in: pfanne) }
        }
    }
}

/// Asks for a Windows program or installer.
@MainActor
enum ProgramPanel {
    static func choose(title: String, message: String, prompt: String, startIn folder: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.prompt = prompt
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        // No allowedContentTypes: macOS has no real type for .exe, so a type filter greys
        // out every program. The delegate checks extensions instead.
        let filter = WindowsProgramPanelFilter()
        panel.delegate = filter
        // Installers are usually in Downloads.
        panel.directoryURL = folder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let response = panel.runModal()
        withExtendedLifetime(filter) {}
        return response == .OK ? panel.url : nil
    }
}

/// Lets an open panel enable folders and Windows programs, judged by file extension.
final class WindowsProgramPanelFilter: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        WindowsProgram.isSelectableInPicker(url)
    }

    func panel(_ sender: Any, validate url: URL) throws {
        guard WindowsProgram.hasRunnableExtension(url) else {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [
                NSLocalizedDescriptionKey: "“\(url.lastPathComponent)” isn't a Windows program.",
                NSLocalizedRecoverySuggestionErrorKey: "Choose an .exe, .msi, .bat, .cmd, .lnk or .com file."
            ])
        }
    }
}
