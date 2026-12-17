//
//  RunProgramSheet.swift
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

/// Picks a program to run: by name from what's on the Pfanne's C: drive, or any file on the Mac.
struct RunProgramSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let pfanne: Pfanne
    /// Nil while looking.
    @State private var files: [URL]?
    @State private var search = ""
    @FocusState private var isSearching: Bool

    var body: some View {
        let matches = matches
        DesignSheet(title: "Run a program in \(pfanne.name)") {
            searchField(firstMatch: matches.first)
            PageSection {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches, id: \.self) { file in
                            FileRow(file: file, folder: folder(of: file)) { run(file) }
                        }
                    }
                }
                .frame(height: 290)
                .overlay {
                    if files == nil {
                        Spinner(size: 18).foregroundStyle(Palette.accentText)
                    } else if matches.isEmpty {
                        Text(search.isEmpty ? "No programs on the C: drive yet." : "Nothing found for “\(search)”.")
                            .font(.system(size: 13)).foregroundStyle(Palette.secondary)
                    }
                }
            }
        } buttons: {
            Button("Choose Another File…") { chooseFile() }
                .buttonStyle(.pill)
                .help("For installers and programs elsewhere on your Mac, such as in Downloads")
            Button("Cancel") { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
        }
        .task {
            isSearching = true
            let pfanne = pfanne
            files = await Task.detached(priority: .userInitiated) { ProgramScanner.runnableFiles(in: pfanne) }.value
        }
    }

    private func searchField(firstMatch: URL?) -> some View {
        HStack(spacing: 8) {
            Icon(.search, size: 15).foregroundStyle(Palette.secondary)
            TextField("Search programs", text: $search, prompt: Text("Search programs, for example steam"))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isSearching)
                .onSubmit { if let firstMatch, !search.isEmpty { run(firstMatch) } }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Palette.control, in: .capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(Palette.controlBorder) }
        .contentShape(.capsule(style: .circular))
        .onTapGesture { isSearching = true }
    }

    /// Files whose name matches come before those that only match by folder.
    private var matches: [URL] {
        guard let files else { return [] }
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return files }
        let byName = files.filter { $0.lastPathComponent.localizedCaseInsensitiveContains(text) }
        let names = Set(byName)
        return byName + files.filter { !names.contains($0) && folder(of: $0).localizedCaseInsensitiveContains(text) }
    }

    private func folder(of file: URL) -> String {
        WindowsPath.windowsPath(for: file.deletingLastPathComponent(), in: pfanne) ?? file.deletingLastPathComponent().path
    }

    private func run(_ file: URL) {
        let model = model, pfanne = pfanne
        dismiss()
        Task { await model.run(file, in: pfanne) }
    }

    private func chooseFile() {
        let file = ProgramPanel.choose(
            title: "Run a Windows program in \(pfanne.name)",
            message: "Choose a Windows program, installer, batch file or shortcut (.exe, .msi, .bat, .cmd, .lnk, .com).",
            prompt: "Run")
        if let file { run(file) }
    }
}

/// A program file: its name, the folder it's in, and Run.
private struct FileRow: View {
    let file: URL
    let folder: String
    let run: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: run) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.lastPathComponent).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text)
                    Text(folder).font(.system(size: 11)).foregroundStyle(Palette.secondary).truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Icon(.play, size: 13).foregroundStyle(isHovered ? Palette.accentText : Palette.secondary)
            }
            .padding(.horizontal, 15)
            .frame(height: 42)
            .background(isHovered ? Palette.selection : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("Run \(file.lastPathComponent)")
        .help(folder)
    }
}
