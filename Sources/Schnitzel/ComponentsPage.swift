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

/// Installed and downloadable components. Phase 7 adds the full updater.
struct ComponentsPage: View {
    @State private var kind = ComponentKind.engine

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Components") {
                Segments(title: "Kind of component", selection: $kind, options: [ComponentKind.engine, .libraries, .dxvk, .dxmt, .d3dMetal].map {
                    ($0, $0 == .engine ? "Wine Engines" : $0 == .libraries ? "Libraries" : $0.displayName)
                })
            }
            ScrollView {
                ComponentKindView(kind: kind)
                    .id(kind)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// A version's name with its notes under it, and controls on the right.
private struct ComponentRow<Details: View, Controls: View>: View {
    let version: String
    @ViewBuilder let details: Details
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(version).font(.system(size: 13, weight: .medium).monospaced()).foregroundStyle(Palette.text).textSelection(.enabled)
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
            PageSection(title: "Installed") {
                if installed.isEmpty { SettingRow(title: "Nothing installed yet.") {} }
                ForEach(installed) { InstalledRow(component: $0) }
                if kind != .d3dMetal {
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

    private func chooseArchive() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.archive, .gzip, .data]
        panel.prompt = "Install"
        panel.message = "Choose a \(kind.displayName) archive, for example schnitzel-engine-26.3.0-1.tar.xz. Keep its original file name."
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
        ComponentRow(version: component.version) {
            if component.componentSource?.isTemporaryReference == true { TemporaryBadge() }
            if let problem = model.knownProblem(of: component) { Detail(problem, Palette.red) }
            ForEach(component.manifest.notes, id: \.self) { Detail($0) }
            Detail(usedBy.isEmpty ? "Not used by any \(SchnitzelInfo.pfanneSingular)" : "Used by \(usedBy.joined(separator: ", "))")
        } controls: {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([component.folder]) }
            Button("Move to Trash") { confirmingRemoval = true }
                .disabled(!usedBy.isEmpty)
                .help(usedBy.isEmpty ? "" : "Switch these \(SchnitzelInfo.pfannePlural) to another version first.")
        }
        .designDialog(isPresented: $confirmingRemoval, title: "Move \(component.kind.displayName) to the Trash?",
                      message: "\(component.version) isn't used by any \(SchnitzelInfo.pfanneSingular). You can get it back from the Trash until you empty it.") {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(source.displayName).font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
                        if source.isTemporaryReference { TemporaryBadge() }
                    }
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
                ForEach(available) { AvailableRow(component: $0, match: model.match($0)) }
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
        ComponentRow(version: component.version) {
            if component.isPrerelease {
                Detail("Test build", Palette.amber).fontWeight(.semibold)
                    .help("Published as a pre-release on GitHub: a build that is still being tested.")
            }
            if component.isRecommended {
                Detail("Recommended", Palette.accentText).fontWeight(.semibold)
            } else if component.knownProblem != nil {
                Detail("Doesn't work in Schnitzel", Palette.red).fontWeight(.semibold)
            } else if !component.isSupported {
                Detail("Not supported by its maintainers")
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

/// Marks components that Schnitzel's own builds will replace.
private struct TemporaryBadge: View {
    var body: some View {
        Text("Temporary reference")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.amber)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Palette.chip, in: .capsule(style: .circular))
            .help("A stand-in until Schnitzel's own builds are ready.")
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
