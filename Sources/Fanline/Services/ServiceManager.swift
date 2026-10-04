import Foundation
import ServiceManagement
import Observation

@MainActor protocol AppServiceManaging: AnyObject {
    var status: SMAppService.Status { get }
    var loginStatus: SMAppService.Status { get }
    var loginEnabled: Bool { get }
    var loginError: String? { get }
    var controlError: String? { get }
    var controlSetupIssue: String? { get }
    var isUpdating: Bool { get }
    var statusTitle: String { get }
    func refresh()
    func authorize()
    func unregister() async
    func setLoginEnabled(_ value: Bool) async
    func openApprovalSettings()
}

@MainActor @Observable final class ServiceManager: AppServiceManaging {
    private let helper = SMAppService.daemon(plistName: "io.fanline.helper.plist")
    private(set) var status: SMAppService.Status = .notRegistered
    private(set) var loginStatus: SMAppService.Status = .notRegistered
    private(set) var loginEnabled = false
    private(set) var loginError: String?
    private(set) var controlError: String?
    private(set) var isUpdating = false

    let controlSetupIssue: String?

    init() {
        if HelperConnection.signingTeam() == nil {
            controlSetupIssue = "This build can monitor your Mac but cannot change fan speeds. A developer-signed build is required."
        } else if !FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/Library/HelperTools/FanlineHelper").path) {
            controlSetupIssue = "The fan control service is missing from this app. Reinstall the complete signed app."
        } else {
            controlSetupIssue = nil
        }
        refresh()
    }

    var statusTitle: String {
        switch status {
        case .enabled: "Authorized"
        case .requiresApproval: "Waiting for approval"
        case .notRegistered: "Not installed"
        case .notFound: "Service unavailable"
        @unknown default: "Unknown"
        }
    }

    func refresh() {
        status = helper.status
        loginStatus = SMAppService.mainApp.status
        loginEnabled = loginStatus == .enabled
    }

    func authorize() {
        if let controlSetupIssue { controlError = controlSetupIssue; return }
        guard !isUpdating else { return }
        isUpdating = true
        controlError = nil
        defer { isUpdating = false }
        do { try helper.register() } catch { controlError = error.localizedDescription }
        refresh()
        if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func unregister() async {
        guard !isUpdating else { return }
        isUpdating = true
        controlError = nil
        defer { isUpdating = false; refresh() }
        do { try await helper.unregister() } catch { controlError = error.localizedDescription }
    }

    func setLoginEnabled(_ value: Bool) async {
        guard !isUpdating else { return }
        isUpdating = true
        loginError = nil
        defer { isUpdating = false; refresh() }
        do {
            if value { try SMAppService.mainApp.register() }
            else { try await SMAppService.mainApp.unregister() }
        } catch { loginError = error.localizedDescription }
    }

    func openApprovalSettings() { SMAppService.openSystemSettingsLoginItems() }
}
