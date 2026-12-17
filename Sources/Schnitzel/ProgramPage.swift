//
//  ProgramPage.swift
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

/// A program's own page: a banner with Launch, then what applies to it.
/// Per-game graphics (Phase 6) and a preset's notes (Phase 5) get their sections here.
struct ProgramPage: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne

    var body: some View {
        let busy = model.busy[pfanne.id]
        let state = pfanne.prefixState
        VStack(spacing: 0) {
            ProgramBanner(program: program, pfanne: pfanne, canLaunch: state == .ready && busy == nil, busy: busy)
                .padding([.horizontal, .top], 20)
            Form {
                if state != .ready, busy == nil {
                    Label("This \(SchnitzelInfo.pfanneSingular) needs to be repaired before programs can run. Open its settings.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                Section("From its \(SchnitzelInfo.pfanneSingular)") {
                    LabeledContent {
                        Button("\(SchnitzelInfo.pfanneSingular) Settings") { model.selection = .pfanne(pfanne.id) }
                    } label: {
                        Text(pfanne.name)
                        Text(settingsSummary)
                    }
                }
                Section("Files") {
                    if let executable = program.executable {
                        LabeledContent(executable.lastPathComponent) {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([executable]) }
                        }
                    }
                    LabeledContent(lastStarted) {
                        Button("Show \(SchnitzelInfo.pfanneSingular)'s Latest Log") { model.showLatestLog(of: pfanne) }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden) // the same background as behind the banner
        }
        .navigationTitle(program.name)
        .navigationSubtitle(pfanne.name)
        .toolbar {
            ToolbarItem {
                Menu("More", systemImage: "ellipsis.circle") { ProgramMenuItems(program: program, pfanne: pfanne) }
            }
        }
    }

    private var settingsSummary: String {
        let settings = pfanne.settings
        return ["Graphics: \(pfanne.graphicsSummary)", settings.wine.windowsVersion.pretty(),
                settings.wine.enhancedSync == .none ? "Sync off" : settings.wine.enhancedSync.pretty(),
                "High Resolution Mode \(settings.wine.highResolutionMode ? "on" : "off")",
                "DLSS \(settings.metal.dlssEnabled ? "on" : "off")"].joined(separator: ", ")
    }

    private var lastStarted: String {
        guard let date = program.lastStarted else { return "Not started yet" }
        return "Last started \(date.formatted(.relative(presentation: .named)))"
    }
}

/// The big icon, name and Launch button, in the app icon's navy and gold.
private struct ProgramBanner: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne
    let canLaunch: Bool
    let busy: String?

    private static let navy = Color(red: 0.11, green: 0.153, blue: 0.282)
    private static let gold = Color(red: 0.965, green: 0.651, blue: 0.137)
    private static let quiet = Color(red: 0.765, green: 0.796, blue: 0.886)

    var body: some View {
        let state = model.state(of: program, in: pfanne)
        HStack(spacing: 24) {
            ProgramIconView(program: program, size: 112)
            VStack(alignment: .leading, spacing: 4) {
                Text(program.name)
                    .font(.title.bold())
                    .lineLimit(2)
                Text("\(program.isSteamGame ? "Steam game" : program.isLauncher ? "Launcher" : "Windows program") in the \(pfanne.name) \(SchnitzelInfo.pfanneSingular)")
                    .foregroundStyle(Self.quiet)
                HStack(spacing: 14) {
                    launchButton(state)
                    note(state)
                        .font(.callout)
                        .foregroundStyle(Self.quiet)
                }
                .padding(.top, 12)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.navy, in: .rect(cornerRadius: 18))
    }

    private func launchButton(_ state: AppModel.ProgramState) -> some View {
        let isStarting = if case .starting = state { true } else { false }
        let isEnabled = canLaunch && !isStarting
        return Button { Task { await model.launch(program, in: pfanne) } } label: {
            HStack(spacing: 8) {
                if isStarting {
                    ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
                    Text("Starting…")
                } else {
                    Image(systemName: "play.fill")
                    Text(state == .running ? "Open" : "Launch")
                }
            }
            .font(.title3.bold())
            .padding(.horizontal, 26)
            .padding(.vertical, 10)
            .foregroundStyle(isEnabled ? Color.black.opacity(0.85) : .white.opacity(0.75))
            .background(isEnabled ? Self.gold : .white.opacity(0.16), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .keyboardShortcut(.defaultAction)
    }

    @ViewBuilder
    private func note(_ state: AppModel.ProgramState) -> some View {
        if let busy {
            Text(busy)
        } else {
            switch state {
            case .idle:
                EmptyView()
            case .starting(let since):
                VStack(alignment: .leading) {
                    StartingTime(since: since, onlyTime: true)
                    if let hint = program.startingHint { Text(hint) }
                }
            case .running:
                ProgramStatusView(state: state)
            }
        }
    }
}
