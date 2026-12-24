//
//  ComponentSource.swift
//  SchnitzelKit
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

import Foundation

/// A GitHub repository whose release assets are versions of a component.
///
/// Adding a source (for example Schnitzel's own engine releases) only takes a new
/// definition here; downloading, checking, installing and pinning work the same for all.
public struct ComponentSource: Sendable, Identifiable, Equatable {
    public let id: String
    public let kind: ComponentKind
    public let displayName: String
    public let summary: String
    /// `owner/name` on GitHub.
    public let repository: String
    /// Asset names that count as versions. The first capture group is the version's core,
    /// for example `11.0_1` or `v0.80`.
    public let assetPattern: String
    /// Asset names to skip even if they match `assetPattern`.
    public var excludePattern: String? = nil
    /// Prefix for installed version names, unique per source, so two sources can never
    /// produce the same version name: `<versionPrefix>-<core>`.
    public let versionPrefix: String
    /// Only releases whose tag starts with this count. Lets one repository publish engine
    /// releases next to app releases.
    public var tagPrefix: String? = nil
    /// Also list GitHub pre-releases (labelled as such). Drafts are never listed: GitHub
    /// hides them, and their files, from anyone not signed in to the repository.
    public var includesPrereleases: Bool = false
    /// Installed version names known not to work in Schnitzel, with the reason. They are
    /// never recommended and are labelled in Components.
    public var knownProblems: [String: String] = [:]
    /// The installed version name to recommend instead of the newest one, for a source whose
    /// newer releases haven't been tested in Schnitzel yet. Newer ones can still be chosen.
    public var testedVersion: String? = nil

    // MARK: Sources

    /// Schnitzel's own engine, built from CodeWeavers' Wine source by this repository's
    /// GitHub Actions workflow (`engines/`). Each release is tagged `engine-<CrossOver
    /// version>-<build>` and holds `schnitzel-engine-<CrossOver version>-<build>.tar.xz`.
    /// The default since 26.3.0-7, the first release Anston tested with GStreamer (M7) in it.
    public static let schnitzelEngines = ComponentSource(
        id: "schnitzel-engines", kind: .engine, displayName: "Schnitzel Engine",
        summary: "Schnitzel's own engine: Wine built in the open from CodeWeavers' Wine source, with MSync, D3DMetal support and its own runtime libraries.",
        repository: "Tennessene/Schnitzel",
        assetPattern: #"^schnitzel-engine-(.+)\.tar\.xz$"#, versionPrefix: "schnitzel-engine",
        tagPrefix: "engine-", includesPrereleases: true)

    /// CodeWeavers' DXVK 1.10.3, built by the same workflow and released next to the engine
    /// (same tag and version): `schnitzel-dxvk-<CrossOver version>-<build>.tar.xz`. The default
    /// since 26.3.0-7: the same DXVK CrossOver ships.
    public static let schnitzelDXVK = ComponentSource(
        id: "schnitzel-dxvk", kind: .dxvk, displayName: "Schnitzel DXVK",
        summary: "A fallback for DirectX 9, 10 and 11, through Vulkan and MoltenVK: DXVK 1.10.3 built in the open from CodeWeavers' source, the version CrossOver uses.",
        repository: "Tennessene/Schnitzel",
        assetPattern: #"^schnitzel-dxvk-(.+)\.tar\.xz$"#, versionPrefix: "schnitzel-dxvk",
        tagPrefix: "engine-", includesPrereleases: true)

    public static let dxmt = ComponentSource(
        id: "dxmt", kind: .dxmt, displayName: "DXMT",
        summary: "DirectX 10 and 11 straight to Metal, by 3Shain for CodeWeavers. What those games use by themselves.",
        repository: "3Shain/dxmt",
        // DXMT only works as builtin DLLs inside the engine. Up to 0.80 the file name says so;
        // from 0.81 on there is only that build, with ARM files next to the Intel ones
        // (`ComponentStore.engineRoot` uses the Intel ones).
        assetPattern: #"^dxmt-(v[0-9.]+[0-9])(?:-builtin)?\.tar\.gz$"#, versionPrefix: "dxmt",
        testedVersion: "dxmt-v0.81")

