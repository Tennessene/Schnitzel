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
                    .background(.quaternary, in: .rect(cornerRadius: size * 0.22))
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

/// "Running", or "Starting" with the seconds so far.
struct ProgramStatusView: View {
    let state: AppModel.ProgramState

    var body: some View {
        switch state {
        case .idle:
            EmptyView()
        case .starting(let since):
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                StartingTime(since: since)
            }
            .foregroundStyle(.tint)
        case .running:
            HStack(spacing: 5) {
                Circle().fill(.green).frame(width: 7, height: 7).accessibilityHidden(true)
                Text("Running")
            }
        }
    }
}

/// "Starting, 12 seconds so far", counting.
struct StartingTime: View {
    let since: Date
    /// Leaves out "Starting", for places that already say it.
    var onlyTime = false

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(since)))
            Text(onlyTime ? "\(seconds) \(seconds == 1 ? "second" : "seconds") so far"
                 : seconds < 3 ? "Starting…" : "Starting, \(seconds) seconds so far")
                .monospacedDigit()
        }
    }
}

extension InstalledProgram {
    /// What to expect while it starts. Nil for programs that usually open quickly.
    var startingHint: String? {
        if isSteamGame { return "Steam opens first, and the game can take a while to show its window." }
        return isLauncher ? "Its window can take 20 seconds or more." : nil
    }
}

/// What can be done with a program besides launching it, for "…" buttons and right-clicks.
struct ProgramMenuItems: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne

    var body: some View {
        if let executable = program.executable {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([executable]) }
            Divider()
        }
        if program.isLauncher {
            Button("Show as Program") { model.setLauncher(false, program, in: pfanne) }
        } else {
            Button("Show as Launcher") { model.setLauncher(true, program, in: pfanne) }
        }
        if program.isHidden {
            Button("Show in List") { model.setHidden(false, program, in: pfanne) }
        } else {
            Button("Hide from List") { model.setHidden(true, program, in: pfanne) }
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
