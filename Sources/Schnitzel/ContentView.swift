//
//  ContentView.swift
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

/// Main window: the Pfannen and their programs on the left, the chosen page on the right.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var showingNewPfanne = false

    private var welcome: some View { WelcomeView(showingNewPfanne: $showingNewPfanne) }

    var body: some View {
        NavigationSplitView {
            Sidebar(showingNewPfanne: $showingNewPfanne)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 400)
        } detail: {
            switch model.selection {
            case .pfanne(let id):
                if let pfanne = model.pfanne(id) { PfannePage(pfanne: pfanne).id(id) } else { welcome }
            case .program(let reference):
                if let pfanne = model.pfanne(reference.pfanne), let program = model.program(reference) {
                    ProgramPage(program: program, pfanne: pfanne).id(reference)
                } else {
                    welcome
                }
            case .install:
                InstallPage()
            case nil:
                welcome
            }
        }
        .task { model.startMonitoring() }
        .navigationTitle(SchnitzelInfo.appName)
        .focusedSceneValue(\.showingNewPfanne, $showingNewPfanne)
        .sheet(isPresented: $showingNewPfanne) {
            NewPfanneSheet()
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil; model.errorLog = nil } }
        )) {
            if let log = model.errorLog {
                Button("Show Log") {
                    NSWorkspace.shared.activateFileViewerSelecting([log])
                    model.errorMessage = nil
                    model.errorLog = nil
                }
            }
            Button("OK", role: .cancel) { model.errorMessage = nil; model.errorLog = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

extension FocusedValues {
    /// Whether the main window shows the New Pfanne sheet, for the File menu.
    @Entry var showingNewPfanne: Binding<Bool>?
}

private struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Binding var showingNewPfanne: Bool

    var body: some View {
        ContentUnavailableView {
            Label("Welcome to \(SchnitzelInfo.appName)", systemImage: "frying.pan")
        } description: {
            if !model.canCreatePfanne {
                Text("\(SchnitzelInfo.tagline)\nStart by downloading a Wine engine and the runtime libraries in Components.")
            } else {
                Text("\(SchnitzelInfo.tagline)\nCreate a \(SchnitzelInfo.pfanneSingular) to install a game or launcher.")
            }
        } actions: {
            if !model.canCreatePfanne {
                Button("Open Components") { openWindow(id: ComponentsWindow.id) }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("New \(SchnitzelInfo.pfanneSingular)") { showingNewPfanne = true }
                    .buttonStyle(.borderedProminent)
                Button("Install a Program…") { model.selection = .install }
            }
        }
    }
}

struct NewPfanneSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var name = ""
    @State private var engine: String?

    var body: some View {
        let engines = model.installed(.engine)
        Form {
            TextField("Name", text: $name, prompt: Text("For example: Rockstar"))
            Picker("Wine engine", selection: $engine) {
                if engines.isEmpty {
                    Text("None installed").tag(String?.none)
                }
                ForEach(engines) { engine in
                    Text(model.knownProblem(of: engine) != nil ? "\(engine.version) (doesn't work in Schnitzel)"
                         : engine.componentSource?.isTemporaryReference == true
                         ? "\(engine.version) (temporary reference)" : engine.version)
                        .tag(Optional(engine.version))
                }
            }
            if engines.isEmpty {
                Button("Download an engine in Components…") {
                    openWindow(id: ComponentsWindow.id)
                }
            }
            if let engine, let chosen = engines.first(where: { $0.version == engine }),
               let problem = model.knownProblem(of: chosen) {
                Label(problem, systemImage: "exclamationmark.octagon")
                    .foregroundStyle(.red)
            }
            if model.installed(.libraries).isEmpty && model.needsLibraries(engine: engine) {
                Label("No runtime libraries installed: text, HTTPS, Vulkan and controllers won't work. Download them in Components first.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Text("Windows 10, \(model.installed(.d3dMetal).isEmpty ? "no D3DMetal yet" : "D3DMetal") and the default versions of the other components. You can change all of this later.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .navigationTitle("New \(SchnitzelInfo.pfanneSingular)")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") {
                    guard let engine else { return }
                    let name = name
                    dismiss()
                    Task { await model.createPfanne(name: name, engine: engine) }
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || engine == nil
                          || engines.first(where: { $0.version == engine }).flatMap(model.knownProblem(of:)) != nil)
            }
        }
        .onAppear { engine = engine ?? model.preferred(.engine)?.version }
    }
}
