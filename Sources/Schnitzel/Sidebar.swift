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
    static let width: CGFloat = 264
    /// View > Show Programs in Sidebar.
    static let showsProgramsKey = "showsProgramsInSidebar"

    @Environment(AppModel.self) private var model
    @AppStorage(Self.showsProgramsKey) private var showsPrograms = true
    /// Folder names of closed Pfannen, one per line.
    @AppStorage("closedPfannen") private var closedList = ""
    @Binding var showingNewPfanne: Bool
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            WindowDragArea().frame(height: WindowButtonPlacement.barHeight) // the window's own buttons
            HStack(spacing: 0) {
                Text(SchnitzelInfo.pfannePlural)
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { showingNewPfanne = true } label: {
                    Icon(.plus, size: 17).frame(width: 30, height: 30).contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New \(SchnitzelInfo.pfanneSingular)")
                .help("New \(SchnitzelInfo.pfanneSingular)")
            }
            .foregroundStyle(Palette.secondary)
            .padding(.leading, 10)
            .padding(.vertical, 4)
            pfannen
            bottomItems
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .frame(width: Self.width - 1)
        .background(Palette.sidebar)
        .overlay(alignment: .trailing) { Palette.separator.frame(width: 1).offset(x: 1) }
        .padding(.trailing, 1)
    }

    private var pfannen: some View {
        ScrollViewReader { scroller in
            list
                // The arrow keys, or a new Pfanne, can select a row that's out of sight.
                .onChange(of: model.selection) { if let selection = model.selection { scroller.scrollTo(selection) } }
                .onChange(of: model.renaming) {
                    // Back to the list, so the arrow keys work again.
                    if let id = model.renaming { scroller.scrollTo(MainSelection.pfanne(id)) } else { isFocused = true }
                }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: showsPrograms ? 14 : 2) {
                if model.pfannen.isEmpty {
                    Text("No \(SchnitzelInfo.pfannePlural) yet")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                ForEach(model.pfannen) { pfanne in
                    VStack(spacing: 1) {
                        let programs = shownPrograms(of: pfanne)
                        PfanneHeading(pfanne: pfanne, showsActivity: programs.isEmpty, isOpen: showsPrograms ? isOpen(pfanne) : nil)
                            .id(MainSelection.pfanne(pfanne.id))
                        ForEach(programs) { program in
                            ProgramItem(program: program, pfanne: pfanne)
                                .id(MainSelection.program(ProgramReference(pfanne: pfanne.id, program: program.id)))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .focusable(model.renaming == nil)
        .focused($isFocused)
        .focusEffectDisabled()
        .onMoveCommand { move($0) }
        // As in Finder: Return edits the selected Pfanne's name.
        .onKeyPress(.return) {
            guard model.renaming == nil, case .pfanne(let id) = model.selection else { return .ignored }
            model.renaming = id
            return .handled
        }
        .onChange(of: model.selection) { isFocused = model.selection != nil }
    }

    private var bottomItems: some View {
        VStack(spacing: 2) {
            Palette.separator.frame(height: 1).padding(.bottom, 8)
            SidebarRow(isSelected: model.selection == .components) { model.selection = .components } content: {
                Icon(.box, size: 17).foregroundStyle(Palette.secondary)
                Text("Components")
                if !model.updates.isEmpty {
                    Spacer(minLength: 0)
                    Circle().fill(Palette.accent).frame(width: 7, height: 7)
                        .help("Updates are available")
                        .accessibilityLabel("Updates are available")
                }
            }
            SidebarRow(isSelected: model.selection == .install) { model.selection = .install } content: {
                Icon(.install, size: 17).foregroundStyle(Palette.accentText)
                Text("Install")
            }
        }
    }

    private func shownPrograms(of pfanne: Pfanne) -> [InstalledProgram] {
        showsPrograms && isOpen(pfanne).wrappedValue ? model.visiblePrograms(in: pfanne) : []
    }

    /// The arrow keys move through the list as in any Mac sidebar.
    private func move(_ direction: MoveCommandDirection) {
        let rows: [MainSelection] = model.pfannen.flatMap { pfanne in
            [.pfanne(pfanne.id)] + shownPrograms(of: pfanne).map { .program(ProgramReference(pfanne: pfanne.id, program: $0.id)) }
        } + [.components, .install]
        let current = model.selection.flatMap(rows.firstIndex(of:))
        switch direction {
        case .up: model.selection = rows[max((current ?? rows.count) - 1, 0)]
        case .down: model.selection = rows[min((current ?? -1) + 1, rows.count - 1)]
        case .left where showsPrograms, .right where showsPrograms:
            if case .pfanne(let id) = model.selection, let pfanne = model.pfanne(id) { isOpen(pfanne).wrappedValue = direction == .right }
        default: break
        }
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

/// A Pfanne's name while it's being edited. Return and a click elsewhere keep the new name,
/// Escape the old one.
private struct RenameField: View {
    @Environment(AppModel.self) private var model
    let pfanne: Pfanne
    @State private var isDone = false

    var body: some View {
        NameField(name: pfanne.name, selection: model.selection, onEnd: finish)
            .padding(.horizontal, 3) // and the 2 points a text field keeps free itself
            .frame(height: 24)
            .background(Palette.control, in: .rect(cornerRadius: 6, style: .circular))
            .overlay { RoundedRectangle(cornerRadius: 6, style: .circular).strokeBorder(Palette.accent, lineWidth: 2) }
            .padding(.leading, -5) // the name stays where it was
    }

    /// Nil: keep the old name.
    private func finish(_ name: String?) {
        guard !isDone else { return }
        isDone = true
        if model.renaming == pfanne.id { model.renaming = nil }
        // Emptied: as in Finder, the old name stays.
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { model.rename(pfanne, to: name) }
    }
}

/// A text field that takes the keyboard with its whole text selected, so typing replaces it.
/// AppKit's own: SwiftUI's takes the keyboard at some later moment and doesn't say when, so
/// selecting the text in it worked in debug builds but not in optimized ones.
private struct NameField: NSViewRepresentable {
    let name: String
    /// What the window shows. Changing it ends editing: clicking another row doesn't take the
    /// keyboard away from a text field.
    let selection: MainSelection?
    /// Gets the text when editing ends, or nil after Escape.
    let onEnd: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onEnd: onEnd, selection: selection) }

    func makeNSView(context: Context) -> NSTextField {
        let field = Field(string: name)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14, weight: .bold)
        field.textColor = NSColor(Palette.text)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Name of the \(SchnitzelInfo.pfanneSingular)")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.onEnd = onEnd
        guard selection != coordinator.selection else { return }
        let text = field.stringValue
        DispatchQueue.main.async { coordinator.onEnd(text) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onEnd: (String?) -> Void
        let selection: MainSelection?

        init(onEnd: @escaping (String?) -> Void, selection: MainSelection?) {
            self.onEnd = onEnd
            self.selection = selection
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)): onEnd(textView.string)
            case #selector(NSResponder.cancelOperation(_:)): onEnd(nil)
            default: return false
            }
            return true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            onEnd((notification.object as? NSTextField)?.stringValue)
        }
    }

    private final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // After SwiftUI has finished the update that put the field here.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                window?.makeFirstResponder(self) // also selects everything
            }
        }
    }
}

