//
//  InstallPage.swift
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

/// The Install screen: presets on the left with search, the chosen one's details on the
/// right, and installing any other file below them.
struct InstallPage: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: ChosenFile?
    @State private var search = ""
    @State private var selected: Recipe.ID?
    @State private var installing: Recipe?

    private struct ChosenFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Install") {}
            VStack(spacing: 20) {
                if model.recipes.recipes.isEmpty {
                    EmptyMessage(title: "No presets", text: "This copy of Schnitzel has no presets. Install from a file instead.") {}
                } else {
                    HStack(alignment: .top, spacing: 20) {
                        presetList.frame(width: 300)
                        if let recipe = selectedRecipe {
                            PresetDetail(recipe: recipe, canInstall: canInstallPresets) { installing = recipe }
                        } else {
                            EmptyMessage(title: "No preset found", text: "Try another name, or install from a file below.") {}
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                otherFileSection
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
        }
        .sheet(item: $chosen) { InstallSheet(file: $0.url) }
        .sheet(item: $installing) { PresetInstallSheet(recipe: $0) }
    }

    private var presetList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Icon(.search, size: 15).foregroundStyle(Palette.secondary)
                TextField("Search presets", text: $search, prompt: Text("Search, for example GTA"))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Palette.control, in: .capsule(style: .circular))
            .overlay { Capsule(style: .circular).strokeBorder(Palette.controlBorder) }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(matches) { recipe in
                        PresetRow(recipe: recipe, isSelected: recipe.id == selectedRecipe?.id) { selected = recipe.id }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var otherFileSection: some View {
        PageSection {
            HStack(spacing: 14) {
                Icon(.document, size: 28, stroke: 1.5).foregroundStyle(Palette.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Install something not listed").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text).frame(height: 19)
                    Text("Choose an installer or program you downloaded (.exe or .msi), then the \(SchnitzelInfo.pfanneSingular) to put it in.")
                        .font(.system(size: 12)).foregroundStyle(Palette.secondary).frame(minHeight: 16)
                }
                Spacer(minLength: 0)
                Button("Choose File…") { choose() }.buttonStyle(.primaryPill).disabled(!canInstall)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 14)
            if !canInstall {
                SettingRow(title: "First, download a Wine engine in Components.") {
                    Button("Open Components") { model.selection = .components }.buttonStyle(.pill)
                }
            }
        }
    }

    /// Games first, then launchers; while searching, those whose name, store or summary match.
    private var matches: [Recipe] {
        let text = search.trimmingCharacters(in: .whitespaces)
        let all = model.recipes.sorted
        guard !text.isEmpty else { return all }
        return all.filter { recipe in
            [recipe.name, recipe.store ?? "", recipe.summary].contains { $0.localizedCaseInsensitiveContains(text) }
        }
    }

    private var selectedRecipe: Recipe? {
        matches.first { $0.id == selected } ?? matches.first
    }

    /// A complete Pfanne to install into, or what it takes to make one.
    private var canInstall: Bool {
        model.canCreatePfanne || !model.pfannen.isEmpty
    }

    /// Presets always make a new Pfanne.
    private var canInstallPresets: Bool { model.canCreatePfanne }

    private func choose() {
        let url = ProgramPanel.choose(
            title: "Install a Windows program",
            message: "Choose an installer or program (.exe, .msi, .bat, .cmd, .lnk, .com).",
            prompt: "Choose")
        if let url { chosen = ChosenFile(url: url) }
    }
}

/// One preset in the list: its name, where it's from and its rating.
private struct PresetRow: View {
    let recipe: Recipe
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                HStack(spacing: 6) {
                    RatingLabel(rating: recipe.rating)
                    Text(recipe.kind == .launcher ? "Launcher" : recipe.store ?? "Game")
                        .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isSelected ? Palette.selection : .clear, in: .rect(cornerRadius: 8, style: .circular))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A preset's rating in words, in its color.
struct RatingLabel: View {
    let rating: Recipe.Rating

    var body: some View {
        Text(rating.pretty()).font(.system(size: 12, weight: .medium)).foregroundStyle(color)
    }

    private var color: Color {
        switch rating {
        case .works: return Palette.green
        case .worksWithExtraSteps: return Palette.amber
        case .doesntWork: return Palette.red
        case .notTested: return Palette.secondary
        }
    }
}

/// The chosen preset: what it does, its steps and notes, and the Install button.
private struct PresetDetail: View {
    @Environment(AppModel.self) private var model
    let recipe: Recipe
    let canInstall: Bool
    let install: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(recipe.name).font(.system(size: 20, weight: .bold)).foregroundStyle(Palette.text)
                        Spacer(minLength: 12)
                        Button("Install…", action: install).buttonStyle(.primaryPill)
                            .disabled(!canInstall || (recipe.needsD3DMetal && model.installed(.d3dMetal).isEmpty))
                    }
                    RatingLabel(rating: recipe.rating)
                    Text(recipe.summary).font(.system(size: 13)).foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !canInstall {
                    PageSection {
                        SettingRow(title: "First, download a Wine engine in Components.") {
                            Button("Open Components") { model.selection = .components }.buttonStyle(.pill)
                        }
                    }
                } else if recipe.needsD3DMetal && model.installed(.d3dMetal).isEmpty {
                    PageSection {
                        WarningRow("This preset uses D3DMetal, which you import yourself from Apple's Game Porting Toolkit.")
                        SettingRow(title: "Import D3DMetal in Components first.") {
                            Button("Open Components") { model.selection = .components }.buttonStyle(.pill)
                        }
                    }
                }
                PresetText(recipe: recipe, book: model.recipes)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// What a preset sets up, then its steps, notes and test details. Also on the page of a
/// Pfanne made from it.
struct PresetText: View {
    let recipe: Recipe
    let book: RecipeBook

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageSection(title: "Schnitzel sets up") {
                ForEach(setup, id: \.self) { Bullet(text: $0) }
            }
            if !recipe.steps.isEmpty {
                PageSection(title: "Then you") {
                    ForEach(Array(recipe.steps.enumerated()), id: \.offset) { Bullet(text: $0.element, number: $0.offset + 1) }
                }
            }
            if !recipe.notes.isEmpty {
                PageSection(title: "Good to know") {
                    ForEach(recipe.notes, id: \.self) { Bullet(text: $0) }
                }
            }
            Text(testedLine).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var setup: [String] {
        var lines = ["A new \(SchnitzelInfo.pfanneSingular) with " + settingsSummary]
        for (launcher, _) in book.installers(for: recipe) {
            lines.append("Installs \(launcher.name)" + (launcher.installer?.startAfterInstall == true ? " and starts it" : ""))
        }
        return lines
    }

    private var settingsSummary: String {
        let settings = recipe.settings
        var parts = [(settings.windowsVersion ?? .win10).pretty()]
        if let graphics = settings.graphics { parts.append("graphics \(graphics.pretty())") }
        if let sync = settings.sync { parts.append("sync \(sync.pretty())") }
        if let value = settings.highResolutionMode { parts.append("High Resolution Mode \(value ? "on" : "off")") }
        if let value = settings.dlss { parts.append("DLSS \(value ? "on" : "off")") }
        if let value = settings.forceVSync { parts.append("Force VSync \(value ? "on" : "off")") }
        if let value = settings.metalHud { parts.append("Metal HUD \(value ? "on" : "off")") }
        return parts.formatted(.list(type: .and))
    }

    private var testedLine: String {
        let tested = recipe.tested
        guard let date = tested.date else { return "Not tested yet." }
        let details = [tested.engine, tested.graphics, tested.mac].compactMap { $0 }
        return "Tested on \(date)" + (details.isEmpty ? "" : " with \(details.joined(separator: ", "))") + "."
    }
}

/// A line of text in a box, with a dot or a number in front.
private struct Bullet: View {
    let text: String
    var number: Int?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(number.map { "\($0)." } ?? "•").font(.system(size: 13)).foregroundStyle(Palette.secondary)
                .frame(minWidth: 14, alignment: .trailing)
            Text(text).font(.system(size: 13)).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
    }
}

/// Asks for the new Pfanne's name, then installs the preset into it.
private struct PresetInstallSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    @State private var name = ""

    var body: some View {
        let engine = model.canCreatePfanne ? model.preferred(.engine)?.version : nil
        let needsD3DMetal = recipe.needsD3DMetal && model.installed(.d3dMetal).isEmpty
        DesignSheet(title: "Install \(recipe.name)") {
            PageSection {
                SettingRow(title: "New \(SchnitzelInfo.pfanneSingular)") {
                    DesignField(title: "Name", prompt: recipe.name, text: $name)
                }
                if nameInUse { WarningRow("A \(SchnitzelInfo.pfanneSingular) with this name already exists.") }
                if hasBadCharacters { WarningRow("A name can't contain / : or \\.") }
                if needsD3DMetal { WarningRow("Import D3DMetal in Components first: this preset uses it.") }
            }
            let launchers = model.recipes.installers(for: recipe).map(\.recipe.name)
            Text(launchers.isEmpty
                 ? "Schnitzel makes the \(SchnitzelInfo.pfanneSingular) with the preset's settings."
                 : "Schnitzel makes the \(SchnitzelInfo.pfanneSingular) with the preset's settings, then downloads and installs \(launchers.formatted(.list(type: .and))) from \(launchers.count == 1 ? "its maker" : "their makers"). Its page shows what to do next.")
                .font(.system(size: 12)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Cancel") { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Install") {
                let model = model, recipe = recipe, name = finalName
                if let engine { Task { await model.install(recipe, name: name, engine: engine) } }
                dismiss()
            }
            .buttonStyle(.primaryPill)
            .keyboardShortcut(.defaultAction)
            .disabled(engine == nil || nameInUse || hasBadCharacters || needsD3DMetal || finalName.isEmpty)
        }
        // Folder names can't have a colon ("Halo: The Master Chief Collection").
        .onAppear { name = recipe.name.replacingOccurrences(of: ":", with: "") }
    }

    private var finalName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var nameInUse: Bool {
        model.pfannen.contains { $0.name.caseInsensitiveCompare(finalName) == .orderedSame }
    }

    private var hasBadCharacters: Bool {
        finalName.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\")) != nil || finalName.hasPrefix(".")
    }
}

