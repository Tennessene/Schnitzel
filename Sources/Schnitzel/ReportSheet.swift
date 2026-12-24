//
//  ReportSheet.swift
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
import UniformTypeIdentifiers

/// Makes a preset from a game that runs here (`CompatibilityReport`). Schnitzel sends nothing: the user
/// saves the file, or copies it and pastes it on GitHub.
struct ReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let program: InstalledProgram
    let pfanne: Pfanne
    @State private var answers = CompatibilityReport.Answers()
    @State private var showsFile = false
    @State private var saveError: String?

    var body: some View {
        let report = CompatibilityReport(for: program, in: pfanne, answers: answers,
                                         graphics: model.graphicsWithVersion(of: program, in: pfanne), book: model.recipes)
        let problems = model.recipes.problems(with: report.recipe)
        DesignSheet(title: "Compatibility report for \(program.name)") {
            PageSection {
                SettingRow(title: "How does it run?") {
                    PopUp(title: "How does it run?", selection: $answers.rating,
                          options: [Recipe.Rating.works, .worksWithExtraSteps, .doesntWork].map { ($0, $0.pretty()) })
                }
                line("In a sentence", text: $answers.summary, prompt: "For example: runs at 60 frames per second")
                lines("Extra steps", text: $answers.steps, prompt: "What others have to do, one step per line")
                lines("Good to know", text: $answers.notes, prompt: "Limits and workarounds, one per line")
            }
            Button { showsFile.toggle() } label: {
                HStack(spacing: 6) {
                    Icon(showsFile ? .chevronDown : .chevronRight, size: 13, stroke: 2.4).foregroundStyle(Palette.secondary)
                    Text("What's in the report").font(.system(size: 13)).foregroundStyle(Palette.text)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if showsFile {
                PageSection {
                    ScrollView {
                        Text(report.text)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Palette.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .frame(height: 200)
                }
            }
            if let problem = saveError ?? problems.first.map({ "This can't be a preset yet: \($0)." }) {
                Text(problem).font(.system(size: 12)).foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
            }
            Text(explanation(report)).font(.system(size: 12)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Cancel") { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Save File…") { save(report) }.buttonStyle(.pill).disabled(!problems.isEmpty)
            Button("Copy and Open GitHub") { submit(report) }.buttonStyle(.primaryPill).disabled(!problems.isEmpty)
        }
    }

    private func explanation(_ report: CompatibilityReport) -> String {
        var text = "It has this game's settings, the versions used, and your Mac's model and macOS version. Schnitzel sends nothing by itself: on GitHub, paste the copied report. Reports there are public."
        if !report.omitted.isEmpty {
            text += " Left out, because it may be private: \(report.omitted.formatted(.list(type: .and)))."
        }
        return text
    }

    private func line(_ title: String, text: Binding<String>, prompt: String) -> some View {
        labeled(title) { TextField(title, text: text, prompt: Text(prompt)).textFieldStyle(.plain).font(.system(size: 13)) }
    }

    /// Not a `TextField`: on the Mac, Return doesn't start a new line in one.
    private func lines(_ title: String, text: Binding<String>, prompt: String) -> some View {
        labeled(title) {
            TextEditor(text: text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, -5) // the editor's own inset
                .frame(height: 50)
                .overlay(alignment: .topLeading) {
                    if text.wrappedValue.isEmpty {
                        Text(prompt).font(.system(size: 13)).foregroundStyle(Color(nsColor: .placeholderTextColor)).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(title)
        }
    }

    private func labeled(_ title: String, @ViewBuilder field: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(title).font(.system(size: 13)).foregroundStyle(Palette.text).frame(width: 92, alignment: .leading)
            field()
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
    }

    private func save(_ report: CompatibilityReport) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = report.fileName
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(report.text.utf8).write(to: url, options: .atomic)
            dismiss()
        } catch {
            saveError = "The file couldn't be saved. \(error.localizedDescription)"
        }
    }

    private func submit(_ report: CompatibilityReport) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("```json\n\(report.text)```\n", forType: .string)
        NSWorkspace.shared.open(CompatibilityReport.submitPage)
        dismiss()
    }
}