    /// A fork of DXMT that adds Direct3D 12. Installed in DXMT's place: same layout, same
    /// builtin DLLs. The archive holds `v<version>/x86_64-windows` and so on.
    public static let mullion = ComponentSource(
        id: "mullion", kind: .dxmt, displayName: "Mullion",
        summary: "DirectX 10, 11 and 12 through Metal: a fork of DXMT by dttdrv and others. Early releases; choose DXMT as the Pfanne's graphics to use it.",
        repository: "dttdrv/mullion",
        assetPattern: #"^mullion-(v.+)\.tar\.gz$"#, versionPrefix: "mullion", includesPrereleases: true)

    public static let all: [ComponentSource] = [
        .schnitzelEngines, .schnitzelDXVK, .dxmt, .mullion
    ]

    /// The one setting that decides which source is the default for each kind: its
    /// recommended version gets the "Recommended" label and is what new Pfannen use.
    /// Runtime libraries have no source: Schnitzel's engine brings its own. Pfannen that still
    /// use an older engine with separate libraries keep working.
    public static let defaultSourceIDs: [ComponentKind: String] = [
        .engine: schnitzelEngines.id,
        .dxvk: schnitzelDXVK.id,
        .dxmt: dxmt.id
    ]

    public static func defaultSource(for kind: ComponentKind) -> ComponentSource? {
        defaultSourceIDs[kind].flatMap(source(id:))
    }

    public static func source(id: String) -> ComponentSource? {
        all.first { $0.id == id }
    }

    public static func sources(for kind: ComponentKind) -> [ComponentSource] {
        all.filter { $0.kind == kind }
    }

    public var isDefault: Bool {
        Self.defaultSourceIDs[kind] == id
    }

    // MARK: Asset names

    func matches(assetName name: String) -> Bool {
        guard core(fromAssetName: name) != nil else { return false }
        if let excludePattern, name.range(of: excludePattern, options: .regularExpression) != nil {
            return false
        }
        return true
    }

    func core(fromAssetName name: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: assetPattern),
              let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: name) else { return nil }
        return String(name[range])
    }

    /// The installed version name for an asset: `<versionPrefix>-<core>`.
    func version(fromAssetName name: String) -> String? {
        core(fromAssetName: name).map { "\(versionPrefix)-\($0)" }
    }

    func matches(tag: String) -> Bool {
        tagPrefix.map(tag.hasPrefix) ?? true
    }
}

/// A version that can be downloaded.
public struct AvailableComponent: Sendable, Codable, Identifiable, Equatable, Hashable {
    public var id: String { "\(source.id)/\(version)" }
    public let source: ComponentSourceID
    public let kind: ComponentKind
    /// The installed version name, unique across sources.
    public let version: String
    public let assetName: String
    public let downloadURL: URL
    public let size: Int64
    /// From GitHub's asset digest. Nil for assets uploaded before GitHub published digests.
    public let sha256: String?
    public let published: Date
    public let releaseTag: String
    /// The version Schnitzel suggests: the first one from the default source.
    public var isRecommended: Bool = false
    /// Published as a GitHub pre-release (a test build).
    public var isPrerelease: Bool = false
    /// Why this version doesn't work in Schnitzel, if it is known not to.
    public var knownProblem: String? = nil
}

/// Identifies a source in `AvailableComponent` without carrying the whole definition.
public struct ComponentSourceID: Sendable, Codable, Hashable, Equatable {
    public let id: String
}

// MARK: - GitHub releases

/// Reads release lists from GitHub's public API (no account needed, 60 requests per hour).
public struct ReleaseCatalog: Sendable {
    /// Releases are read 100 at a time, at most this many pages per source.
    static let maxPages = 5

    let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    struct Release: Decodable {
        let tagName: String
        let draft: Bool
        let prerelease: Bool
        let publishedAt: Date?
        let assets: [Asset]
    }

    struct Asset: Decodable {
        let name: String
        let size: Int64
        let browserDownloadUrl: URL
        let digest: String?
        let updatedAt: Date?
    }

