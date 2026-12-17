//
//  Sidebar.swift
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

/// The Pfannen with their programs, then Components and Install at the bottom.
struct Sidebar: View {
    /// View > Show Programs in Sidebar.
    static let showsProgramsKey = "showsProgramsInSidebar"

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Self.showsProgramsKey) private var showsPrograms = true
    /// Folder names of closed Pfannen, one per line.
    @AppStorage("closedPfannen") private var closedList = ""
    @Binding var showingNewPfanne: Bool

    var body: some View {
        List(selection: listSelection) {
            Section {
                if model.pfannen.isEmpty {
                    Text("No \(SchnitzelInfo.pfannePlural) yet")
                        .foregroundStyle(.secondary)
                }
                if !showsPrograms {
                    ForEach(model.pfannen) { PfanneHeading(pfanne: $0, showsActivity: true, isOpen: nil) }
                }
            } header: {
                HStack {
                    Text(SchnitzelInfo.pfannePlural)
                    Spacer()
                    Button("New \(SchnitzelInfo.pfanneSingular)", systemImage: "plus") { showingNewPfanne = true }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("New \(SchnitzelInfo.pfanneSingular)")
                }
            }
            if showsPrograms {
                ForEach(model.pfannen) { pfanne in
                    // A section each, so there's space between one Pfanne's programs and the next.
                    Section {
                        let open = isOpen(pfanne)
                        PfanneHeading(pfanne: pfanne, showsActivity: !open.wrappedValue, isOpen: open)
                        if open.wrappedValue {
                            ForEach(model.visiblePrograms(in: pfanne)) { ProgramItem(program: $0, pfanne: pfanne) }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomItems }
    }

    private var bottomItems: some View {
        VStack(spacing: 2) {
            Divider().padding(.bottom, 6)
            Button { openWindow(id: ComponentsWindow.id) } label: {
                BottomItem(title: "Components", symbol: "shippingbox", isSelected: false)
            }
            Button { model.selection = .install } label: {
                BottomItem(title: "Install", symbol: "square.and.arrow.down", isSelected: model.selection == .install)
            }
            .accessibilityAddTraits(model.selection == .install ? .isSelected : [])
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    /// Install isn't a row of the list, and clicking empty space shouldn't close the page.
    private var listSelection: Binding<MainSelection?> {
        Binding(
            get: { model.selection == .install ? nil : model.selection },
            set: { if let new = $0 { model.selection = new } }
        )
    }

    private func isOpen(_ pfanne: Pfanne) -> Binding<Bool> {
        let name = pfanne.url.lastPathComponent
        return Binding(
            get: { !closedList.split(separator: "\n").contains { $0 == name } },
            set: { open in
                var closed = Set(closedList.split(separator: "\n").map(String.init))
                if open { closed.remove(name) } else { closed.insert(name) }
                closedList = closed.sorted().joined(separator: "\n")
                // Don't leave the selection on a row that's gone.
                if !open, case .program(let reference) = model.selection, reference.pfanne == pfanne.id {
                    model.selection = .pfanne(pfanne.id)
                }
            }
        )
    }
}

private struct BottomItem: View {
    let title: String
    let symbol: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).frame(width: 22)
            Text(title)
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isSelected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
    }
}

/// A Pfanne's name, as a heading above its programs.
private struct PfanneHeading: View {
    @Environment(AppModel.self) private var model
    let pfanne: Pfanne
    /// Show here that something runs, because no program row does.
    let showsActivity: Bool
    /// Nil if its programs aren't shown in the sidebar.
    let isOpen: Binding<Bool>?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "frying.pan")
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(pfanne.name)
                .fontWeight(.semibold)
                .lineLimit(1)
            Spacer(minLength: 4)
            if model.busy[pfanne.id] != nil {
                ProgressView().controlSize(.mini)
            } else if showsActivity, isBusyWithPrograms {
                Circle().fill(.green).frame(width: 7, height: 7).accessibilityLabel("Running")
            }
            if let isOpen, !model.visiblePrograms(in: pfanne).isEmpty {
                Button(isOpen.wrappedValue ? "Hide \(pfanne.name)'s programs" : "Show \(pfanne.name)'s programs", systemImage: "chevron.right") {
                    isOpen.wrappedValue.toggle()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isOpen.wrappedValue ? 90 : 0))
            }
        }
        .tag(MainSelection.pfanne(pfanne.id))
    }

    private var isBusyWithPrograms: Bool {
        model.activity[pfanne.id]?.programs.isEmpty == false || !model.otherRunning(in: pfanne).isEmpty
    }
}

/// A program in the sidebar. Launchers are smaller and gray, so the games stand out.
private struct ProgramItem: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne

    var body: some View {
        HStack(spacing: 7) {
            ProgramIconView(program: program, size: program.isLauncher ? 15 : 20)
                .frame(width: 20)
            Text(program.name)
                .font(program.isLauncher ? .callout : .body)
                .foregroundStyle(program.isLauncher ? .secondary : .primary)
                .lineLimit(1)
                .help(program.name)
            Spacer(minLength: 4)
            switch model.state(of: program, in: pfanne) {
            case .idle: EmptyView()
            case .starting: ProgressView().controlSize(.mini).accessibilityLabel("Starting")
            case .running: Circle().fill(.green).frame(width: 7, height: 7).accessibilityLabel("Running")
            }
        }
        .padding(.leading, 8)
        .tag(MainSelection.program(ProgramReference(pfanne: pfanne.id, program: program.id)))
        .contextMenu {
            Button("Launch") { Task { await model.launch(program, in: pfanne) } }
                .disabled(model.busy[pfanne.id] != nil)
            ProgramMenuItems(program: program, pfanne: pfanne)
        }
    }
}
