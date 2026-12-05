import XCTest
@testable import Fanline
import AppKit
import Foundation
import ServiceManagement
import FanlineCore
import FanlineHardware

@MainActor private final class TestServices: AppServiceManaging {
    var status: SMAppService.Status = .enabled
    var loginStatus: SMAppService.Status = .notRegistered
    var loginEnabled = false
    var loginError: String?
    var controlError: String?
    var controlSetupIssue: String?
    var isUpdating = false
    var statusTitle: String { "Test service" }
    var authorizations = 0
    var approvals = 0
    func refresh() {}
    func authorize() { authorizations += 1; status = .requiresApproval }
    func unregister() async { status = .notRegistered }
    func setLoginEnabled(_ value: Bool) async { loginEnabled = value }
    func openApprovalSettings() { approvals += 1 }
}

@MainActor private final class TestConnection: FanControlConnecting {
    var applied: [UUID] = []
    var automaticCount = 0
    var invalidations = 0
    var delay = false
    var replyMode = "profile"
    var failAutomatic = false
    let sample = HardwareSnapshot(fans: [FanReading(id: 0, name: "Fan 1", actualRPM: 0, minRPM: 2300, maxRPM: 6500)], temperature: 40, thermalState: "nominal", controlAvailability: "available", controlReason: nil)
    func invalidate() { invalidations += 1 }
    func send(_ request: ServiceRequest) async throws -> ServiceReply {
        switch request {
        case .apply(let value):
            applied.append(value.id)
            if delay { try? await Task.sleep(for: .milliseconds(80)) }
            return ServiceReply(snapshot: sample, mode: replyMode, activeProfileID: value.id)
        case .automatic:
            automaticCount += 1
            if failAutomatic {
                return ServiceReply(snapshot: sample, mode: "profile", error: "Could not restore automatic", activeProfileID: applied.last)
            }
            return ServiceReply(snapshot: sample, mode: "automatic")
        default: return ServiceReply(snapshot: sample, mode: "automatic")
        }
    }
}

@MainActor final class ProfileActivationTests: XCTestCase {
    func testDirectActivationAuthorizationQueueAndCancellation() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FanlineActivation-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func fixture(connected: Bool = true) -> (AppStore, TestServices, TestConnection) {
            let services = TestServices()
            let connection = TestConnection()
            let store = AppStore(persistence: ProfilePersistence(directory: directory.appendingPathComponent(UUID().uuidString)), preferences: Preferences(), persistPreferences: false, monitoringEnabled: false, connection: connection, serviceManager: services)
            store.helperConnected = connected
            if connected { store.snapshot = connection.sample }
            return (store, services, connection)
        }
        let (ready, _, readyConnection) = fixture()
        let quiet = ready.profiles[1].id
        ready.requestProfileActivation(quiet)
        try await settle { ready.activeProfile?.id == quiet }
        XCTAssertTrue(readyConnection.applied == [quiet] && ready.pendingProfileID == nil)
        ready.requestProfileActivation(quiet)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(readyConnection.applied == [quiet] && ready.pendingProfileID == nil)

        let (approval, services, approvalConnection) = fixture(connected: false)
        services.status = .notRegistered
        let target = approval.profiles[2].id
        approval.requestProfileActivation(target)
        XCTAssertTrue(services.authorizations == 1 && approval.pendingProfileID == target && approvalConnection.applied.isEmpty)
        services.status = .enabled
        await approval.refreshTelemetry()
        try await settle { approval.activeProfile?.id == target }
        XCTAssertTrue(approvalConnection.applied == [target])

        let (waiting, waitingServices, waitingConnection) = fixture(connected: false)
        waitingServices.status = .requiresApproval
        waiting.requestProfileActivation(waiting.profiles[1].id)
        waiting.requestProfileActivation(waiting.profiles[2].id)
        XCTAssertTrue(waitingServices.approvals == 1 && waiting.pendingProfileID == waiting.profiles[2].id)
        waitingServices.status = .enabled
        await waiting.refreshTelemetry()
        try await settle { waiting.activeProfile?.id == waiting.profiles[2].id }
        XCTAssertTrue(waitingConnection.applied == [waiting.profiles[2].id])

        let (cancelled, cancelServices, cancelConnection) = fixture(connected: false)
        cancelServices.status = .requiresApproval
        cancelled.requestProfileActivation(cancelled.profiles[1].id)
        cancelled.cancelProfileActivation()
        cancelServices.status = .enabled
        await cancelled.refreshTelemetry()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(cancelConnection.applied.isEmpty && cancelled.pendingProfileID == nil)

        let (deleted, deleteServices, deleteConnection) = fixture(connected: false)
        deleteServices.status = .requiresApproval
        deleted.requestProfileActivation(deleted.profiles[1].id)
        await deleted.deleteProfile()
        deleteServices.status = .enabled
        await deleted.refreshTelemetry()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(deleted.pendingProfileID == nil && deleteConnection.applied.isEmpty)

        let (rapid, _, rapidConnection) = fixture()
        rapidConnection.delay = true
        let first = rapid.profiles[1].id
        let skipped = rapid.profiles[2].id
        let last = rapid.profiles[0].id
        rapid.requestProfileActivation(first)
        try await settle { !rapidConnection.applied.isEmpty }
        rapid.requestProfileActivation(skipped)
        rapid.requestProfileActivation(last)
        try await settle { rapid.activeProfile?.id == last && rapid.pendingProfileID == nil }
        XCTAssertTrue(rapidConnection.applied == [first, last])

