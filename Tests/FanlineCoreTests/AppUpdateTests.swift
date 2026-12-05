import XCTest
@testable import FanlineCore

final class AppUpdateTests: XCTestCase {
    func testSemanticVersionParsingAndComparison() {
        XCTAssertEqual(SemanticVersion(parsing: "v1.0.0"), SemanticVersion(major: 1, minor: 0, patch: 0))
        XCTAssertEqual(SemanticVersion(parsing: "1.2"), SemanticVersion(major: 1, minor: 2, patch: 0))
        XCTAssertNil(SemanticVersion(parsing: ""))
        XCTAssertNil(SemanticVersion(parsing: "1"))
        XCTAssertNil(SemanticVersion(parsing: "not-a-version"))

        let v100 = SemanticVersion(parsing: "1.0.0")!
        let v100Beta = SemanticVersion(parsing: "1.0.0-beta.1")!
        let v101 = SemanticVersion(parsing: "v1.0.1")!
        let v110 = SemanticVersion(parsing: "1.1.0")!
        let v200 = SemanticVersion(parsing: "2.0.0")!

        XCTAssertTrue(v100Beta < v100)
        XCTAssertTrue(v100 < v101)
        XCTAssertTrue(v101 < v110)
        XCTAssertTrue(v110 < v200)
        XCTAssertFalse(v100 < v100)
    }

    func testSelectUpdatePrefersArchitectureMatchedTrustedDMG() {
        let release = GitHubRelease(
            tagName: "v1.1.0",
            name: "Fannic 1.1.0",
            body: "Bug fixes and improvements.",
            htmlURL: URL(string: "https://github.com/HanryYu/Fannic/releases/tag/v1.1.0")!,
            draft: false,
            prerelease: false,
            assets: [
                GitHubReleaseAsset(
                    name: "Fannic-1.1.0-x86_64.dmg",
                    browserDownloadURL: URL(string: "https://github.com/HanryYu/Fannic/releases/download/v1.1.0/Fannic-1.1.0-x86_64.dmg")!,
                    size: 7_000_000
                ),
                GitHubReleaseAsset(
                    name: "Fannic-1.1.0-arm64.dmg",
                    browserDownloadURL: URL(string: "https://github.com/HanryYu/Fannic/releases/download/v1.1.0/Fannic-1.1.0-arm64.dmg")!,
                    size: 7_200_000
                )
            ]
        )

        let update = AppUpdateSelector.selectUpdate(currentVersion: "1.0.0", release: release, architecture: "arm64")
        XCTAssertEqual(update?.version, SemanticVersion(major: 1, minor: 1, patch: 0))
        XCTAssertEqual(update?.assetName, "Fannic-1.1.0-arm64.dmg")
        XCTAssertEqual(update?.downloadURL?.lastPathComponent, "Fannic-1.1.0-arm64.dmg")
    }

    func testSelectUpdateRejectsDraftPrereleaseSameVersionAndUntrustedURLs() {
        let trustedPage = URL(string: "https://github.com/HanryYu/Fannic/releases/tag/v1.1.0")!
        let draft = GitHubRelease(tagName: "v1.1.0", htmlURL: trustedPage, draft: true)
        let pre = GitHubRelease(tagName: "v1.1.0-rc.1", htmlURL: trustedPage, prerelease: true)
        let same = GitHubRelease(tagName: "v1.0.0", htmlURL: trustedPage)
        let untrusted = GitHubRelease(
            tagName: "v1.2.0",
            htmlURL: URL(string: "https://evil.example.com/release")!
        )

        XCTAssertNil(AppUpdateSelector.selectUpdate(currentVersion: "1.0.0", release: draft))
        XCTAssertNil(AppUpdateSelector.selectUpdate(currentVersion: "1.0.0", release: pre))
        XCTAssertNil(AppUpdateSelector.selectUpdate(currentVersion: "1.0.0", release: same))
        XCTAssertNil(AppUpdateSelector.selectUpdate(currentVersion: "1.0.0", release: untrusted))
    }
}
