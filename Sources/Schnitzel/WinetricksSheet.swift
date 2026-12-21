//
//  WinetricksSheet.swift
//  Schnitzel
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import SchnitzelKit
import SwiftUI

/// Picks Windows extras for Winetricks to install in a Pfanne: runtimes, fonts, settings.
struct WinetricksSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let pfanne: Pfanne
    @State private var category = Winetricks.Category.dlls
    @State private var search = ""
    @State private var chosen: [String] = []

    var body: some View {
        DesignSheet(title: "Install extras in \(pfanne.name)") {
            Text("Winetricks downloads these from their makers (mostly Microsoft) and installs them. Install only what a game needs: extras can also change how other programs in this \(SchnitzelInfo.pfanneSingular) run.")
                .font(.system(size: 12)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            Segments(title: "Kind", selection: $category, options: Winetricks.Category.allCases.map { ($0, $0.pretty()) })
            HStack(spacing: 8) {
                Icon(.search, size: 15).foregroundStyle(Palette.secondary)
                TextField("Search extras", text: $search, prompt: Text("Search, for example vcrun or arial"))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Palette.control, in: .capsule(style: .circular))
            .overlay { Capsule(style: .circular).strokeBorder(Palette.controlBorder) }
            PageSection {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { verb in
                            VerbRow(verb: verb, isChosen: chosen.contains(verb.name)) { toggle(verb.name) }
                        }
                    }
                }
                .frame(height: 300)
            }
            if !chosen.isEmpty {
                Text("Chosen: \(chosen.joined(separator: ", "))")
                    .font(.system(size: 12)).foregroundStyle(Palette.text).lineLimit(2).truncationMode(.middle)
            }
        } buttons: {
            Button("Cancel") { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button(chosen.count > 1 ? "Install \(chosen.count)" : "Install") {
                let model = model, pfanne = pfanne, verbs = chosen
                Task { await model.installWithWinetricks(verbs, in: pfanne) }
                dismiss()
            }
            .buttonStyle(.primaryPill)
            .keyboardShortcut(.defaultAction)
            .disabled(chosen.isEmpty)
        }
    }

    /// The kind's extras; while searching, those whose name or title match, in any kind.
    private var matches: [Winetricks.Verb] {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return model.winetricksVerbs.filter { $0.category == category } }
        return model.winetricksVerbs.filter {
            $0.name.localizedCaseInsensitiveContains(text) || $0.title.localizedCaseInsensitiveContains(text)
        }
    }

    /// Kept in the order chosen: Winetricks installs them in that order.
    private func toggle(_ name: String) {
        if let index = chosen.firstIndex(of: name) { chosen.remove(at: index) } else { chosen.append(name) }
    }
}

/// A box with a tick, in the design's colors.
private struct CheckBox: View {
    let isOn: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .circular)
            .fill(isOn ? Palette.accent : Palette.control)
            .overlay { RoundedRectangle(cornerRadius: 4, style: .circular).strokeBorder(isOn ? Palette.accent : Palette.controlBorder) }
            .overlay { if isOn { Icon(.check, size: 12, stroke: 2.6).foregroundStyle(.white) } }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

private struct VerbRow: View {
    let verb: Winetricks.Verb
    let isChosen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                CheckBox(isOn: isChosen).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verb.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                    Text(details).font(.system(size: 12)).foregroundStyle(Palette.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 7)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var details: String {
        let made = [verb.publisher, verb.year].compactMap { $0 }.joined(separator: ", ")
        return made.isEmpty ? verb.title : "\(verb.title) (\(made))"
    }
}
