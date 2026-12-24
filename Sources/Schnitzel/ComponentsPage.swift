//
//  ComponentsPage.swift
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

import AppKit
import SchnitzelKit
import SwiftUI

/// Updates, then installed and downloadable components.
struct ComponentsPage: View {
    @Environment(AppModel.self) private var model
    @State private var kind = ComponentKind.engine

    /// Runtime libraries only while some are left from an older engine: Schnitzel's bring their own.
    private var kinds: [ComponentKind] {
        [.engine, .d3dMetal, .legacyMetal, .dxmt, .dxvk] + (model.installed(.libraries).isEmpty ? [] : [.libraries])
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Components") {
                Segments(title: "Kind of component", selection: $kind, options: kinds.map {
                    ($0, $0 == .engine ? "Wine Engines" : $0 == .libraries ? "Libraries" : $0.displayName)
                })
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    UpdatesSection()
                    ComponentKindView(kind: kind).id(kind)
                }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// Newer versions to download, how often to look for them, and versions nobody uses any more.
private struct UpdatesSection: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppModel.checksForUpdatesKey) private var checksDaily = true
    @State private var confirmingCleanup = false

    var body: some View {
        let updates = model.updates, unused = model.unusedComponents
        PageSection(title: "Updates") {
            ForEach(updates) { update in
                SettingRow(title: "\(name(of: update)) \(ComponentUpdates.shortName(update.components[0].version))", note: note(of: update)) {
                    if let page = update.components[0].releasePage {
                        Button("What's New") { NSWorkspace.shared.open(page) }.buttonStyle(.pill)
                    }
                    if let progress = model.progress(of: update.components) {
                        ProgressView(value: progress).tint(Palette.accent).frame(width: 120)
                    } else {
                        Button("Download") { Task { await model.install(update) } }.buttonStyle(.primaryPill)
                    }
                }
            }
            SettingRow(title: !updates.isEmpty ? "Look again" : model.lastUpdateCheck == nil ? "Not checked yet" : "Everything is up to date", note: lastChecked) {
                if model.isCheckingForUpdates { Spinner().foregroundStyle(Palette.accentText) }
                Button("Check Now") { Task { await model.checkForUpdates() } }.buttonStyle(.pill).disabled(model.isCheckingForUpdates)
            }
            SettingRow(title: "Look for updates once a day", note: "While Schnitzel is open, it asks GitHub for the public release lists.") {
                Toggle("Look for updates once a day", isOn: $checksDaily).toggleStyle(DesignSwitch())
            }
            if !unused.isEmpty {
                SettingRow(title: unused.count == 1 ? "1 version isn't used by any \(SchnitzelInfo.pfanneSingular)"
                           : "\(unused.count) versions aren't used by any \(SchnitzelInfo.pfanneSingular)", note: "Not even to roll back.") {
                    Button("Move to Trash…") { confirmingCleanup = true }.buttonStyle(.pill)
                }
            }
        }
        .designDialog(isPresented: $confirmingCleanup, title: "Move unused versions to the Trash?",
                      message: unused.map { ComponentUpdates.title($0.version, kind: $0.kind) }.joined(separator: "\n") + "\n\nYou can get them back from the Trash until you empty it.") {
            Button("Cancel") { confirmingCleanup = false }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Move to Trash") {
                confirmingCleanup = false
                model.removeUnusedComponents()
            }
            .buttonStyle(.destructivePill)
        }
    }

    private func name(of update: ComponentUpdate) -> String {
        update.components.map { $0.kind == .engine ? "Wine engine" : $0.kind.displayName }.formatted(.list(type: .and))
    }

    private func note(of update: ComponentUpdate) -> String {
        let size = ByteCountFormatter.string(fromByteCount: update.components.reduce(0) { $0 + $1.size }, countStyle: .file)
        let now = update.current.map { "You have \(ComponentUpdates.shortName($0)). " } ?? ""
        return "\(now)\(size). Your \(SchnitzelInfo.pfannePlural) keep their versions until you update them."
    }

    private var lastChecked: String? {
        if let error = ComponentUpdates.sources.compactMap({ model.catalogErrors[$0.id] }).first { return error }
        guard let date = model.lastUpdateCheck else { return nil }
        return "Last checked \(date.formatted(.relative(presentation: .named)))"
    }
}

/// A version's name with its notes under it, and controls on the right.
private struct ComponentRow<Details: View, Controls: View>: View {
    let version: String
    let kind: ComponentKind
    var notes: [String] = []
    @ViewBuilder let details: Details
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(ComponentUpdates.title(version, kind: kind)).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text)
                    .textSelection(.enabled).help(([version] + notes).joined(separator: "\n"))
                details
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 8) { controls }.buttonStyle(.pill)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
    }
}

/// Small text under a version.
private struct Detail: View {
    let text: String
    var color = Palette.secondary

    init(_ text: String, _ color: Color = Palette.secondary) {
        self.text = text
        self.color = color
    }

    var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(color) }
}

