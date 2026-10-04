import Foundation
import XCTest
@testable import Fanline
import FanlineHardware

private actor RecoveringReader: HardwareMonitoring {
    private(set) var calls = 0
    func snapshot() throws -> HardwareSnapshot {
        calls += 1
        if calls == 1 { throw HardwareError.serviceUnavailable("Transient test failure") }
        return HardwareSnapshot(fans: [FanReading(id: 0, name: "Fan 1", actualRPM: 0, minRPM: 2000, maxRPM: 6500)], temperature: 39, thermalState: "nominal")
    }
}


private actor GatedReader: HardwareMonitoring {
    private var gate: CheckedContinuation<Void, Never>?
    private(set) var started = false
    func snapshot() async throws -> HardwareSnapshot {
        started = true
        await withCheckedContinuation { gate = $0 }
        return HardwareSnapshot(fans: [FanReading(id: 0, name: "Fan 1", actualRPM: 0, minRPM: 2000, maxRPM: 6500)], temperature: 39)
    }
    func release() { gate?.resume(); gate = nil }
}

@MainActor final class AutomaticMonitoringTests: XCTestCase {
    func testOnlyValidServiceReadingsSupersedePendingLocalReading() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for empty in [true, false] {
            let reader = GatedReader()
            let store = AppStore(persistence: ProfilePersistence(directory: directory), preferences: Preferences(), persistPreferences: false, monitoringEnabled: false, monitor: reader)
            let reading = Task { await store.refreshReadOnlyTelemetry() }
            while !(await reader.started) { await Task.yield() }
            let serviceSample = empty ? HardwareSnapshot() : HardwareSnapshot(fans: [FanReading(id: 0, name: "Fan 1", actualRPM: 3200, minRPM: 2000, maxRPM: 6500)], temperature: 50, controlAvailability: "available")
            store.consume(ServiceReply(snapshot: serviceSample, mode: "automatic"))
            await reader.release()
            await reading.value
            XCTAssertEqual(store.snapshot?.fans.first?.actualRPM, empty ? 0 : 3200)
        }
    }

    func testMonitoringRetriesWithoutUserActionEvenWhileControlIsBusy() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = RecoveringReader()
        let store = AppStore(persistence: ProfilePersistence(directory: directory), preferences: Preferences(), persistPreferences: false, monitor: reader)
        store.isBusy = true
        store.startMonitoring()
        store.startMonitoring()
        try await Task.sleep(for: .milliseconds(500))
        let initialCalls = await reader.calls
        XCTAssertEqual(initialCalls, 1)
        XCTAssertNotNil(store.hardwareError)
        try await Task.sleep(for: .milliseconds(2200))
        XCTAssertEqual(store.snapshot?.fans.first?.actualRPM, 0)
        XCTAssertNotNil(store.snapshot?.temperature)
        XCTAssertNil(store.hardwareError)
        XCTAssertFalse(store.canApply)
        await store.shutdown()
        let stoppedCalls = await reader.calls
        try await Task.sleep(for: .milliseconds(2200))
        let finalCalls = await reader.calls
        XCTAssertEqual(finalCalls, stoppedCalls)
    }
}
