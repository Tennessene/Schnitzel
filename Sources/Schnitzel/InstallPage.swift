//
//  InstallPage.swift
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

/// The Install screen. The list of presets, with search and Schnitzel's ratings, comes with
/// the recipe files (Phase 5); until then it says so.
struct InstallPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var chosen: ChosenFile?

    private struct ChosenFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Install") {}
            VStack(spacing: 20) {
                PageSection {
                    HStack(spacing: 14) {
                        Icon(.document, size: 28, stroke: 1.5).foregroundStyle(Palette.accentText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Install something not listed").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text).frame(height: 19)
                            Text("Choose an installer or program you downloaded (.exe or .msi), then the \(SchnitzelInfo.pfanneSingular) to put it in.")
                                .font(.system(size: 12)).foregroundStyle(Palette.secondary).frame(minHeight: 16)
                        }
                        Spacer(minLength: 0)
                        Button("Choose File…") { choose() }.buttonStyle(.primaryPill).disabled(!canInstall)
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 14)
                    if !canInstall {
                        SettingRow(title: "First, download a Wine engine in Components.") {
                            Button("Open Components") { openWindow(id: ComponentsWindow.id) }.buttonStyle(.pill)
                        }
                    }
                }
                EmptyMessage(title: "No presets yet",
                             text: "Presets with tested settings for games and launchers come in a later version. Until then, install from a file.") {}
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
        }
        .sheet(item: $chosen) { InstallSheet(file: $0.url) }
    }

    /// A complete Pfanne to install into, or what it takes to make one.
    private var canInstall: Bool {
        model.canCreatePfanne || !model.pfannen.isEmpty
    }

    private func choose() {
        let url = ProgramPanel.choose(
            title: "Install a Windows program",
            message: "Choose an installer or program (.exe, .msi, .bat, .cmd, .lnk, .com).",
            prompt: "Choose")
        if let url { chosen = ChosenFile(url: url) }
    }
}

/// Asks which Pfanne a file goes in, then runs it there.
private struct InstallSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let file: URL
    /// Nil: a new Pfanne.
    @State private var destination: Pfanne.ID?
    @State private var name = ""

    var body: some View {
        let engine = model.canCreatePfanne ? model.preferred(.engine)?.version : nil
        DesignSheet(title: "Install") {
            PageSection {
                SettingRow(title: "File") {
                    Text(file.lastPathComponent).font(.system(size: 13)).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
                }
                SettingRow(title: "Install in") {
                    PopUp(title: "Install in", selection: $destination,
                          options: (engine == nil ? [] : [(nil, "New \(SchnitzelInfo.pfanneSingular)")]) + model.pfannen.map { (Optional($0.id), $0.name) })
                }
                if destination == nil {
                    SettingRow(title: "Name") { DesignField(title: "Name", prompt: "For example: Rockstar", text: $name) }
                    if nameInUse { WarningRow("A \(SchnitzelInfo.pfanneSingular) with this name already exists.") }
                    if model.installed(.libraries).isEmpty && model.needsLibraries(engine: engine) {
                        WarningRow("No runtime libraries installed: text, HTTPS, Vulkan and controllers won't work. Download them in Components first.")
                    }
                } else if let destination, let pfanne = model.pfanne(destination) {
                    if model.busy[destination] != nil {
                        WarningRow("Something is being started or set up in this \(SchnitzelInfo.pfanneSingular). Wait a moment.")
                    } else if !pfanne.isPrefixCreated {
                        WarningRow("This \(SchnitzelInfo.pfanneSingular) needs to be repaired first. Open its page and click Repair.")
                    }
                }
            }
            if destination == nil {
                Text("Windows 10 and the default version of every component. You can change all of this later.")
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Button("Cancel") { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Install") {
                install(engine: engine)
                dismiss()
            }
            .buttonStyle(.primaryPill)
            .keyboardShortcut(.defaultAction)
            .disabled(!canInstall(engine: engine))
        }
        .onAppear { if engine == nil { destination = model.pfannen.first?.id } }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var nameInUse: Bool {
        model.pfannen.contains { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
    }

    private func canInstall(engine: String?) -> Bool {
        if let destination {
            return model.pfanne(destination)?.isPrefixCreated == true && model.busy[destination] == nil
        }
        return engine != nil && !trimmedName.isEmpty && !nameInUse
    }

    private func install(engine: String?) {
        let model = model, file = file, name = trimmedName
        if let destination, let pfanne = model.pfanne(destination) {
            model.selection = .pfanne(destination)
            Task { await model.run(file, in: pfanne) }
        } else if let engine {
            Task {
                // Shows its own error, and leaves nothing behind, if it can't be set up.
                guard let pfanne = await model.createPfanne(name: name, engine: engine) else { return }
                await model.run(file, in: pfanne)
            }
        }
    }
}