private struct ComponentKindView: View {
    @Environment(AppModel.self) private var model
    let kind: ComponentKind

    var body: some View {
        let installed = model.installed(kind)
        VStack(alignment: .leading, spacing: 22) {
            Text(purpose)
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
            PageSection(title: "Installed") {
                if installed.isEmpty { SettingRow(title: "Nothing installed yet.") {} }
                ForEach(installed) { InstalledRow(component: $0) }
                if kind != .d3dMetal, kind != .legacyMetal {
                    HStack(spacing: 8) {
                        Text("Have an archive you downloaded yourself?").font(.system(size: 13)).foregroundStyle(Palette.secondary)
                        Spacer(minLength: 0)
                        if let local = model.localInstall, local.kind == kind {
                            Spinner().foregroundStyle(Palette.accentText)
                            Detail(local.status)
                        }
                        Button("Install from File…") { chooseArchive() }
                            .buttonStyle(.pill)
                            .disabled(model.localInstall != nil)
                            .help("Install an archive you downloaded yourself, for example from a draft release. A SHA256SUMS file next to it is checked automatically.")
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 9)
                }
            }
            if kind == .d3dMetal {
                D3DMetalImportSection()
            } else if kind == .legacyMetal {
                LegacyMetalImportSection()
            } else {
                ForEach(ComponentSource.sources(for: kind)) { AvailableSection(source: $0) }
            }
        }
        .designDialog(
            isPresented: Binding(get: { model.pendingUnverified?.kind == kind }, set: { if !$0 { model.pendingUnverified = nil } }),
            title: "Install \(model.pendingUnverified?.fileName ?? "") without a checksum file?",
            message: "There's no SHA256SUMS file next to it, so Schnitzel can't check it. Install it only if this SHA-256 matches the one on the release page:\n\n\(model.pendingUnverified?.sha256 ?? "")"
        ) {
            Button("Cancel") { model.pendingUnverified = nil }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Install") { Task { await model.confirmPendingUnverified() } }.buttonStyle(.primaryPill)
        }
    }

    private var purpose: String {
        switch kind {
        case .engine: "Wine, which runs Windows programs on your Mac. Every \(SchnitzelInfo.pfanneSingular) needs one."
        case .d3dMetal: "Apple's graphics for DirectX 12 games."
        case .legacyMetal: "Graphics for DirectX 1 to 9, DirectDraw and 3dfx Glide games, straight to Metal. Those games use it by themselves."
        case .dxmt: "Graphics for DirectX 10 and 11 games, straight to Metal. Those games use it by themselves."
        case .dxvk: "A fallback for DirectX 9 to 11 games, through Vulkan. For when a game has trouble with its usual graphics."
        case .libraries: "Left over from an older engine. Schnitzel's own engines don't need them."
        }
    }

    private func chooseArchive() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.archive, .gzip, .data]
        panel.prompt = "Install"
        panel.message = "Choose a \(kind.displayName) archive. Keep its original file name."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.installFromFile(url, kind: kind) }
    }
}

private struct InstalledRow: View {
    @Environment(AppModel.self) private var model
    let component: InstalledComponent
    @State private var confirmingRemoval = false

    var body: some View {
        let usedBy = model.usage(of: component)
        ComponentRow(version: component.version, kind: component.kind, notes: component.manifest.notes) {
            if let problem = model.knownProblem(of: component) { Detail(problem, Palette.red) }
            // The technical notes (checksum, where it came from) are in the tooltip.
            Detail(usedBy.isEmpty ? "Not used by any \(SchnitzelInfo.pfanneSingular)" : "Used by \(usedBy.joined(separator: ", "))")
                .help(component.manifest.notes.joined(separator: "\n"))
        } controls: {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([component.folder]) }
            Button("Move to Trash") { confirmingRemoval = true }
                .disabled(!usedBy.isEmpty)
                .help(usedBy.isEmpty ? "" : "Switch these \(SchnitzelInfo.pfannePlural) to another version first.")
        }
        .designDialog(isPresented: $confirmingRemoval, title: "Move \(component.kind.displayName) to the Trash?",
                      message: "\(ComponentUpdates.title(component.version, kind: component.kind)) isn't used by any \(SchnitzelInfo.pfanneSingular). You can get it back from the Trash until you empty it.") {
            Button("Cancel") { confirmingRemoval = false }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Move to Trash") {
                confirmingRemoval = false
                model.remove(component)
            }
            .buttonStyle(.destructivePill)
        }
    }
}