        let (inflight, _, inflightConnection) = fixture()
        inflightConnection.delay = true
        inflight.requestProfileActivation(inflight.profiles[1].id)
        try await settle { !inflightConnection.applied.isEmpty }
        inflight.cancelProfileActivation()
        try await settle { inflightConnection.automaticCount == 1 && !inflight.isBusy }
        XCTAssertTrue(inflight.activeProfile == nil && inflight.pendingProfileID == nil)

        let (closing, _, closingConnection) = fixture()
        closingConnection.delay = true
        closing.requestProfileActivation(closing.profiles[1].id)
        try await settle { !closingConnection.applied.isEmpty }
        await closing.shutdown()
        XCTAssertTrue(closingConnection.invalidations > 0 && closing.activeProfile == nil && closing.pendingProfileID == nil)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(closing.activeProfile == nil && !closing.isBusy)

        let (unsigned, unsignedServices, unsignedConnection) = fixture(connected: false)
        unsignedServices.controlSetupIssue = "Signed build required"
        unsigned.requestProfileActivation(unsigned.profiles[1].id)
        XCTAssertTrue(unsigned.pendingProfileID == nil && unsignedServices.authorizations == 0 && unsignedConnection.applied.isEmpty && unsigned.message == "Signed build required")

        let (unsafe, _, unsafeConnection) = fixture()
        unsafe.snapshot = HardwareSnapshot(fans: unsafeConnection.sample.fans, temperature: 105, thermalState: "critical", controlAvailability: "available", controlReason: "Unsafe thermal state")
        unsafe.requestProfileActivation(unsafe.profiles[1].id)
        try await settle { unsafe.pendingProfileID == nil }
        XCTAssertTrue(unsafeConnection.applied.isEmpty && unsafe.message == "Unsafe thermal state")
    }

    func testRunningCurveEditsSyncQuietlyAndFallbackKeepsItsReason() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FanlineLiveSync-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let connection = TestConnection()
        let store = AppStore(persistence: ProfilePersistence(directory: directory), preferences: Preferences(), persistPreferences: false, monitoringEnabled: false, connection: connection, serviceManager: TestServices())
        store.helperConnected = true
        store.snapshot = connection.sample
        let running = store.profile.id
        store.requestProfileActivation(running)
        try await settle { store.activeProfile?.id == running }

        let point = store.profile.points[2]
        store.movePoint(point.id, temperature: point.temperature, rpm: point.rpm + 500, save: true)
        XCTAssertNil(store.pendingProfileID)
        try await settle { connection.applied.count == 2 }
        XCTAssertEqual(store.activeProfile, store.profile)
        XCTAssertNil(store.profileActivationStatus)

        let idle = store.profiles[1]
        store.select(idle.id)
        store.movePoint(idle.points[1].id, temperature: idle.points[1].temperature, rpm: idle.points[1].rpm + 200, save: true)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(connection.applied.count, 2)

        // The default reply is automatic: the service has dropped the curve on its own.
        XCTAssertNil(store.fallbackNotice)
        await store.refreshTelemetry()
        XCTAssertNil(store.activeProfile)
        XCTAssertNotNil(store.fallbackNotice)
        store.requestProfileActivation(running)
        try await settle { store.activeProfile?.id == running }
        XCTAssertNil(store.fallbackNotice)

        // Dropped again: the remembered curve returns without a click, and without an alert.
        XCTAssertEqual(store.preferences.resumeProfileID, running)
        XCTAssertEqual(store.menuBarBadge, "1")
        let applied = connection.applied.count
        await store.refreshTelemetry()
        try await settle { connection.applied.count == applied + 1 && store.activeProfile?.id == running }
        XCTAssertNil(store.error)

        // Handing the fans back on purpose is kept.
        _ = await store.restoreAutomatic()
        XCTAssertNil(store.preferences.resumeProfileID)
        let settled = connection.applied.count
        await store.refreshTelemetry()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(connection.applied.count, settled)
        XCTAssertNil(store.activeProfile)
    }

    func testDeleteRunningProfileRestoresAutomaticFirstAndPreservesOnRestoreFailure() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FanlineDeleteRunning-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let services = TestServices()
        let connection = TestConnection()
        let store = AppStore(
            persistence: ProfilePersistence(directory: directory),
            preferences: Preferences(),
            persistPreferences: false,
            monitoringEnabled: false,
            connection: connection,
            serviceManager: services
        )
        store.helperConnected = true
        store.snapshot = connection.sample

        let initialCount = store.profiles.count
        let targetID = store.profiles[1].id
        store.requestProfileActivation(targetID)
        try await settle { store.activeProfile?.id == targetID }

        // If restoring System Automatic fails, keep the profile so hardware control is never orphaned.
        connection.failAutomatic = true
        await store.deleteProfile(id: targetID)
        XCTAssertEqual(store.profiles.count, initialCount)
        XCTAssertNotNil(store.error)

        // Once restoring System Automatic succeeds, delete the profile and clear active control.
        store.error = nil
        connection.failAutomatic = false
        let automaticBefore = connection.automaticCount
        await store.deleteProfile(id: targetID)
        XCTAssertEqual(connection.automaticCount, automaticBefore + 1)
        XCTAssertNil(store.activeProfile)
        XCTAssertEqual(store.profiles.count, initialCount - 1)
        XCTAssertFalse(store.profiles.contains(where: { $0.id == targetID }))
        XCTAssertNotEqual(store.selectedProfileID, targetID)
    }

    private func settle(_ predicate: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while !predicate(), Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(predicate(), "Timed out waiting for activation")
    }
}
