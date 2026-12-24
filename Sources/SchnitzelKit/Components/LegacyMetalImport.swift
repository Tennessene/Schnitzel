//
//  LegacyMetalImport.swift
//  SchnitzelKit
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import CryptoKit
import Foundation

/// Imports LegacyMetal, which draws old DirectX and Glide games straight with Metal, from a folder it was
/// built into (`make component` in its repository writes `build/component`). There are no releases
/// to download yet.
///
/// The folder holds Wine builtin DLLs in Wine's own layout: `i386-windows/ddraw.dll`,
/// `x86_64-windows/ddraw.dll` and `x86_64-unix/ddraw.so`. Programs that use LegacyMetal search it
/// first (`WineRuntime.legacyMetalEnvironment`); nothing is copied into a game,
/// and into a Pfanne only the stand-ins for Glide (`LegacyMetalPlaceholders`).
public enum LegacyMetalImport {
    /// `ComponentManifest.sourceID` of imported versions.
    public static let sourceID = "legacymetal-folder"
    static let versionPrefix = "legacymetal"
    public static let downloadPage = URL(string: "https://github.com/Tennessene/LegacyMetal/releases")!
    /// Where problems with it are reported.
    public static let reportPage = URL(string: "https://github.com/Tennessene/LegacyMetal/issues/new")!

    /// The folder with the DLLs: `folder` itself, or where LegacyMetal's repository builds it.
    public static func componentFolder(in folder: URL) -> URL? {
        [folder, folder.appending(path: "component"), folder.appending(path: "build/component")]
            .first { !dlls(in: $0).isEmpty }
    }

    /// Base names of the DLLs that have their Mac half next to them.
    static func dlls(in folder: URL) -> [String] {
        func names(_ arch: String, _ suffix: String) -> Set<String> {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: arch).path)) ?? []
            return Set(files.map { $0.lowercased() }.filter { $0.hasSuffix(suffix) }.map { String($0.dropLast(suffix.count)) })
        }
        return names("i386-windows", ".dll").union(names("x86_64-windows", ".dll"))
            .intersection(names("x86_64-unix", ".so")).sorted()
    }

    /// Imports the build in `folder`. Every build gets a version of its own, named after when it was
    /// built and what is in it, so a new one never changes what a Pfanne already uses. Returns
    /// the existing version if this build is already there.
    public static func importLegacyMetal(from folder: URL, store: ComponentStore) async throws -> InstalledComponent {
        guard let source = componentFolder(in: folder) else {
            throw ComponentError.unrecognizedContents(
                .legacyMetal, "choose LegacyMetal's unpacked folder, or its build/component folder after “make component”")
        }
        let version = try versionName(of: source)
        if let existing = store.component(.legacyMetal, version) { return existing }
        return try await store.importFolder(.legacyMetal, version: version, from: source,
                                            sourceDescription: "Imported from \(source.path)", sourceID: sourceID)
    }

    /// `legacymetal-20261221-2310-3fa9c1`: the newest file's date and the start of a checksum of all.
    static func versionName(of folder: URL) throws -> String {
        var hash = SHA256(), newest = Date.distantPast
        for arch in ["i386-windows", "x86_64-windows", "x86_64-unix"] {
            let archFolder = folder.appending(path: arch)
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: archFolder.path)) ?? []).sorted() where !name.hasPrefix(".") {
                let file = archFolder.appending(path: name)
                guard ComponentInspector.isFile(file) else { continue }
                hash.update(data: Data("\(arch)/\(name)\0".utf8))
                hash.update(data: try Data(contentsOf: file))
                let date = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
                newest = max(newest, date ?? .distantPast)
            }
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmm"
        let sum = hash.finalize().prefix(3).map { String(format: "%02x", $0) }.joined()
        return "\(versionPrefix)-\(format.string(from: newest))-\(sum)"
    }
}