    /// Available versions from `source`, best first.
    public func available(from source: ComponentSource) async throws -> [AvailableComponent] {
        var available: [AvailableComponent] = []
        var next: URL? = URL(string: "https://api.github.com/repos/\(source.repository)/releases?per_page=100")
        var pages = 0
        while let url = next, pages < Self.maxPages {
            var request = URLRequest(url: url)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Schnitzel", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 30

            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                if http.statusCode == 403 || http.statusCode == 429 {
                    throw CatalogError.rateLimited
                }
                throw CatalogError.httpStatus(http.statusCode)
            }
            available += try Self.parse(data, source: source)
            next = (response as? HTTPURLResponse)
                .flatMap { $0.value(forHTTPHeaderField: "Link") }
                .flatMap(Self.nextPage(fromLinkHeader:))
            pages += 1
        }
        available = Self.removingDuplicates(available).sorted { $0.published > $1.published }

        let marked = available.map { component -> AvailableComponent in
            var component = component
            component.knownProblem = source.knownProblems[component.version]
            return component
        }
        return Self.order(marked, isDefaultSource: source.isDefault,
                          testedVersion: source.testedVersion)
    }

    /// Marks one version as recommended, if the source is the default for its kind: `testedVersion`
    /// if it's there, otherwise the first one without a known problem, a finished release
    /// rather than a test build.
    static func order(_ available: [AvailableComponent], isDefaultSource: Bool, testedVersion: String? = nil) -> [AvailableComponent] {
        var result = available
        if isDefaultSource, let index = result.firstIndex(where: { $0.version == testedVersion })
            ?? result.firstIndex(where: { $0.knownProblem == nil && !$0.isPrerelease })
            ?? result.firstIndex(where: { $0.knownProblem == nil }) {
            result[index].isRecommended = true
        }
        return result
    }

    static func parse(_ data: Data, source: ComponentSource) throws -> [AvailableComponent] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        let releases = try decoder.decode([Release].self, from: data)

        var result: [AvailableComponent] = []
        for release in releases where !release.draft && source.matches(tag: release.tagName) {
            if release.prerelease && !source.includesPrereleases { continue }
            for asset in release.assets where source.matches(assetName: asset.name) {
                guard let version = source.version(fromAssetName: asset.name) else { continue }
                result.append(AvailableComponent(
                    source: ComponentSourceID(id: source.id), kind: source.kind, version: version,
                    assetName: asset.name, downloadURL: asset.browserDownloadUrl, size: asset.size,
                    sha256: asset.digest.flatMap(Self.sha256(fromDigest:)),
                    published: asset.updatedAt ?? release.publishedAt ?? .distantPast,
                    releaseTag: release.tagName, isPrerelease: release.prerelease))
            }
        }
        return removingDuplicates(result).sorted { $0.published > $1.published }
    }

    /// Keeps the first entry for each version.
    static func removingDuplicates(_ components: [AvailableComponent]) -> [AvailableComponent] {
        var seen = Set<String>()
        return components.filter { seen.insert($0.version).inserted }
    }

    /// The `rel="next"` URL from a GitHub `Link` header.
    static func nextPage(fromLinkHeader header: String) -> URL? {
        for part in header.split(separator: ",") where part.contains(#"rel="next""#) {
            guard let start = part.firstIndex(of: "<"), let end = part.firstIndex(of: ">"), start < end else { continue }
            return URL(string: String(part[part.index(after: start)..<end]))
        }
        return nil
    }

    /// GitHub digests look like `sha256:<hex>`.
    static func sha256(fromDigest digest: String) -> String? {
        let prefix = "sha256:"
        guard digest.hasPrefix(prefix) else { return nil }
        let hex = digest.dropFirst(prefix.count).lowercased()
        guard hex.count == 64, hex.allSatisfy(\.isHexDigit) else { return nil }
        return String(hex)
    }
}

public enum CatalogError: Error, LocalizedError, Equatable {
    case rateLimited
    case httpStatus(Int)

    public var errorDescription: String? {
        switch self {
        case .rateLimited:
            return "GitHub is limiting requests right now. Wait a few minutes and try again."
        case .httpStatus(let status):
            return "GitHub answered with status \(status). Try again later."
        }
    }
}
