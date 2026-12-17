//
//  PfannePage.swift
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

/// A Pfanne's page: what's installed in it, then its settings.
struct PfannePage: View {
    @Environment(AppModel.self) private var model
    let pfanne: Pfanne
    @State private var confirmingTrash = false
    @State private var showingHidden = false
    @State private var showingVersions = false

    var body: some View {
        let busy = model.busy[pfanne.id]
        let state = pfanne.prefixState
        Form {
            if state != .ready, busy == nil {
                repairSection(state)
            }
            programsSection(canRun: state == .ready && busy == nil, busy: busy)
            settingsSection
        }
        .formStyle(.grouped)
        .navigationTitle(pfanne.name)
        .navigationSubtitle("\(pfanne.settings.wine.windowsVersion.pretty()), graphics: \(graphicsSummary)")
        .toolbar {
            ToolbarItemGroup {
                Button("C: Drive", systemImage: "folder") { model.openDriveC(of: pfanne) }
                    .help("Open this \(SchnitzelInfo.pfanneSingular)'s C: drive in Finder")
                    .disabled(state != .ready || busy != nil)
                Button("Show Log", systemImage: "doc.text") { model.showLatestLog(of: pfanne) }
                    .help("Show the log of the last program that ran")
                Button("Stop All", systemImage: "stop.fill") { Task { await model.stopAll(in: pfanne) } }
                    .help("Stop everything that runs in this \(SchnitzelInfo.pfanneSingular)")
                    .disabled(!model.isActive(pfanne) || busy != nil)
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Run Program…") { runProgram() }
                        .disabled(state != .ready || busy != nil)
                    Button("Add Program to List…") { addProgram() }
                        .disabled(state != .ready)
                    Divider()
                    Button("Move to Trash…", role: .destructive) { confirmingTrash = true }
                        .disabled(busy != nil)
                }
            }
        }
        .labelStyle(.titleAndIcon)
        .confirmationDialog(
            "Move “\(pfanne.name)” to the Trash?", isPresented: $confirmingTrash
        ) {
            Button("Move to Trash", role: .destructive) { Task { await model.moveToTrash(pfanne) } }
        } message: {
            Text("Everything installed in it goes with it. You can get it back from the Trash until you empty it.")
        }
    }

    // MARK: Repair

    private func repairSection(_ state: Pfanne.PrefixState) -> some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("This \(SchnitzelInfo.pfanneSingular)'s Windows environment is missing or incomplete.")
                        .bold()
                    Text(PfanneSetup.describe(state))
                    Text("Repair runs Wine's setup again. Files already in its C: drive are kept.")
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            HStack {
                Button("Repair") { Task { await model.repair(pfanne) } }
                    .buttonStyle(.borderedProminent)
                Button("Show Log") { model.showLatestLog(of: pfanne) }
            }
        }
    }

    // MARK: Programs

    private func programsSection(canRun: Bool, busy: String?) -> some View {
        let all = model.programs[pfanne.id] ?? []
        let hidden = all.filter(\.isHidden).count
        let shown = showingHidden ? all : all.filter { !$0.isHidden }
        return Section("Programs") {
            if let busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(busy)
                }
            }
            ForEach(shown) { program in
                ProgramRow(program: program, pfanne: pfanne, canLaunch: canRun)
            }
            ForEach(model.otherRunning(in: pfanne), id: \.self) { name in
                Label("Also running: \(name)", systemImage: "play.circle")
            }
            HStack {
                Text(shown.isEmpty
                     ? "Nothing installed yet. Run an installer, and what it installs shows up here."
                     : "Something else? Run any Windows program or installer in this \(SchnitzelInfo.pfanneSingular).")
                    .foregroundStyle(.secondary)
                Spacer()
                if hidden > 0 {
                    Button(showingHidden ? "Don't Show Hidden" : "Show Hidden (\(hidden))") { showingHidden.toggle() }
                        .buttonStyle(.borderless)
                }
                Button("Run Program…") { runProgram() }
                    .disabled(!canRun)
            }
        }
    }

    private func runProgram() {
        let url = ProgramPanel.choose(
            title: "Run a Windows program in \(pfanne.name)",
            message: "Choose a Windows program, installer, batch file or shortcut (.exe, .msi, .bat, .cmd, .lnk, .com).",
            prompt: "Run")
        if let url { Task { await model.run(url, in: pfanne) } }
    }

    private func addProgram() {
        let url = ProgramPanel.choose(
            title: "Add a program to \(pfanne.name)",
            message: "Choose a Windows program to show in the list. It isn't started or moved.",
            prompt: "Add", startIn: pfanne.driveC)
        if let url { model.addToList(url, in: pfanne) }
    }

    // MARK: Settings

    private var settingsSection: some View {
        Section {
            Picker(selection: binding(\.graphics.layer)) {
                ForEach(GraphicsLayer.allCases, id: \.self) { Text($0.pretty()).tag($0) }
            } label: {
                Text("Graphics")
                Text(graphicsDescription)
            }
            Picker("Sync", selection: binding(\.wine.enhancedSync)) {
                ForEach([EnhancedSync.msync, .esync, .none], id: \.self) { Text($0.pretty()).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Windows version", selection: binding(\.wine.windowsVersion)) {
                ForEach(WinVersion.allCases.reversed(), id: \.self) { Text($0.pretty()).tag($0) }
            }
            Toggle("High Resolution Mode", isOn: binding(\.wine.highResolutionMode))
            Toggle(isOn: binding(\.metal.dlssEnabled)) {
                Text("DLSS")
                Text("Needs D3DMetal.")
            }
            .disabled(pfanne.settings.pins.d3dMetal == nil)
            Toggle(isOn: binding(\.metal.metalHud)) {
                Text("Metal HUD")
                Text("Shows the frame rate over the game and saves frame times to the log.")
            }
            // Outside Versions, which is usually closed.
            ForEach(missingComponents, id: \.self) { missing in
                Label("\(missing) isn't installed. Choose another version under Versions, or install it in Components.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if pfanne.settings.pins.libraries == nil && model.needsLibraries(engine: pfanne.settings.pins.engine) {
                Label("Without runtime libraries, text, HTTPS, Vulkan and controllers won't work. Choose them under Versions.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            DisclosureGroup(isExpanded: $showingVersions) {
                versions
            } label: {
                LabeledContent("Versions", value: pfanne.settings.pins.engine ?? "No engine")
            }
        } header: {
            Text("Settings")
        } footer: {
            Text(settingsNote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var versions: some View {
        componentPicker(.engine, title: "Engine", allowNone: false)
        if model.needsLibraries(engine: pfanne.settings.pins.engine) || pfanne.settings.pins.libraries != nil {
            componentPicker(.libraries, title: "Runtime libraries", allowNone: true)
        } else {
            LabeledContent("Runtime libraries", value: "Included in the engine")
        }
        componentPicker(.d3dMetal, title: "D3DMetal", allowNone: true)
        componentPicker(.dxmt, title: "DXMT", allowNone: true)
        componentPicker(.dxvk, title: "DXVK", allowNone: true)
        if pfanne.settings.previousPins != nil {
            LabeledContent("Previous versions") {
                Button("Roll Back") { model.rollBack(pfanne) }
            }
        }
    }

    /// Pinned versions that aren't there any more.
    private var missingComponents: [String] {
        [ComponentKind.engine, .libraries, .d3dMetal, .dxmt, .dxvk].compactMap { kind in
            guard let version = pfanne.settings.pins.version(of: kind),
                  !model.installed(kind).contains(where: { $0.version == version }) else { return nil }
            return "\(kind.displayName) \(version)"
        }
    }

    private var settingsNote: String {
        let note = "Changes take effect the next time a program starts."
        let running = model.visiblePrograms(in: pfanne).filter { model.state(of: $0, in: pfanne) == .running }.map(\.name)
        guard !running.isEmpty else { return note }
        let names = running.formatted(.list(type: .and))
        return "\(note) \(names) \(running.count == 1 ? "is" : "are") running: close \(running.count == 1 ? "it" : "them") first."
    }

    private var graphicsDescription: String {
        guard let inUse = resolvedGraphics else { return "A component is missing. Choose a version under Versions." }
        switch pfanne.settings.graphics.layer {
        case .auto:
            return "Using \(inUse). Auto uses D3DMetal if it's imported, otherwise WineD3D."
        case .dxmt:
            return "DXMT is fast in many games but breaks some launchers, such as the Rockstar Games Launcher."
        default:
            return "Using \(inUse)."
        }
    }

    private var graphicsSummary: String { pfanne.graphicsSummary }

    /// What programs get, or nil if a component is missing.
    private var resolvedGraphics: String? { pfanne.graphicsInUse }

    private func binding<Value: Equatable>(_ keyPath: WritableKeyPath<PfanneSettings, Value>) -> Binding<Value> {
        Binding(
            get: { pfanne.settings[keyPath: keyPath] },
            set: { value in model.update(pfanne) { $0[keyPath: keyPath] = value } }
        )
    }

    @ViewBuilder
    private func componentPicker(_ kind: ComponentKind, title: String, allowNone: Bool) -> some View {
        let versions = model.installed(kind).map(\.version)
        let current = pfanne.settings.pins.version(of: kind)
        Picker(title, selection: Binding(
            get: { current },
            set: { version in model.update(pfanne) { settings in settings.changePins { $0.set(version, for: kind) } } }
        )) {
            if allowNone || current == nil {
                Text("None").tag(String?.none)
            }
            if let current, !versions.contains(current) {
                Text("\(current) (missing)").tag(Optional(current))
            }
            ForEach(model.installed(kind)) { component in
                Text(component.componentSource?.isTemporaryReference == true
                     ? "\(component.version) (temporary reference)" : component.version)
                    .tag(Optional(component.version))
            }
        }
    }
}

extension Pfanne {
    /// What programs draw with, or nil if a component is missing.
    var graphicsInUse: String? {
        guard let resolved = try? ResolvedGraphics.resolve(layer: settings.graphics.layer, pins: settings.pins) else { return nil }
        let name = resolved.defaultSlot == .native ? "DXVK" : resolved.provider.pretty()
        return resolved.installsDXVK && resolved.defaultSlot == .builtin ? "\(name) (DXVK also installed)" : name
    }

    /// Short form: "Auto (D3DMetal)" or the chosen layer.
    var graphicsSummary: String {
        guard settings.graphics.layer == .auto else { return settings.graphics.layer.pretty() }
        guard let resolved = try? ResolvedGraphics.resolve(layer: .auto, pins: settings.pins) else { return "Auto" }
        return "Auto (\(resolved.provider.pretty()))"
    }
}

/// One installed program with its state and a Launch button.
private struct ProgramRow: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne
    let canLaunch: Bool

    var body: some View {
        let state = model.state(of: program, in: pfanne)
        HStack(spacing: 12) {
            ProgramIconView(program: program, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(program.name).fontWeight(.medium)
                switch state {
                case .idle:
                    Text(program.isHidden ? "Hidden" : program.isSteamGame ? "Steam game" : program.isLauncher ? "Launcher" : "Windows program")
                        .font(.caption).foregroundStyle(.secondary)
                case .starting:
                    HStack(spacing: 5) {
                        ProgramStatusView(state: state)
                        if let hint = program.startingHint { Text(hint).foregroundStyle(.secondary) }
                    }
                    .font(.caption)
                case .running:
                    ProgramStatusView(state: state).font(.caption)
                }
            }
            Spacer()
            Menu {
                ProgramMenuItems(program: program, pfanne: pfanne)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More for \(program.name)")
            launchButton(state)
        }
        .padding(.vertical, 2)
        .contextMenu { ProgramMenuItems(program: program, pfanne: pfanne) }
    }

    @ViewBuilder
    private func launchButton(_ state: AppModel.ProgramState) -> some View {
        let title = switch state {
        case .idle: "Launch"
        case .starting: "Starting…"
        case .running: "Open"
        }
        let button = Button(title) { Task { await model.launch(program, in: pfanne) } }
            .accessibilityLabel("\(title) \(program.name)")
        if case .starting = state {
            button.disabled(true)
        } else if state == .idle, !program.isLauncher {
            button.buttonStyle(.borderedProminent).disabled(!canLaunch)
        } else {
            button.disabled(!canLaunch)
        }
    }
}