private struct AvailableSection: View {
    @Environment(AppModel.self) private var model
    let source: ComponentSource
    @State private var showingOlder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Download \(source.displayName)").font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
                    Detail(source.summary)
                }
                Spacer(minLength: 0)
                Button("Refresh") { Task { await model.loadCatalog(source, force: true) } }.buttonStyle(.pill)
            }
            .padding(.horizontal, 2)
            PageSection {
                if let error = model.catalogErrors[source.id] { WarningRow(error) }
                if model.isLoadingCatalog(source) {
                    SettingRow(title: "Loading…") { Spinner().foregroundStyle(Palette.accentText) }
                }
                let available = model.available[source.id] ?? []
                if available.isEmpty, !model.isLoadingCatalog(source), model.catalogErrors[source.id] == nil {
                    SettingRow(title: "Nothing to download here.") {}
                }
                // Newest first. Up to the recommended one, or only the newest.
                let current = (available.firstIndex(where: \.isRecommended) ?? 0) + 1
                ForEach(showingOlder ? available : Array(available.prefix(current))) { AvailableRow(component: $0, match: model.match($0)) }
                if available.count > current {
                    SettingRow(title: "\(available.count - current) older version\(available.count - current == 1 ? "" : "s")") {
                        Button(showingOlder ? "Hide" : "Show") { showingOlder.toggle() }.buttonStyle(.pill)
                    }
                }
            }
        }
        .task { await model.loadCatalog(source) }
    }
}

private struct AvailableRow: View {
    @Environment(AppModel.self) private var model
    let component: AvailableComponent
    let match: ComponentMatch

    var body: some View {
        ComponentRow(version: component.version, kind: component.kind) {
            if component.isPrerelease {
                Detail("Test build", Palette.amber).fontWeight(.semibold)
                    .help("Published as a pre-release on GitHub: a build that is still being tested.")
            }
            if component.isRecommended {
                Detail("Recommended", Palette.accentText).fontWeight(.semibold)
            } else if component.knownProblem != nil {
                Detail("Doesn't work in Schnitzel", Palette.red).fontWeight(.semibold)
            }
            Detail("\(component.published.formatted(date: .abbreviated, time: .omitted)) · \(ByteCountFormatter.string(fromByteCount: component.size, countStyle: .file))\(component.sha256 == nil ? " · no checksum" : "")")
        } controls: {
            if let progress = model.downloads[component.id] {
                switch progress {
                case .downloading(let received, let total):
                    ProgressView(value: Double(received), total: Double(max(total, 1))).tint(Palette.accent).frame(width: 120)
                case .verifying: Detail("Verifying…")
                case .installing: Detail("Installing…")
                }
            } else if match == .sameFile {
                Detail("Installed")
            } else if match == .differentFile {
                Detail("A different file is installed under this name", Palette.red)
                    .help("The installed version's SHA-256 differs from this download. Schnitzel never replaces it on its own.")
            } else {
                Button("Download") { Task { await model.download(component) } }
            }
        }
    }
}

private struct LegacyMetalImportSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        PageSection(title: "Import a Version") {
            Text("LegacyMetal is a separate project and still early. Download its zip from GitHub, open it, then choose the unpacked folder here. Every version stays next to the others.")
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
            HStack(spacing: 8) {
                Link("Get LegacyMetal from GitHub", destination: LegacyMetalImport.downloadPage)
                    .font(.system(size: 13, weight: .medium))
                    .tint(Palette.accentText)
                Spacer(minLength: 0)
                Button("Choose Folder…") { chooseFolder() }.buttonStyle(.pill)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Import"
        panel.message = "Choose LegacyMetal's unpacked folder, or its build/component folder if you built it yourself."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.importLegacyMetal(from: url) }
    }
}

private struct D3DMetalImportSection: View {
    @Environment(AppModel.self) private var model
    @State private var mounted: [URL] = []

    var body: some View {
        if let bundled = model.d3dMetalToInstall {
            PageSection(title: "Included with Schnitzel") {
                SettingRow(title: "D3DMetal \(bundled.version)", note: "Apple's, under Apple's license. Installing it means you agree to it.") {
                    Button("View License") { NSWorkspace.shared.open(bundled.license) }.buttonStyle(.pill)
                    Button("Install") { Task { await model.answerD3DMetal(accepted: true) } }.buttonStyle(.primaryPill)
                }
            }
        }
        PageSection(title: "Import Another Version") {
            Text("D3DMetal is part of Apple's Game Porting Toolkit. To use another version, such as a beta, download it from Apple (free Apple ID needed), open the disk image, then import it here.")
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
            ForEach(mounted, id: \.self) { volume in
                SettingRow(title: volume.lastPathComponent) {
                    Button("Import") { Task { await model.importD3DMetal(from: volume) } }.buttonStyle(.primaryPill)
                }
            }
            HStack(spacing: 8) {
                Link("Get the Game Porting Toolkit from Apple", destination: D3DMetalImport.downloadPage)
                    .font(.system(size: 13, weight: .medium))
                    .tint(Palette.accentText)
                Spacer(minLength: 0)
                Button("Look Again") { mounted = D3DMetalImport.mountedToolkits() }
                Button("Choose Folder…") { chooseFolder() }
            }
            .buttonStyle(.pill)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
        }
        .onAppear { mounted = D3DMetalImport.mountedToolkits() }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Import"
        panel.message = "Choose the opened Game Porting Toolkit disk image, or its redist folder."
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.importD3DMetal(from: url) }
    }
}