/// Asks which Pfanne a file goes in, then runs it there.
private struct InstallSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let file: URL
    /// Nil: a new Pfanne.
    @State private var destination: Pfanne.ID?
    @State private var name = ""

    var body: some View {
        let engine = model.canCreatePfanne ? model.preferred(.engine)?.version : nil
        DesignSheet(title: "Install") {
            PageSection {
                SettingRow(title: "File") {
                    Text(file.lastPathComponent).font(.system(size: 13)).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
                }
                SettingRow(title: "Install in") {
                    PopUp(title: "Install in", selection: $destination,
                          options: (engine == nil ? [] : [(nil, "New \(SchnitzelInfo.pfanneSingular)")]) + model.pfannen.map { (Optional($0.id), $0.name) })
                }
                if destination == nil {
                    SettingRow(title: "Name") { DesignField(title: "Name", prompt: "For example: Rockstar", text: $name) }
                    if nameInUse { WarningRow("A \(SchnitzelInfo.pfanneSingular) with this name already exists.") }
                    if model.installed(.libraries).isEmpty && model.needsLibraries(engine: engine) {
                        WarningRow("No runtime libraries installed: text, HTTPS, Vulkan and controllers won't work. Download them in Components first.")
                    }
                } else if let destination, let pfanne = model.pfanne(destination) {
                    if model.busy[destination] != nil {
                        WarningRow("Something is being started or set up in this \(SchnitzelInfo.pfanneSingular). Wait a moment.")
                    } else if !pfanne.isPrefixCreated {
                        WarningRow("This \(SchnitzelInfo.pfanneSingular) needs to be repaired first. Open its page and click Repair.")
                    }
                }
            }
            if destination == nil {
                Text("Windows 10 and the default version of every component. You can change all of this later.")
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Button("Cancel") { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Install") {
                install(engine: engine)
                dismiss()
            }
            .buttonStyle(.primaryPill)
            .keyboardShortcut(.defaultAction)
            .disabled(!canInstall(engine: engine))
        }
        .onAppear { if engine == nil { destination = model.pfannen.first?.id } }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var nameInUse: Bool {
        model.pfannen.contains { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
    }

    private func canInstall(engine: String?) -> Bool {
        if let destination {
            return model.pfanne(destination)?.isPrefixCreated == true && model.busy[destination] == nil
        }
        return engine != nil && !trimmedName.isEmpty && !nameInUse
    }

    private func install(engine: String?) {
        let model = model, file = file, name = trimmedName
        if let destination, let pfanne = model.pfanne(destination) {
            model.selection = .pfanne(destination)
            Task { await model.run(file, in: pfanne) }
        } else if let engine {
            Task {
                // Shows its own error, and leaves nothing behind, if it can't be set up.
                guard let pfanne = await model.createPfanne(name: name, engine: engine) else { return }
                await model.run(file, in: pfanne)
            }
        }
    }
}
