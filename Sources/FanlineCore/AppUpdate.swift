import Foundation

public struct SemanticVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]

    public init(major: Int, minor: Int, patch: Int, prerelease: [String] = []) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public init?(parsing raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        if let plusIndex = trimmed.firstIndex(of: "+") {
            trimmed = String(trimmed[..<plusIndex])
        }
        guard !trimmed.isEmpty else { return nil }

        let corePart: String
        let prereleasePart: [String]
        if let dashIndex = trimmed.firstIndex(of: "-") {
            corePart = String(trimmed[..<dashIndex])
            let rawPre = String(trimmed[trimmed.index(after: dashIndex)...])
            guard !rawPre.isEmpty else { return nil }
            prereleasePart = rawPre.split(separator: ".").map(String.init)
            guard !prereleasePart.isEmpty else { return nil }
        } else {
            corePart = trimmed
            prereleasePart = []
        }

        let numbers = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard numbers.count == 2 || numbers.count == 3 else { return nil }
        guard let major = Int(numbers[0]), major >= 0,
              let minor = Int(numbers[1]), minor >= 0 else { return nil }
        let patch: Int
        if numbers.count == 3 {
            guard let parsed = Int(numbers[2]), parsed >= 0 else { return nil }
            patch = parsed
        } else {
            patch = 0
        }

        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prereleasePart
    }

    public var description: String {
        let base = "\(major).\(minor).\(patch)"
        return prerelease.isEmpty ? base : "\(base)-\(prerelease.joined(separator: "."))"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return false }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }

        for (left, right) in zip(lhs.prerelease, rhs.prerelease) {
            if left == right { continue }
            switch (Int(left), Int(right)) {
            case let (l?, r?): return l < r
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return left < right
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

public struct GitHubReleaseAsset: Codable, Equatable, Sendable {
    public let name: String
    public let browserDownloadURL: URL
    public let size: Int64

    public init(name: String, browserDownloadURL: URL, size: Int64) {
        self.name = name
        self.browserDownloadURL = browserDownloadURL
        self.size = size
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}

public struct GitHubRelease: Codable, Equatable, Sendable {
    public let tagName: String
    public let name: String?
    public let body: String?
    public let htmlURL: URL
    public let draft: Bool
    public let prerelease: Bool
    public let publishedAt: String?
    public let assets: [GitHubReleaseAsset]

    public init(
        tagName: String,
        name: String? = nil,
        body: String? = nil,
        htmlURL: URL,
        draft: Bool = false,
        prerelease: Bool = false,
        publishedAt: String? = nil,
        assets: [GitHubReleaseAsset] = []
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.draft = draft
        self.prerelease = prerelease
        self.publishedAt = publishedAt
        self.assets = assets
    }

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name, body, draft, prerelease, assets
        case htmlURL = "html_url"
        case publishedAt = "published_at"
    }
}

public struct AppReleaseUpdate: Equatable, Sendable {
    public let version: SemanticVersion
    public let tagName: String
    public let title: String
    public let releaseNotes: String
    public let releaseURL: URL
    public let downloadURL: URL?
    public let assetName: String?
    public let assetSize: Int64?

    public init(
        version: SemanticVersion,
        tagName: String,
        title: String,
        releaseNotes: String,
        releaseURL: URL,
        downloadURL: URL?,
        assetName: String?,
        assetSize: Int64?
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.releaseNotes = releaseNotes
        self.releaseURL = releaseURL
        self.downloadURL = downloadURL
        self.assetName = assetName
        self.assetSize = assetSize
    }
}

public enum AppUpdateSelector {
    public static func isTrustedURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return false }
        return host == "github.com"
            || host == "api.github.com"
            || host == "objects.githubusercontent.com"
            || host == "release-assets.githubusercontent.com"
            || host.hasSuffix(".githubusercontent.com")
    }

    public static func selectUpdate(
        currentVersion rawCurrent: String,
        release: GitHubRelease,
        architecture: String = "arm64"
    ) -> AppReleaseUpdate? {
        guard !release.draft, !release.prerelease else { return nil }
        guard isTrustedURL(release.htmlURL) else { return nil }
        guard let current = SemanticVersion(parsing: rawCurrent),
              let latest = SemanticVersion(parsing: release.tagName),
              latest > current else { return nil }

        let dmgAssets = release.assets.filter { asset in
            asset.name.lowercased().hasSuffix(".dmg") && isTrustedURL(asset.browserDownloadURL)
        }
        let archToken = architecture.lowercased()
        let selectedAsset = dmgAssets.first(where: { $0.name.lowercased().contains(archToken) })
            ?? dmgAssets.first(where: { $0.name.lowercased().contains("universal") })
            ?? dmgAssets.first

        let trimmedNotes = (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (release.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "Fannic \(latest.description)"

        return AppReleaseUpdate(
            version: latest,
            tagName: release.tagName,
            title: title,
            releaseNotes: trimmedNotes,
            releaseURL: release.htmlURL,
            downloadURL: selectedAsset?.browserDownloadURL,
            assetName: selectedAsset?.name,
            assetSize: selectedAsset?.size
        )
    }
}
