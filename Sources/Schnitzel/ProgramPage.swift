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
struct ProgramPage: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne
    @State private var editingVariables = false
    @State private var reporting = false

    var body: some View {
        let busy = model.busy[pfanne.id]
        let state = pfanne.prefixState
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ProgramBanner(program: program, pfanne: pfanne, canLaunch: state == .ready && busy == nil, busy: busy)
                    .contextMenu { ProgramContextMenu(program: program, pfanne: pfanne) }
                if !program.isLauncher, let executable = program.executable {
                    PageSection(title: program.isSteamGame ? "This game" : "This program") {
                        graphicsRow(executable.lastPathComponent)
                        if model.offersFastMath(for: program, in: pfanne) { fastMathRow(executable.lastPathComponent) }
                        ownRows(executable.lastPathComponent)
                    }
                    .sheet(isPresented: $editingVariables) {
                        VariablesSheet(program: program, file: executable.lastPathComponent, pfanne: pfanne)
                    }
                }
                PageSection(title: "From its \(SchnitzelInfo.pfanneSingular)") {
                    SettingRow(title: settingsSummary) {
                        Button("\(SchnitzelInfo.pfanneSingular) Settings") { model.selection = .pfanne(pfanne.id) }.buttonStyle(.pill)
                    }
                    if state != .ready, busy == nil {
                        WarningRow("This \(SchnitzelInfo.pfanneSingular) needs to be repaired before programs can run. Open its settings.")
                    }
                }
                if !program.isLauncher, program.executable != nil {
                    PageSection(title: "Does it work?") {
                        SettingRow(title: "Compatibility report", note: "Makes a preset from these settings, so others can use them.") {
                            Button("Make Report…") { reporting = true }.buttonStyle(.pill)
                        }
                    }
                    .sheet(isPresented: $reporting) { ReportSheet(program: program, pfanne: pfanne) }
                }
                PageSection(title: "Files") {
                    if let executable = program.executable {
                        SettingRow(title: executable.lastPathComponent) {
                            Button { NSWorkspace.shared.activateFileViewerSelecting([executable]) } label: { PillLabel("Show in Finder", .folder) }
                                .buttonStyle(.pill)
                        }
                    }
                    SettingRow(title: lastStarted) {
                        Button { model.showLatestLog(of: pfanne) } label: { PillLabel("Show Log", .document) }
                            .buttonStyle(.pill)
                            .help("Show the log of the last program that ran in this \(SchnitzelInfo.pfanneSingular)")
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        // This page has no title bar; the strip above the banner stands in for it.
        .overlay(alignment: .top) { WindowDragArea().frame(height: 24) }
    }

    /// Which graphics this program uses: automatic, or the user's choice for it alone.
    private func graphicsRow(_ file: String) -> some View {
        let settings = pfanne.settings, choice = settings.graphicsChoice(for: file)
        let inUse = model.graphics(of: program, in: pfanne)
        // Everything in such a Pfanne already draws with DXVK.
        let isAllDXVK = settings.graphics.layer == .dxvk
        let hasDXVK = settings.pins.dxvk != nil
        let kind = program.isSteamGame ? "game" : "program"
        let own = model.ownGraphics(of: program, in: pfanne) ?? "\(SchnitzelInfo.pfanneSingular)'s own"
        let usesLegacyMetal = inUse == ComponentKind.legacyMetal.displayName
        let note: String? = if inUse == nil { "A component is missing. Open the \(SchnitzelInfo.pfanneSingular)'s settings." }
            else if choice == .legacyMetal, settings.pins.legacyMetal == nil {
                "LegacyMetal isn't chosen in this \(SchnitzelInfo.pfanneSingular). Pick a version under Versions."
            }
            else if choice == .legacyMetal, program.isSteamGame, !settings.legacyMetalReachesSteamGames {
                "Steam starts this game, and LegacyMetal then needs a newer engine (26.3.0-12)."
            }
            else if choice == .legacyMetal { "For games with DirectX 1 to 9, DirectDraw or Glide. If something looks wrong, choose \(own) and report it." }
            else if isAllDXVK { "Chosen for the whole \(SchnitzelInfo.pfanneSingular)." }
            else if choice == .dxvk, !hasDXVK { "DXVK isn't installed in this \(SchnitzelInfo.pfanneSingular)." }
            else if choice == nil, usesLegacyMetal { "This \(kind) is for DirectX 1 to 9, DirectDraw or Glide, so it gets LegacyMetal. If something looks wrong, choose \(own) and report it." }
            else if choice == .dxmt, !settings.canGiveDXMTToPrograms { "DXMT for a single \(kind) needs a version of it and engine 26.3.0-12 or newer." }
            else if choice == nil, settings.graphics.layer != .dxmt, inUse == ComponentKind.dxmt.displayName { "This \(kind) is for DirectX 10 or 11, so it gets DXMT." }
            else if choice == nil, inUse == "DXVK" { "This \(kind) is for DirectX 10. It gets DXVK, because DXMT isn't possible in this \(SchnitzelInfo.pfanneSingular)." }
            else { nil }
        return SettingRow(title: "Graphics", note: note) {
            // With a choice made, the menu itself says it.
            if let inUse, choice == nil || (isAllDXVK && choice != .legacyMetal) || (note != nil && choice != .legacyMetal) { Text("Using \(inUse)").font(.system(size: 13)).foregroundStyle(Palette.secondary) }
            if usesLegacyMetal {
                Button("Report a Problem") { NSWorkspace.shared.open(LegacyMetalImport.reportPage) }.buttonStyle(.pill)
            }
            let offersLegacyMetal = choice == .legacyMetal || model.offersLegacyMetal(for: program, in: pfanne)
            let offersDXMT = choice == .dxmt || settings.graphics.layer != .dxmt && settings.canGiveDXMTToPrograms
            let options = graphicsOptions(choice: choice, own: own, isAllDXVK: isAllDXVK, hasDXVK: hasDXVK,
                                          offersLegacyMetal: offersLegacyMetal, offersDXMT: offersDXMT)
            if !isAllDXVK || offersLegacyMetal {
                if choice != nil {
                    Button("Reset to Auto") { setChoice(nil, for: file) }.buttonStyle(.pill)
                }
                PopUp(title: "Graphics", selection: Binding(get: { choice }, set: { setChoice($0, for: file) }),
                      options: options)
                    .help("Auto uses LegacyMetal for DirectX 1 to 9, DirectDraw and Glide, DXMT for DirectX 10 and 11, and D3DMetal for DirectX 12. DXVK and WineD3D are the fallbacks.")
            }
        }
    }

    private func graphicsOptions(choice: ProgramGraphics?, own: String, isAllDXVK: Bool, hasDXVK: Bool,
                                 offersLegacyMetal: Bool, offersDXMT: Bool) -> [(value: ProgramGraphics?, name: String)] {
        var options: [(value: ProgramGraphics?, name: String)] = [(nil, "Auto")]
        if !isAllDXVK {
            options.append((.own, own))
        } else if choice == .own {
            options.append((.own, "\(SchnitzelInfo.pfanneSingular)'s own"))
        }
        if offersDXMT { options.append((.dxmt, ComponentKind.dxmt.displayName)) }
        if offersLegacyMetal { options.append((.legacyMetal, ComponentKind.legacyMetal.displayName)) }
        if !isAllDXVK && hasDXVK || choice == .dxvk { options.append((.dxvk, "DXVK")) }
        return options
    }

    /// Faster x87 for old 32-bit games. The page doesn't say how; that depends on the engine.
    private func fastMathRow(_ file: String) -> some View {
        SettingRow(title: "Faster math", note: "Helps old games that lag or crackle. Turn it off if this one misbehaves.") {
            Toggle("Faster math", isOn: Binding(
                get: { model.hasFastMath(file, in: pfanne) },
                set: { isOn in model.update(pfanne) { $0.setFastMath(isOn, for: file) } }
            )).toggleStyle(DesignSwitch())
        }
    }

    /// The Pfanne's switches for this program alone, and any other environment variables.
    @ViewBuilder
    private func ownRows(_ file: String) -> some View {
        let settings = pfanne.settings
        if program.isSteamGame, !settings.environmentReachesSteamGames {
            // Steam starts the game and would pass on its own variables.
            SettingRow(title: "Own DLSS, VSync and Metal HUD", note: "Steam starts this game, and that needs a newer engine (26.3.0-14).") {}
        } else {
            if settings.pins.d3dMetal != nil { ownSwitch("DLSS", \.dlss, pfannes: settings.metal.dlssEnabled, file) }
            let own = settings.ownSettings(of: file).vSync
            SettingRow(title: "Force VSync", note: own == .half ? "An even 30 frames per second on a 60 Hz display. Meant for games that can't hold the full rate." : nil) {
                PopUp(title: "Force VSync", selection: Binding(
                    get: { own }, set: { value in model.update(pfanne) { $0.changeSettings(of: file) { $0.vSync = value } } }
                ), options: [(nil, "As in the \(SchnitzelInfo.pfanneSingular) (\(settings.metal.vSync.pretty().lowercased()))")]
                    + ForcedVSync.offered(in: settings, chosen: own).map { ($0, $0.pretty()) })
            }
            ownSwitch("Metal HUD", \.metalHud, pfannes: settings.metal.metalHud, file)
            let names = settings.ownSettings(of: file).environment?.keys.sorted() ?? []
            SettingRow(title: "Environment variables", note: names.isEmpty ? nil : names.joined(separator: ", ")) {
                Button("Edit…") { editingVariables = true }.buttonStyle(.pill)
            }
        }
    }

    private func ownSwitch(_ title: String, _ keyPath: WritableKeyPath<ProgramSettings, Bool?>, pfannes: Bool, _ file: String) -> some View {
        SettingRow(title: title) {
            PopUp(title: title, selection: Binding(
                get: { pfanne.settings.ownSettings(of: file)[keyPath: keyPath] },
                set: { value in model.update(pfanne) { $0.changeSettings(of: file) { $0[keyPath: keyPath] = value } } }
            ), options: [(nil, "As in the \(SchnitzelInfo.pfanneSingular) (\(pfannes ? "on" : "off"))"), (true, "On"), (false, "Off")])
        }
    }

    private func setChoice(_ choice: ProgramGraphics?, for file: String) {
        model.setGraphicsChoice(choice, for: file, in: pfanne)
    }

    private var settingsSummary: String {
        let settings = pfanne.settings
        let layer = "\(settings.graphics.layer.pretty()) graphics"
        return [layer, settings.wine.windowsVersion.pretty(),
                settings.wine.enhancedSync == .none ? "Sync off" : settings.wine.enhancedSync.pretty(),
                "High Resolution Mode \(settings.wine.highResolutionMode ? "on" : "off")",
                "DLSS \(settings.metal.dlssEnabled ? "on" : "off")"].joined(separator: ", ")
    }

    private var lastStarted: String {
        guard let date = program.lastStarted else { return "Not started yet" }
        return "Last started \(date.formatted(.relative(presentation: .named)))"
    }
}

extension ForcedVSync {
    /// Half only where the engine can do it, or where it's already chosen.
    static func offered(in settings: PfanneSettings, chosen: ForcedVSync? = nil) -> [ForcedVSync] {
        allCases.filter { $0 != .half || settings.canHalveVSync || settings.metal.vSync == .half || chosen == .half }
    }
}

/// A program's own environment variables, one per line.
private struct VariablesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let program: InstalledProgram
    let file: String
    let pfanne: Pfanne
    @State private var text = ""

    var body: some View {
        let (variables, refused) = ProgramEnvironment.parse(text)
        DesignSheet(title: "Environment variables for \(program.name)") {
            Text("One per line, for example DXVK_HUD=fps. Nothing after the = removes a variable. They take effect the next time it starts; if a launcher such as Steam starts it, quit the launcher first.")
                .font(.system(size: 12)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            PageSection {
                TextEditor(text: $text)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Palette.text)
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
                    .padding(10)
                    .frame(height: 180)
                    .accessibilityLabel("Environment variables")
            }
            if let line = refused.first {
                Text("“\(line)” can't be used. It has to be NAME=value, and names Wine and Schnitzel need themselves aren't possible.")
                    .font(.system(size: 12)).foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Button("Cancel") { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button("Save") {
                model.update(pfanne) { $0.changeSettings(of: file) { $0.environment = variables.isEmpty ? nil : variables } }
                dismiss()
            }
            .buttonStyle(.primaryPill)
            .disabled(!refused.isEmpty)
        }
        .onAppear { text = ProgramEnvironment.text(pfanne.settings.ownSettings(of: file).environment ?? [:]) }
    }
}

/// The big icon, name and Launch button, in the app icon's navy and gold.
private struct ProgramBanner: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let pfanne: Pfanne
    let canLaunch: Bool
    let busy: String?

    var body: some View {
        let state = model.state(of: program, in: pfanne)
        HStack(spacing: 28) {
            ProgramIconView(program: program, size: 144)
            VStack(alignment: .leading, spacing: 6) {
                Text(program.name)
                    .font(.system(size: 30, weight: .bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .padding(.vertical, -0.75) // the drawing's line height
                    .accessibilityAddTraits(.isHeader)
                Text("\(program.kindName) in the \(pfanne.name) \(SchnitzelInfo.pfanneSingular)")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.bannerText)
                    .frame(height: 19)
                    .padding(.bottom, 14)
                HStack(spacing: 14) {
                    launchButton(state)
                    note(state).font(.system(size: 13)).foregroundStyle(Palette.bannerText)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 36)
        .frame(height: 224)
        .background {
            ZStack {
                Palette.banner
                if let file = program.banner { BannerPicture(file: file) }
            }
            .clipShape(.rect(cornerRadius: 20, style: .circular))
        }
    }

    @ViewBuilder
    private func launchButton(_ state: AppModel.ProgramState) -> some View {
        if case .starting = state {
            HStack(spacing: 10) {
                Spinner(size: 16)
                Text("Starting…")
            }
            .font(.system(size: 16, weight: .bold))
            .padding(.horizontal, 28)
            .frame(height: 46)
            .background(Palette.bannerBusy, in: .capsule(style: .circular))
        } else {
            Button { Task { await model.launch(program, in: pfanne) } } label: {
                HStack(spacing: 10) {
                    Icon(.play, size: 17)
                    Text(state.isActive ? "Open" : "Launch")
                }
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Palette.onGold)
                .padding(.horizontal, 34)
                .frame(height: 46)
                .background(Palette.gold, in: .capsule(style: .circular))
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .opacity(canLaunch ? 1 : 0.5)
            .disabled(!canLaunch)
            .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder
    private func note(_ state: AppModel.ProgramState) -> some View {
        if let busy {
            Text(busy)
        } else {
            switch state {
            case .idle: EmptyView()
            case .starting(let since):
                StartingTime(since: since, suffix: program.isSteamGame ? ". Steam opens first\nand may ask what to start. Answer it there."
                             : program.isLauncher ? ". Its window\ncan take 20 seconds or more." : "")
            case .running: RunningLabel().environment(\.colorScheme, .dark)
            case .stopping: Text("Stopping…")
            }
        }
    }
}

/// Steam's picture of a game, darker towards the left so the text on it stays readable.
private struct BannerPicture: View {
    let file: URL
    @State private var picture: NSImage?

    var body: some View {
        Color.clear
            .overlay {
                if let picture {
                    Image(nsImage: picture).resizable().interpolation(.high).scaledToFill()
                }
            }
            .clipped()
            .overlay {
                if picture != nil {
                    LinearGradient(stops: [.init(color: Palette.banner.opacity(0.94), location: 0),
                                           .init(color: Palette.banner.opacity(0.8), location: 0.45),
                                           .init(color: Palette.banner.opacity(0.1), location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                }
            }
            .accessibilityHidden(true)
            .task(id: file) { picture = await Self.load(file) }
    }

    /// At most as large as the banner gets on a Retina display; Steam's own files aren't larger.
    private static func load(_ file: URL) async -> NSImage? {
        await Task.detached(priority: .userInitiated) {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 3840,
                           kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
            return NSImage(cgImage: image, size: .zero)
        }.value
    }
}
