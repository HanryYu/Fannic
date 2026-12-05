import Foundation
import ServiceManagement
import Observation
import FanlineCore

@MainActor protocol AppServiceManaging: AnyObject {
    var status: SMAppService.Status { get }
    var loginStatus: SMAppService.Status { get }
    var loginEnabled: Bool { get }
    var loginError: String? { get }
    var loginSetupIssue: String? { get }
    var controlError: String? { get }
    var controlSetupIssue: String? { get }
    var isUpdating: Bool { get }
    var statusTitle: String { get }
    func refresh()
    func authorize()
    func repairAndAuthorize() async
    func unregister() async
    func setLoginEnabled(_ value: Bool) async
    func enableDefaultLoginIfNeeded() async -> Bool
    func openApprovalSettings()
}

extension AppServiceManaging {
    var loginSetupIssue: String? { nil }
    func enableDefaultLoginIfNeeded() async -> Bool { false }
    func repairAndAuthorize() async { authorize() }
}

@MainActor @Observable final class ServiceManager: AppServiceManaging {
    private static let helperPlistName = "io.fanline.helper.plist"
    private let helper = SMAppService.daemon(plistName: ServiceManager.helperPlistName)
    private(set) var status: SMAppService.Status = .notRegistered
    private(set) var loginStatus: SMAppService.Status = .notRegistered
    private(set) var loginEnabled = false
    private(set) var loginError: String?
    private(set) var controlError: String?
    private(set) var isUpdating = false

    private let rawControlSetupIssue: String?
    private let rawLoginSetupIssue: String?
    var controlSetupIssue: String? { rawControlSetupIssue.map { L10n.tr($0) } }
    var loginSetupIssue: String? { rawLoginSetupIssue.map { L10n.tr($0) } }

    static func isInstalledInApplications(bundleURL: URL = Bundle.main.bundleURL) -> Bool {
        let path = bundleURL.standardizedFileURL.path
        let userApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications")
            .standardizedFileURL.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(userApps + "/")
    }

    init(bundleURL: URL = Bundle.main.bundleURL) {
        let hasHelper = FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent("Contents/Library/HelperTools/FanlineHelper").path
        )
        let hasPlist = FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent("Contents/Library/LaunchDaemons/\(Self.helperPlistName)").path
        )
        if HelperConnection.signingTeam() == nil {
            rawControlSetupIssue = "This build can monitor your Mac but cannot change fan speeds. A developer-signed build is required."
        } else if !hasHelper || !hasPlist {
            rawControlSetupIssue = "The fan control service is missing from this app. Reinstall the complete signed app."
        } else if !Self.isInstalledInApplications(bundleURL: bundleURL) {
            rawControlSetupIssue = "Move Fannic to Applications to authorize fan control."
        } else {
            rawControlSetupIssue = nil
        }

        if !Self.isInstalledInApplications(bundleURL: bundleURL) {
            rawLoginSetupIssue = "Move Fannic to Applications to enable launch at login."
        } else {
            rawLoginSetupIssue = nil
        }
        refresh()
    }

    var statusTitle: String {
        switch status {
        case .enabled: L10n.tr("Authorized")
        case .requiresApproval: L10n.tr("Waiting for approval")
        case .notRegistered: L10n.tr("Not installed")
        case .notFound:
            rawControlSetupIssue == nil ? L10n.tr("Not installed") : L10n.tr("Service unavailable")
        @unknown default: L10n.tr("Unknown")
        }
    }

    /// macOS `SMAppService.register()` throws `Operation not permitted` (`EPERM`)
    /// when a daemon or login item transitions to `.requiresApproval`. That is the
    /// expected approval flow rather than a registration failure.
    static func shouldIgnoreRegistrationError(resultingStatus: SMAppService.Status) -> Bool {
        resultingStatus == .enabled || resultingStatus == .requiresApproval
    }

    func refresh() {
        let previousStatus = status
        let previousLoginStatus = loginStatus
        status = helper.status
        if status != previousStatus && Self.shouldIgnoreRegistrationError(resultingStatus: status) {
            controlError = nil
        }
        loginStatus = SMAppService.mainApp.status
        loginEnabled = loginStatus == .enabled
        if loginStatus != previousLoginStatus && Self.shouldIgnoreRegistrationError(resultingStatus: loginStatus) {
            loginError = nil
        }
    }

    func authorize() {
        if let controlSetupIssue { controlError = controlSetupIssue; return }
        guard !isUpdating else { return }
        isUpdating = true
        controlError = nil
        defer { isUpdating = false }
        do {
            try helper.register()
        } catch {
            refresh()
            if !Self.shouldIgnoreRegistrationError(resultingStatus: status) {
                controlError = error.localizedDescription
            }
            if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            return
        }
        refresh()
        if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    /// Re-registers the helper cleanly, clearing stale registrations from earlier builds or signing certificates.
    func repairAndAuthorize() async {
        if let controlSetupIssue { controlError = controlSetupIssue; return }
        guard !isUpdating else { return }
        isUpdating = true
        controlError = nil
        defer { isUpdating = false }
        let service = SMAppService.daemon(plistName: Self.helperPlistName)
        do {
            try service.register()
        } catch {
            refresh()
            if Self.shouldIgnoreRegistrationError(resultingStatus: status) {
                if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                return
            }
            // If a prior build registered the same daemon with a different signing category,
            // unregister first and retry once before surfacing the error.
            try? await service.unregister()
            do {
                try service.register()
            } catch {
                refresh()
                if !Self.shouldIgnoreRegistrationError(resultingStatus: status) {
                    controlError = error.localizedDescription
                }
                if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                return
            }
        }
        refresh()
        if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func unregister() async {
        guard !isUpdating else { return }
        isUpdating = true
        controlError = nil
        defer { isUpdating = false; refresh() }
        // A local service value can be handed to the async call without sharing main-actor state.
        let service = SMAppService.daemon(plistName: Self.helperPlistName)
        do { try await service.unregister() } catch { controlError = error.localizedDescription }
    }

    func setLoginEnabled(_ value: Bool) async {
        if value, let loginSetupIssue {
            loginError = loginSetupIssue
            return
        }
        guard !isUpdating else { return }
        isUpdating = true
        loginError = nil
        defer { isUpdating = false; refresh() }
        do {
            if value {
                try SMAppService.mainApp.register()
            } else {
                try await SMAppService.mainApp.unregister()
            }
        } catch {
            refresh()
            if value && Self.shouldIgnoreRegistrationError(resultingStatus: loginStatus) {
                if loginStatus == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                return
            }
            loginError = error.localizedDescription
        }
    }

    func enableDefaultLoginIfNeeded() async -> Bool {
        guard rawLoginSetupIssue == nil else { return false }
        refresh()
        if loginStatus == .enabled || loginStatus == .requiresApproval {
            return true
        }
        do {
            try SMAppService.mainApp.register()
            refresh()
            return true
        } catch {
            // Do not surface a startup error banner; the user can retry in Settings.
            refresh()
            return false
        }
    }

    func openApprovalSettings() { SMAppService.openSystemSettingsLoginItems() }
}