/// A clickable row.
private struct SidebarRow<Content: View>: View {
    let isSelected: Bool
    var height: CGFloat = 32
    var leading: CGFloat = 10
    var spacing: CGFloat = 9
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            HStack(spacing: spacing) { content }
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .padding(.leading, leading)
                .padding(.trailing, 10)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
                .background(isSelected ? Palette.selection : .clear, in: .rect(cornerRadius: 8, style: .circular))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
        if model.renaming == pfanne.id {
            // Not in the row's button, which would swallow clicks and spaces.
            HStack(spacing: 8) {
                Icon(.pan, size: 18, stroke: 2.1).foregroundStyle(Palette.accentText)
                RenameField(pfanne: pfanne)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(Palette.selection, in: .rect(cornerRadius: 8, style: .circular))
        } else {
            row.contextMenu {
                PfanneMenuItems(model: model, pfanne: pfanne)
            }
        }
    }

    @ViewBuilder
    private var row: some View {
        let canOpen = isOpen != nil && !model.visiblePrograms(in: pfanne).isEmpty
        SidebarRow(isSelected: model.selection == .pfanne(pfanne.id), height: 34, spacing: 8) {
            model.selection = .pfanne(pfanne.id)
        } content: {
            Icon(.pan, size: 18, stroke: 2.1).foregroundStyle(Palette.accentText)
            Text(pfanne.name).font(.system(size: 14, weight: .bold))
            Spacer(minLength: 0)
            if let busy = model.busy[pfanne.id] ?? model.presetProgress[pfanne.id] {
                Spinner().foregroundStyle(Palette.accentText).accessibilityElement().accessibilityLabel(busy)
            } else if showsActivity, isBusyWithPrograms {
                Circle().fill(Palette.green).frame(width: 8, height: 8).accessibilityLabel("Running")
            }
            if canOpen { Color.clear.frame(width: 12, height: 12) }
        }
        .overlay(alignment: .trailing) {
            if canOpen, let isOpen {
                Button { isOpen.wrappedValue.toggle() } label: {
                    Icon(isOpen.wrappedValue ? .chevronDown : .chevronRight, size: 12, stroke: 2.4)
                        .foregroundStyle(Palette.secondary)
                        .padding(10)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isOpen.wrappedValue ? "Hide programs of \(pfanne.name)" : "Show programs of \(pfanne.name)")
            }
        }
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
        let selection = MainSelection.program(ProgramReference(pfanne: pfanne.id, program: program.id))
        let isSelected = model.selection == selection
        let small = program.isLauncher
        SidebarRow(isSelected: isSelected, height: small ? 27 : 32, leading: small ? 20 : 17, spacing: small ? 10 : 9) {
            model.selection = selection
        } content: {
            ProgramIconView(program: program, size: small ? 16 : 22)
            Text(program.name)
                .font(.system(size: small ? 12 : 13, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(small ? Palette.secondary : Palette.text)
            Spacer(minLength: 0)
            switch model.state(of: program, in: pfanne) {
            case .idle: EmptyView()
            case .starting: Spinner().foregroundStyle(Palette.accentText).accessibilityElement().accessibilityLabel("Starting")
            case .stopping: Spinner().foregroundStyle(Palette.secondary).accessibilityElement().accessibilityLabel("Stopping")
            case .running: Circle().fill(Palette.green).frame(width: 8, height: 8).accessibilityLabel("Running")
            }
        }
        .help(program.name)
        .contextMenu {
            ProgramContextMenu(program: program, pfanne: pfanne)
        }
    }
}
