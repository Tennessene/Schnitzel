//
//  Design.swift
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
import SwiftUI

// The look Anston chose (SCHNITZEL_PLAN.md, Phase 4): every size and color here is the one
// from the design drawing. The controls are real SwiftUI controls with their own styles, so
// the keyboard, VoiceOver and menus work as everywhere on the Mac.

/// The design's colors, light and dark.
enum Palette {
    static let window = color(0xf5f5f7, 0x1e1e20)
    static let box = color(0xffffff, 0x2a2a2d)
    static let sidebar = color(0xe9e9ee, 0x27272b)
    static let text = color(0x1d1d1f, 0xf5f5f7)
    static let secondary = color(0x62626a, 0xaeaeb6)
    static let separator = color(0xdcdce1, 0x3d3d42)
    static let control = color(0xffffff, 0x3a3a3f)
    static let controlBorder = color(0xc9c9d0, 0x505057)
    static let accent = color(0x0068d6, 0x0a6ae0)
    static let accentText = color(0x0060c7, 0x6db3ff)
    static let selection = color(0xd3d3db, 0x45454c)
    static let green = color(0x1b7430, 0x5bd67c)
    static let amber = color(0x8a4f00, 0xffbd5c)
    static let red = color(0xb8231a, 0xff8d85)
    /// Behind white text.
    static let destructive = color(0xb8231a, 0xc4332a)
    static let switchOff = color(0xc4c4cb, 0x5c5c64)
    static let chip = color(0xececf1, 0x38383d)
    static let segment = color(0xffffff, 0x6a6a72)

    static let banner = color(0x1c2748, 0x1a2440)
    static let bannerText = color(0xc3cbe2, 0xc3cbe2)
    static let bannerBusy = color(0x3a4669, 0x3a4669)
    static let gold = color(0xf6a623, 0xf6a623)
    static let onGold = color(0x1d1d1f, 0x1d1d1f)

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        func make(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let colors = (light: make(light), dark: make(dark))
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? colors.dark : colors.light })
    }
}

// MARK: Icons

/// The design's line icons, drawn on a 24-point grid.
enum Glyph: String {
    case pan = #"<circle cx="10" cy="14" r="7"/><path d="M15 9l6-6"/>"#
    case plus = #"<path d="M12 5v14M5 12h14"/>"#
    case play = #"<path d="M7 4.5v15l12-7.5z" fill="black"/>"#
    case folder = #"<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>"#
    case document = #"<path d="M6 3h8l4 4v14H6zM9 12h6M9 16h6"/>"#
    case close = #"<path d="M6 6l12 12M18 6L6 18"/>"#
    case stop = #"<rect x="6" y="6" width="12" height="12" rx="2" fill="black"/>"#
    case box = #"<path d="M4 8l8-4 8 4v8l-8 4-8-4zM4 8l8 4 8-4M12 12v8"/>"#
    case install = #"<path d="M12 4v11M7 11l5 5 5-5M5 20h14"/>"#
    case more = #"<circle cx="6" cy="12" r="1.4" fill="black"/><circle cx="12" cy="12" r="1.4" fill="black"/><circle cx="18" cy="12" r="1.4" fill="black"/>"#
    case chevronRight = #"<path d="M9 6l6 6-6 6"/>"#
    case chevronDown = #"<path d="M6 9l6 6 6-6"/>"#
    case upDown = #"<path d="M8 10l4-4 4 4M8 14l4 4 4-4"/>"#
    case search = #"<circle cx="11" cy="11" r="6"/><path d="M16 16l4 4"/>"#
    case note = #"<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 7.6v.2"/>"#
    case wait = #"<path d="M12 3a9 9 0 1 0 9 9"/>"#
    case check = #"<path d="M6 12.5l4 4 8-9"/>"#
}

/// A line icon in the current foreground color.
struct Icon: View {
    let glyph: Glyph
    var size: CGFloat = 16
    var stroke: Double = 1.8

    init(_ glyph: Glyph, size: CGFloat = 16, stroke: Double = 1.8) {
        self.glyph = glyph
        self.size = size
        self.stroke = stroke
    }

