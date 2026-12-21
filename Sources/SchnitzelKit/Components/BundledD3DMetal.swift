//
//  BundledD3DMetal.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import CryptoKit
import Foundation

/// The copy of Apple's D3DMetal inside the app: `Resources/D3DMetal/<version>/` with Apple's
/// `redist` folder, license and acknowledgements, all unchanged (`scripts/fetch-d3dmetal.sh`).
///
/// It isn't part of Schnitzel's own code: Schnitzel never links to it, only Wine loads it. Apple's
/// license allows passing it on for non-commercial purposes. An app built without it works the
/// same, with D3DMetal imported by the user instead.
public struct BundledD3DMetal: Equatable, Sendable {
    /// Apple's version, for example `3.0`.
    public let version: String
    public let folder: URL

    public var license: URL { folder.appending(path: "License.rtf") }
    /// The installed version name, the same as for a copy the user imported.
    public var componentVersion: String { "\(D3DMetalImport.versionPrefix)-\(version)" }

    /// Apple's Read Me asks for macOS 15 or later.
    public static let minimumMacOS = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)

    /// The bundled version to install: the tested one, or else the newest. Nil if there is none,
    /// or if it comes without Apple's license.
    public static func find(inResources resources: URL?) -> BundledD3DMetal? {
        guard let root = resources?.appending(path: "D3DMetal") else { return nil }
        let found = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { BundledD3DMetal(version: $0, folder: root.appending(path: $0, directoryHint: .isDirectory)) }
            .filter { ComponentInspector.d3dMetalLibFolder(in: $0.folder) != nil && ComponentInspector.isFile($0.license) }
        return found.first { $0.componentVersion == D3DMetalImport.testedVersion } ?? found.first
    }

    public func isInstalled(in store: ComponentStore) -> Bool {
        store.component(.d3dMetal, componentVersion) != nil
    }

    /// Copies it into the component store (an APFS clone where possible). Does nothing if this
    /// version is already there, so a copy the user imported stays as it is.
    public func install(in store: ComponentStore) async throws -> InstalledComponent {
        try await D3DMetalImport.importD3DMetal(from: folder, store: store, description: "Included with Schnitzel, from Apple's Game Porting Toolkit \(version)")
    }

    // MARK: The user's choice

    /// What the user answered to Apple's license, and to which text.
    struct Choice: Codable, Equatable {
        var accepted: Bool
        var licenseSHA256: String
        var date: Date
    }

    static func choiceFile(in folder: URL) -> URL { folder.appending(path: "D3DMetalLicense.plist") }

    var licenseSHA256: String? {
        (try? Data(contentsOf: license)).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
    }

    /// The answer for this license text: nil if there is none yet, or Apple changed the text.
    public func choice(in folder: URL = SchnitzelInfo.applicationSupportFolder()) -> Bool? {
        guard let data = try? Data(contentsOf: Self.choiceFile(in: folder)),
              let choice = try? PropertyListDecoder().decode(Choice.self, from: data),
              choice.licenseSHA256 == licenseSHA256 else { return nil }
        return choice.accepted
    }

    public func saveChoice(_ accepted: Bool, in folder: URL = SchnitzelInfo.applicationSupportFolder()) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let choice = Choice(accepted: accepted, licenseSHA256: licenseSHA256 ?? "", date: .now)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        try encoder.encode(choice).write(to: Self.choiceFile(in: folder), options: .atomic)
    }
}
