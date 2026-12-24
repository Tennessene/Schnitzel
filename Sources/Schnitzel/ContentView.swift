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

    @ViewBuilder
    private var page: some View {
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
        case .components:
            ComponentsPage()
        case nil:
            welcome
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(showingNewPfanne: $showingNewPfanne)
            page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Palette.window)
        .background(WindowButtonPlacement())
        .ignoresSafeArea()
        .task {
            model.startMonitoring()
            model.startUpdateChecks()
            model.askAboutD3DMetalIfNeeded()
        }
        .navigationTitle(SchnitzelInfo.appName)
        .focusedSceneValue(\.showingNewPfanne, $showingNewPfanne)
        .background { Color.clear.sheet(isPresented: $showingNewPfanne) { NewPfanneSheet() } }
        .background { Color.clear.sheet(isPresented: Binding(get: { model.showsImport }, set: { model.showsImport = $0 })) { ImportSheet() } }
        .background {
            Color.clear.sheet(isPresented: Binding(get: { model.asksAboutD3DMetal }, set: { _ in })) {
                D3DMetalLicenseSheet().interactiveDismissDisabled()
            }
        }
        .errorDialog(model)
        // On a view of its own: one view shows only one sheet at a time.
        .background {
            Color.clear.designDialog(isPresented: Binding(get: { model.stopQuestion != nil }, set: { if !$0 { model.answerStopQuestion(false) } }),
                                     title: model.stopQuestion?.title ?? "", message: model.stopQuestion?.message ?? "") {
                Button("Cancel") { model.answerStopQuestion(false) }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
                if let question = model.stopQuestion {
                    if question.isDestructive {
                        Button(question.confirm) { model.answerStopQuestion(true) }.buttonStyle(.destructivePill)
                    } else {
                        Button(question.confirm) { model.answerStopQuestion(true) }.buttonStyle(.primaryPill).keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
    }
}

/// Written out instead of with `@Entry`, which only full Xcode can compile.
private struct ShowingNewPfanneKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

extension FocusedValues {
    /// Whether the main window shows the New Pfanne sheet, for the File menu.
    var showingNewPfanne: Binding<Bool>? {
        get { self[ShowingNewPfanneKey.self] }
        set { self[ShowingNewPfanneKey.self] = newValue }
    }
}

private struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Binding var showingNewPfanne: Bool

    var body: some View {
        welcome.overlay(alignment: .top) { WindowDragArea().frame(height: WindowButtonPlacement.barHeight) }
    }

    private var welcome: some View {
        EmptyMessage(
            title: "Welcome to \(SchnitzelInfo.appName)",
            text: "\(SchnitzelInfo.tagline) " + (model.canCreatePfanne
                ? "Create a \(SchnitzelInfo.pfanneSingular) to install a game or launcher."
                : "Start by downloading a Wine engine in Components.")
        ) {
            if model.canCreatePfanne {
                Button("Install a Program…") { model.selection = .install }.buttonStyle(.pill)
                Button("New \(SchnitzelInfo.pfanneSingular)…") { showingNewPfanne = true }.buttonStyle(.primaryPill)
            } else {
                Button("Open Components") { model.selection = .components }.buttonStyle(.primaryPill)
            }
        }
    }
}

/// A pan, a title and a sentence in the middle of an empty page, with buttons if there's something to do.
struct EmptyMessage<Buttons: View>: View {
    let title: String
    let text: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 8) {
            Icon(.pan, size: 44, stroke: 1.3).foregroundStyle(Palette.secondary)
            Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(Palette.text).frame(height: 23)
            Text(text)
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
            if Buttons.self != EmptyView.self { HStack(spacing: 8) { buttons }.padding(.top, 6) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct NewPfanneSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var engine: String?

    var body: some View {
        let engines = model.installed(.engine)
        let problem = engines.first(where: { $0.version == engine }).flatMap(model.knownProblem(of:))
        DesignSheet(title: "New \(SchnitzelInfo.pfanneSingular)") {
            PageSection {
                SettingRow(title: "Name") { DesignField(title: "Name", prompt: "For example: Rockstar", text: $name) }
                SettingRow(title: "Wine engine") {
                    if engines.isEmpty {
                        Button("Download in Components…") {
                            model.selection = .components
                            dismiss()
                        }
                        .buttonStyle(.pill)
                    } else {
                        PopUp(title: "Wine engine", selection: $engine, options: engines.map { engine in
                            (Optional(engine.version), ComponentUpdates.title(engine.version, kind: .engine)
                                + (model.knownProblem(of: engine) != nil ? " (doesn't work in Schnitzel)" : ""))
                        })
                    }
                }
                if let problem { WarningRow(problem) }
                if engine != nil, model.installed(.libraries).isEmpty, model.needsLibraries(engine: engine) {
                    WarningRow("This engine has no runtime libraries: text, HTTPS, Vulkan and controllers won't work. Choose one of Schnitzel's engines.")
                }
            }
            Text("Windows 10, \(model.installed(.d3dMetal).isEmpty ? "no D3DMetal yet" : "D3DMetal") and the default versions of the other components. You can change all of this later.")
                .font(.system(size: 12)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Import…") {
                let model = model
                dismiss()
                // Two sheets of one window can't change places at once.
                Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    model.showsImport = true
                }
            }
            .buttonStyle(.pill)
            .help("Make a \(SchnitzelInfo.pfanneSingular) from a CrossOver bottle or a Sikarugir wrapper")
            Button("Cancel") { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Create") {
                guard let engine else { return }
                let name = name
                dismiss()
                Task { await model.createPfanne(name: name, engine: engine) }
            }
            .buttonStyle(.primaryPill)
            .keyboardShortcut(.defaultAction)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || engine == nil || problem != nil)
        }
        .onAppear { engine = engine ?? model.preferred(.engine)?.version }
    }
}