    var body: some View {
        Image(nsImage: Self.image(glyph, size: size, stroke: stroke))
            .renderingMode(.template)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    @MainActor private static var images: [String: NSImage] = [:]

    @MainActor private static func image(_ glyph: Glyph, size: CGFloat, stroke: Double) -> NSImage {
        let key = "\(glyph)|\(size)|\(stroke)"
        if let image = images[key] { return image }
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="\(size)" height="\(size)" viewBox="0 0 24 24" fill="none" stroke="black" \
            stroke-width="\(stroke)" stroke-linecap="round" stroke-linejoin="round">\(glyph.rawValue)</svg>
            """
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        image.size = NSSize(width: size, height: size)
        image.isTemplate = true
        images[key] = image
        return image
    }
}

/// The open ring that shows something is starting. Turns, unless the user asked for less motion.
struct Spinner: View {
    var size: CGFloat = 13
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            Icon(.wait, size: size, stroke: 2.6)
        } else {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                Icon(.wait, size: size, stroke: 2.6)
                    .rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
            }
        }
    }
}

// MARK: Buttons

/// The pill buttons.
struct PillStyle: ButtonStyle {
    enum Kind { case normal, primary, destructive }

    var kind = Kind.normal

    func makeBody(configuration: Configuration) -> some View { Pill(kind: kind, configuration: configuration) }

    /// A view of its own: only views are redrawn when `isEnabled` changes. Read in the style
    /// itself, a button could stay gray after it was enabled.
    private struct Pill: View {
        let kind: Kind
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let isFilled = kind != .normal && isEnabled
            let fill = kind == .destructive ? Palette.destructive : Palette.accent
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 14)
                .frame(height: 30)
                .foregroundStyle(isFilled ? Color.white : isEnabled ? Palette.text : Palette.secondary)
                .background(isFilled ? fill : isEnabled ? Palette.control : Palette.chip, in: .capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(isFilled ? fill : isEnabled ? Palette.controlBorder : Palette.separator) }
                .contentShape(.capsule(style: .circular))
                .brightness(configuration.isPressed ? -0.08 : 0)
        }
    }
}

/// For menus: just the label. The plain style dims it while the menu is open and doesn't
/// always undo that afterwards, so a chosen value looked disabled.
private struct MenuLabelStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

extension ButtonStyle where Self == PillStyle {
    static var pill: PillStyle { PillStyle() }
    static var primaryPill: PillStyle { PillStyle(kind: .primary) }
    static var destructivePill: PillStyle { PillStyle(kind: .destructive) }
}

/// An icon and a title as the pill buttons show them.
struct PillLabel: View {
    let title: String
    let glyph: Glyph

    init(_ title: String, _ glyph: Glyph) {
        self.title = title
        self.glyph = glyph
    }

    var body: some View {
        HStack(spacing: 6) {
            Icon(glyph, size: 13)
            Text(title)
        }
    }
}

/// The round "…" button with a menu.
struct MoreMenu<Items: View>: View {
    let label: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: {
            Icon(.more, size: 17)
                .foregroundStyle(Palette.secondary)
                .frame(width: 30, height: 30)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(MenuLabelStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(label)
        .help(label)
    }
}

// MARK: Settings controls

/// The design's switch.
struct DesignSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Switch(configuration: configuration) }

    private struct Switch: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            Button { configuration.isOn.toggle() } label: {
                Circle()
                    .fill(.white)
                    .frame(width: 18, height: 18)
                    .padding(2)
                    .frame(width: 38, height: 22, alignment: configuration.isOn ? .trailing : .leading)
                    .background(configuration.isOn ? Palette.accent : Palette.switchOff, in: .capsule(style: .circular))
                    .contentShape(.capsule(style: .circular))
                    .animation(.easeOut(duration: 0.15), value: configuration.isOn)
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.5)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        }
    }
}

/// A pop-up menu to choose one of several values.
struct PopUp<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, name: String)]

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { Text($0.name).tag($0.value) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            PopUpLabel(text: options.first { $0.value == selection }?.name ?? "")
        }
        .menuStyle(.button)
        .buttonStyle(MenuLabelStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue(options.first { $0.value == selection }?.name ?? "")
    }
}

private struct PopUpLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 300)
                .fixedSize()
            Icon(.upDown, size: 13).foregroundStyle(Palette.secondary)
        }
        .padding(.leading, 13)
        .padding(.trailing, 9)
        .frame(height: 28)
        .background(Palette.control, in: .rect(cornerRadius: 8, style: .circular))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .circular).strokeBorder(Palette.controlBorder) }
        .contentShape(.rect)
    }
}

/// A few values next to each other, one of them chosen.
struct Segments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, name: String)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.name)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, 14)
                        .frame(height: 26)
                        .background(isSelected ? Palette.segment : .clear, in: .rect(cornerRadius: 7, style: .circular))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Palette.separator, in: .rect(cornerRadius: 9, style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

// MARK: Layout

/// A page's title bar, with its buttons on the right.
struct PageHeader<Buttons: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            bar
            Palette.separator.frame(height: 1)
        }
    }

    private var bar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(Palette.text).frame(height: 23).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(Palette.secondary).frame(height: 16) }
            }
            .lineLimit(1)
            .allowsHitTesting(false) // so the window can be moved by its title
            Spacer(minLength: 0)
            HStack(spacing: 8) { buttons }
        }
        .padding(.leading, 28)
        .padding(.trailing, 20)
        .frame(height: 60)
        .background(WindowDragArea())
    }
}

/// A heading with a box of rows under it.
struct PageSection<Rows: View>: View {
    var title: String?
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .frame(height: 20.25)
                    .padding(.horizontal, 2)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { DividedRows { rows } }
                .padding(.vertical, 1)
                .background(Palette.box, in: .rect(cornerRadius: 12, style: .circular))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .circular).strokeBorder(Palette.separator) }
        }
    }
}

/// Puts a line between rows.
private struct DividedRows<Rows: View>: View {
    @ViewBuilder let rows: Rows

    var body: some View {
        _VariadicView.Tree(Layout()) { rows }
    }

    private struct Layout: _VariadicView_MultiViewRoot {
        func body(children: _VariadicView.Children) -> some View {
            ForEach(children) { child in
                if child.id != children.first?.id {
                    Palette.separator.frame(height: 1).padding(.horizontal, 15)
                }
                child
            }
        }
    }
}

/// One row of a box: a name, perhaps a note under it, and controls on the right.
struct SettingRow<Controls: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(Palette.text).frame(minHeight: 17.5)
                if let note { Text(note).font(.system(size: 12)).foregroundStyle(Palette.secondary).frame(minHeight: 16) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
            Spacer(minLength: 0)
            HStack(spacing: 8) { controls }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 6)
        .frame(minHeight: 42)
    }
}

/// A row that points out a problem.
struct WarningRow: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(spacing: 8) {
            Icon(.note, size: 16, stroke: 2.1)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Palette.amber)
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
    }
}

/// A sheet in the design's look: a title, boxes, and buttons at the bottom right.
struct DesignSheet<Content: View, Buttons: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            content
            HStack(spacing: 8) {
                Spacer()
                buttons
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(Palette.window)
    }
}

extension View {
    /// A question or message in the design's look, instead of macOS's own alert.
    func designDialog<Buttons: View>(isPresented: Binding<Bool>, title: String, message: String,
                                     @ViewBuilder buttons: @escaping () -> Buttons) -> some View {
        sheet(isPresented: isPresented) {
            DesignSheet(title: title) {
                Text(message)
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .foregroundStyle(Palette.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } buttons: {
                buttons()
            }
            .interactiveDismissDisabled()
        }
    }

    /// Shows the model's error, with its log if there is one.
    func errorDialog(_ model: AppModel) -> some View {
        func close() {
            model.errorMessage = nil
            model.errorLog = nil
        }
        return designDialog(isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { close() } }),
                            title: "Something went wrong", message: model.errorMessage ?? "") {
            if let log = model.errorLog {
                Button("Show Log") {
                    NSWorkspace.shared.activateFileViewerSelecting([log])
                    close()
                }
                .buttonStyle(.pill)
            }
            Button("OK") { close() }.buttonStyle(.primaryPill).keyboardShortcut(.defaultAction)
                .background { Button("OK") { close() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        }
    }
}

/// A text field in a row.
struct DesignField: View {
    let title: String
    let prompt: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt))
            .textFieldStyle(.plain)
            .labelsHidden()
            .focused($isFocused)
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(width: 240, height: 28)
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
            .background(Palette.control, in: .rect(cornerRadius: 8, style: .circular))
            .overlay { RoundedRectangle(cornerRadius: 8, style: .circular).strokeBorder(Palette.controlBorder) }
    }
}

// MARK: Window

/// An empty part at the top that moves the window, as a title bar would. Everything else in
/// the window, its buttons above all, doesn't.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            guard event.clickCount == 2 else { return move(window) }
            // What System Settings says a double-click on a title bar does.
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window.performMiniaturize(nil)
            case "None": break
            default: window.performZoom(nil)
            }
        }

        /// Follows the mouse until the button goes up. Not `performDrag`: that needs a movable
        /// window, and a movable one can also be dragged by the buttons near its top.
        private func move(_ window: NSWindow) {
            guard !window.styleMask.contains(.fullScreen) else { return }
            let start = NSEvent.mouseLocation, origin = window.frame.origin
            while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), event.type != .leftMouseUp {
                let mouse = NSEvent.mouseLocation
                var top = origin.y + mouse.y - start.y + window.frame.height
                // Not under the menu bar, where it couldn't be caught again.
                if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) { top = min(top, screen.visibleFrame.maxY) }
                window.setFrameOrigin(NSPoint(x: origin.x + mouse.x - start.x, y: top - window.frame.height))
            }
        }
    }
}

/// Places the window's close, minimize and zoom buttons where the design has them: in the
/// sidebar, level with the page title.
struct WindowButtonPlacement: NSViewRepresentable {
    static let barHeight: CGFloat = 52

    func makeNSView(context: Context) -> NSView { PlacementView() }
    func updateNSView(_ view: NSView, context: Context) {}

    /// The size of the design drawing. The window has it the first time it opens.
    static let openingSize = NSSize(width: 1120, height: 800)

    private final class PlacementView: NSView {
        private var observers: [NSObjectProtocol] = []
        /// Until then the frame isn't the user's, so it isn't saved.
        private var hasRestored = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            // Only `WindowDragArea` moves the window. With macOS's own ways on, dragging a
            // button moved it too.
            window.isMovableByWindowBackground = false
            window.isMovable = false
            window.titlebarSeparatorStyle = .none
            let names = [NSWindow.didResizeNotification, NSWindow.didMoveNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didExitFullScreenNotification, NSWindow.didChangeScreenNotification]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.place()
                        self?.saveFrame()
                    }
                }
            }
            place()
            // After SwiftUI has placed the window its own way.
            DispatchQueue.main.async { [weak self] in
                self?.restoreFrame()
                self?.place()
            }
        }

        /// Puts the window where the user left it, or gives it the design's size the first time.
        private func restoreFrame() {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            if !window.setFrameUsingName(Self.frameName) {
                let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(origin: .zero, size: openingSize)
                let size = NSSize(width: min(openingSize.width, screen.width), height: min(openingSize.height, screen.height))
                window.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height), display: true)
            }
            hasRestored = true
        }

        /// SwiftUI doesn't reliably remember the size of a window without a title bar.
        private func saveFrame() {
            guard hasRestored, let window, !window.styleMask.contains(.fullScreen) else { return }
            window.saveFrame(usingName: Self.frameName)
        }

        private static let frameName = "SchnitzelMainWindow"

        private func place() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton), let bar = close.superview?.superview else { return }
            // Only as wide as the sidebar, so it can't cover the buttons in a page's header.
            bar.frame = NSRect(x: 0, y: window.frame.height - Self.height, width: Sidebar.width, height: Self.height)
            for (index, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let button = window.standardWindowButton(kind) else { continue }
                let center = NSPoint(x: 24 + 20 * CGFloat(index), y: Self.height / 2)
                button.setFrameOrigin(NSPoint(x: center.x - button.frame.width / 2, y: center.y - button.frame.height / 2))
            }
        }

        private static let height = WindowButtonPlacement.barHeight
    }
}
