import XCTest
import ServiceManagement
import FanlineCore
@testable import Fanline

@MainActor private final class MockUpdater: AppUpdating {
    var state: UpdateState = .idle
    var currentVersion: String = "1.0.0"
    var downloadedDMGURL: URL?
    var checkCount = 0

    func checkForUpdates(userInitiated: Bool) async {
        checkCount += 1
    }
    func downloadAndInstall(_ update: AppReleaseUpdate) async {}
    func cancelDownload() {}
    func openReleasePage(_ url: URL) {}
    func openDownloadedDMG() {}
}

@MainActor private final class MockLoginService: AppServiceManaging {
    var status: SMAppService.Status = .notRegistered
    var loginStatus: SMAppService.Status = .notRegistered
    var loginEnabled = false
    var loginError: String?
    var loginSetupIssue: String?
    var controlError: String?
    var controlSetupIssue: String?
    var isUpdating = false
    var statusTitle = "Not installed"
    var defaultLoginCalls = 0

    func refresh() {}
    func authorize() {}
    func unregister() async {}
    func setLoginEnabled(_ value: Bool) async { loginEnabled = value }
    func enableDefaultLoginIfNeeded() async -> Bool {
        defaultLoginCalls += 1
        loginEnabled = true
        loginStatus = .enabled
        return true
    }
    func openApprovalSettings() {}
}

@MainActor final class UpdateAndDefaultsTests: XCTestCase {
    func testDefaultPreferencesEnableMenuBarAndAutomaticUpdates() {
        let prefs = Preferences()
        XCTAssertTrue(prefs.appVisibility.showsMenuBar)
        XCTAssertEqual(prefs.appVisibility, .menuBarAndDock)
        XCTAssertTrue(prefs.automaticallyChecksForUpdates)
        XCTAssertFalse(prefs.didApplyInitialLoginDefault)
    }

    func testApplicationsPathCheckDistinguishesApplicationsFromMountedDMG() {
        XCTAssertTrue(ServiceManager.isInstalledInApplications(bundleURL: URL(fileURLWithPath: "/Applications/Fannic.app")))
        let userApp = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Fannic.app")
        XCTAssertTrue(ServiceManager.isInstalledInApplications(bundleURL: userApp))
        XCTAssertFalse(ServiceManager.isInstalledInApplications(bundleURL: URL(fileURLWithPath: "/Volumes/Fannic/Fannic.app")))
        XCTAssertFalse(ServiceManager.isInstalledInApplications(bundleURL: URL(fileURLWithPath: "/tmp/Fannic.app")))
    }

    func testServiceManagerIgnoresExpectedApprovalAndEnabledRegistrationErrors() {
        XCTAssertTrue(ServiceManager.shouldIgnoreRegistrationError(resultingStatus: .requiresApproval))
        XCTAssertTrue(ServiceManager.shouldIgnoreRegistrationError(resultingStatus: .enabled))
        XCTAssertFalse(ServiceManager.shouldIgnoreRegistrationError(resultingStatus: .notRegistered))
        XCTAssertFalse(ServiceManager.shouldIgnoreRegistrationError(resultingStatus: .notFound))
    }

    func testInitialLoginDefaultRunsOnceAndUpdateBannerDismissalWorks() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fannic-defaults-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let loginService = MockLoginService()
        let updater = MockUpdater()
        let store = AppStore(
            persistence: ProfilePersistence(directory: dir),
            preferences: Preferences(),
            persistPreferences: false,
            monitoringEnabled: false,
            serviceManager: loginService,
            updater: updater
        )

        store.applyInitialLoginDefaultIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(loginService.defaultLoginCalls, 1)
        XCTAssertTrue(store.preferences.didApplyInitialLoginDefault)

        store.applyInitialLoginDefaultIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(loginService.defaultLoginCalls, 1)

        let available = AppReleaseUpdate(
            version: SemanticVersion(major: 1, minor: 1, patch: 0),
            tagName: "v1.1.0",
            title: "Fannic 1.1.0",
            releaseNotes: "New features",
            releaseURL: URL(string: "https://github.com/HanryYu/Fannic/releases/tag/v1.1.0")!,
            downloadURL: URL(string: "https://github.com/HanryYu/Fannic/releases/download/v1.1.0/Fannic-1.1.0-arm64.dmg")!,
            assetName: "Fannic-1.1.0-arm64.dmg",
            assetSize: 7_200_000
        )
        updater.state = .available(available)
        XCTAssertEqual(store.visibleAvailableUpdate, available)

        store.dismissUpdateBanner()
        XCTAssertNil(store.visibleAvailableUpdate)

        store.checkForUpdatesNow()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(updater.checkCount, 1)
        XCTAssertEqual(store.visibleAvailableUpdate, available)
    }
}
