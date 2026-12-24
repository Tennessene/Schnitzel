//
//  ComponentUpdates.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation

/// Newer versions to download, as one step: the engine and the DXVK released with it belong
/// together, because they are tested together.
public struct ComponentUpdate: Identifiable, Equatable, Sendable {
    /// The versions to download, the engine first.
    public let components: [AvailableComponent]
    /// The newest installed version of the first one's kind, for "now: …". Nil if only versions
    /// from another source are installed.
    public let current: String?

    public var id: String { components.map(\.id).joined(separator: "+") }
}

/// Finds updates (Phase 7). Only what each kind's default source recommends counts, never a test
/// build; D3DMetal isn't updated, because it comes with the app or from Apple.
public enum ComponentUpdates {
    static let kinds: [ComponentKind] = [.engine, .dxvk, .dxmt]

    /// The sources to ask.
    public static var sources: [ComponentSource] { kinds.compactMap(ComponentSource.defaultSource(for:)) }

    /// The version of each kind to update to, from release lists.
    public static func targets(in available: [AvailableComponent]) -> [ComponentKind: AvailableComponent] {
        available.reduce(into: [:]) { targets, component in
            guard kinds.contains(component.kind), component.isRecommended, !component.isPrerelease,
                  component.source.id == ComponentSource.defaultSourceIDs[component.kind] else { return }
            targets[component.kind] = component
        }
    }

    /// What can be downloaded: targets newer than everything installed from the same source. A
    /// kind of which nothing is installed isn't an update, and neither is going back from a draft.
    public static func updates(to targets: [ComponentKind: AvailableComponent],
                               installed: (ComponentKind) -> [InstalledComponent]) -> [ComponentUpdate] {
        var groups: [[AvailableComponent]] = []
        for kind in kinds {
            guard let target = targets[kind] else { continue }
            let versions = installed(kind).map(\.version)
            guard !versions.isEmpty, !versions.contains(target.version),
                  versions.allSatisfy({ !isSameSource($0, target.version) || isNewer(target.version, than: $0) }) else { continue }
            if let index = groups.firstIndex(where: { isSameRelease($0[0], target) }) {
                groups[index].append(target)
            } else {
                groups.append([target])
            }
        }
        return groups.map { components in
            let versions = installed(components[0].kind).map(\.version).filter { isSameSource($0, components[0].version) }
            return ComponentUpdate(components: components, current: versions.max { isNewer($1, than: $0) })
        }
    }

    /// A Pfanne's pins with every older version replaced, or nil if there's nothing to update.
    /// Versions from another source (Mullion) were chosen on purpose and stay.
    public static func pins(updating pins: ComponentPins, to targets: [ComponentKind: AvailableComponent]) -> ComponentPins? {
        var updated = pins
        for (kind, target) in targets {
            guard let version = pins.version(of: kind), isNewer(target.version, than: version) else { continue }
            updated.set(target.version, for: kind)
        }
        return updated == pins ? nil : updated
    }

    /// Installed versions nobody needs: no Pfanne uses them, not even to roll back, and new
    /// Pfannen wouldn't either. D3DMetal is left out; getting an imported one back is work.
    public static func unused(installed: [InstalledComponent], pfannen: [PfanneSettings]) -> [InstalledComponent] {
        let pins = pfannen.map(\.pins) + pfannen.compactMap(\.previousPins)
        return installed.filter { component in
            component.kind != .d3dMetal
                && !pins.contains { $0.version(of: component.kind) == component.version }
                && PfanneDefaults.preferred(component.kind, among: installed.filter { $0.kind == component.kind })?.version != component.version
        }
    }

    /// "26.3.0-11" for `schnitzel-engine-26.3.0-11`.
    public static func shortName(_ version: String) -> String {
        prefix(of: version).map { String(version.dropFirst($0.count)) } ?? version
    }

    /// For people: "Schnitzel Engine 26.3.0-11", "DXMT v0.80", "D3DMetal 3.0".
    public static func title(_ version: String, kind: ComponentKind) -> String {
        if let source = ComponentSource.all.first(where: { version.hasPrefix($0.versionPrefix + "-") }) {
            return "\(source.displayName) \(shortName(version))"
        }
        for prefix in [D3DMetalImport.versionPrefix, LegacyMetalImport.versionPrefix] where version.hasPrefix(prefix + "-") {
            return "\(kind.displayName) \(version.dropFirst(prefix.count + 1))"
        }
        return version
    }

    /// Same source, higher number: -10 is newer than -9.
    static func isNewer(_ version: String, than other: String) -> Bool {
        isSameSource(version, other) && version.compare(other, options: .numeric) == .orderedDescending
    }

    private static func isSameSource(_ version: String, _ other: String) -> Bool {
        prefix(of: version).map { $0 == prefix(of: other) } ?? false
    }

    private static func isSameRelease(_ first: AvailableComponent, _ second: AvailableComponent) -> Bool {
        first.releasePage != nil && first.releasePage == second.releasePage
    }

    private static func prefix(of version: String) -> String? {
        ComponentSource.all.map { $0.versionPrefix + "-" }.filter(version.hasPrefix).max { $0.count < $1.count }
    }
}

extension AvailableComponent {
    /// Its release on GitHub, with the notes.
    public var releasePage: URL? {
        ComponentSource.source(id: source.id).flatMap { URL(string: "https://github.com/\($0.repository)/releases/tag/\(releaseTag)") }
    }
}

extension PfanneSettings {
    /// Whether the user said "Not Now" to exactly these versions. A newer one asks again.
    public func skips(_ pins: ComponentPins) -> Bool { skippedUpdate == pins }
}
