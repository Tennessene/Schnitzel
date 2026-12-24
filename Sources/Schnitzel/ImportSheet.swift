//
//  ImportSheet.swift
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

/// Makes a Pfanne from a CrossOver bottle or a Sikarugir wrapper: choose one, name it, import.
struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Nil while looking.
    @State private var sources: [ImportSource]?
    @State private var chosen: ImportSource?
    @State private var name = ""
    @State private var engine: String?
    @State private var problem: String?
    @State private var notes: [String] = []

    var body: some View {
        let engines = model.installed(.engine).filter { model.knownProblem(of: $0) == nil }
        DesignSheet(title: "Import as a \(SchnitzelInfo.pfanneSingular)") {
            Text("Copies a CrossOver bottle or a Sikarugir wrapper, with its programs and savegames. The original stays as it is. On the same disk the copy takes almost no extra space at first.")
                .font(.system(size: 12)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            PageSection {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(sources ?? []) { source in
                            SourceRow(source: source, isChosen: source == chosen) { choose(source) }
                        }
                    }
                }
                .frame(height: 170)
                .overlay {
                    if sources == nil {
                        Spinner(size: 18).foregroundStyle(Palette.accentText)
                    } else if sources?.isEmpty == true {
                        Text("Nothing found in the usual places.").font(.system(size: 13)).foregroundStyle(Palette.secondary)
                    }
                }
            }
            if chosen != nil {
                PageSection {
                    SettingRow(title: "Name") { DesignField(title: "Name", prompt: "Name", text: $name) }
                    SettingRow(title: "Wine engine") {
                        if engines.isEmpty {
                            Button("Download in Components…") {
                                model.selection = .components
                                dismiss()
                            }
                            .buttonStyle(.pill)
                        } else {
                            PopUp(title: "Wine engine", selection: $engine,
                                  options: engines.map { (Optional($0.version), ComponentUpdates.title($0.version, kind: .engine)) })
                        }
                    }
                    ForEach(notes, id: \.self) { SettingRow(title: "Good to know", note: $0) {} }
                }
            }
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true) }
        } buttons: {
            Button("Choose Another…") { chooseOther() }
                .buttonStyle(.pill)
                .help("For bottles and wrappers kept somewhere else")
            Button("Cancel") { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Import") {
                guard let chosen, let engine else { return }
                let model = model, name = name
                dismiss()
                Task { await model.importPfanne(from: chosen, name: name, engine: engine) }
            }
            .buttonStyle(.primaryPill)
            .keyboardShortcut(.defaultAction)
            .disabled(chosen == nil || engine == nil || problem != nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear { engine = engine ?? model.preferred(.engine)?.version }
        .task { if sources == nil { sources = await Task.detached(priority: .userInitiated) { ImportSource.find() }.value } }
    }

    private func choose(_ source: ImportSource) {
        chosen = source
        name = source.name
        (problem, notes) = (nil, [])
        do {
            notes = try source.settings().notes
            if source.isInUse { problem = ImportError.inUse(source.name).localizedDescription }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func chooseOther() {
        let panel = NSOpenPanel()
        panel.message = "Choose a CrossOver bottle's folder or a Sikarugir wrapper."
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let source = ImportSource.inspect(url) else {
            problem = "“\(url.lastPathComponent)” is neither a CrossOver bottle nor a Sikarugir wrapper."
            chosen = nil
            return
        }
        if sources?.contains(source) != true { sources = [source] + (sources ?? []) }
        choose(source)
    }
}

private struct SourceRow: View {
    let source: ImportSource
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text)
                    Text(source.kind == .bottle ? "CrossOver bottle" : "Sikarugir wrapper").font(.system(size: 11)).foregroundStyle(Palette.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if isChosen { Icon(.check, size: 15, stroke: 2.4).foregroundStyle(Palette.accentText) }
            }
            .padding(.horizontal, 15)
            .frame(height: 42)
            .background(isChosen ? Palette.selection : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
