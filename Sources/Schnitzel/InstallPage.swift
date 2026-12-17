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
        Form {
            Section {
                LabeledContent {
                    Button("Choose File…") { choose() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canInstall)
                } label: {
                    Label {
                        Text("Install something not listed").fontWeight(.medium)
                        Text("Choose an installer or program you downloaded (.exe or .msi), then the \(SchnitzelInfo.pfanneSingular) to put it in.")
                    } icon: {
                        Image(systemName: "doc.badge.plus").font(.title2)
                    }
                }
                if !canInstall {
                    LabeledContent("First, download a Wine engine in Components.") {
                        Button("Open Components") { openWindow(id: ComponentsWindow.id) }
                    }
                }
            }
            Section {
                ContentUnavailableView {
                    Label("No Presets Yet", systemImage: "frying.pan")
                } description: {
                    Text("Presets with tested settings for games and launchers come in a later version. Until then, install from a file.")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Install")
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
        Form {
            LabeledContent("File", value: file.lastPathComponent)
            Picker("Install in", selection: $destination) {
                if engine != nil {
                    Text("New \(SchnitzelInfo.pfanneSingular)").tag(Pfanne.ID?.none)
                    Divider()
                }
                ForEach(model.pfannen) { pfanne in
                    Text(pfanne.name).tag(Optional(pfanne.id))
                }
            }
            if destination == nil {
                TextField("Name", text: $name, prompt: Text("For example: Rockstar"))
                if nameInUse {
                    Text("A \(SchnitzelInfo.pfanneSingular) with this name already exists.").foregroundStyle(.red)
                }
                if model.installed(.libraries).isEmpty && model.needsLibraries(engine: engine) {
                    Label("No runtime libraries installed: text, HTTPS, Vulkan and controllers won't work. Download them in Components first.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Text("Windows 10 and the default version of every component. You can change all of this later.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if let destination, let pfanne = model.pfanne(destination) {
                if model.busy[destination] != nil {
                    Text("Something is being started or set up in this \(SchnitzelInfo.pfanneSingular). Wait a moment.").foregroundStyle(.secondary)
                } else if !pfanne.isPrefixCreated {
                    Label("This \(SchnitzelInfo.pfanneSingular) needs to be repaired first. Open its page and click Repair.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .navigationTitle("Install")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Install") {
                    install(engine: engine)
                    dismiss()
                }
                .disabled(!canInstall(engine: engine))
            }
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
