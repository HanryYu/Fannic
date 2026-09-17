import Foundation
import ServiceManagement
import Observation

@MainActor @Observable final class ServiceManager {
    private let helper = SMAppService.daemon(plistName: "io.fanline.helper.plist")
    private(set) var status: SMAppService.Status = .notRegistered
    private(set) var loginEnabled = false
    private(set) var error: String?
    private(set) var isUpdating = false

    init() { refresh() }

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
        loginEnabled = SMAppService.mainApp.status == .enabled
    }

    func authorize() {
        error = nil
        do { try helper.register() } catch { self.error = error.localizedDescription }
        refresh()
        if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func unregister() async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false; refresh() }
        do { try await helper.unregister(); error = nil } catch { self.error = error.localizedDescription }
    }

    func setLoginEnabled(_ value: Bool) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false; refresh() }
        do {
            if value { try SMAppService.mainApp.register() }
            else { try await SMAppService.mainApp.unregister() }
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func openApprovalSettings() { SMAppService.openSystemSettingsLoginItems() }
}
