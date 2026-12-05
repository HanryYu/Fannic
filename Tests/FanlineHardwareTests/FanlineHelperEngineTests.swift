import Foundation
import XCTest
import FanlineCore
import FanlineHardware
import FanlineHelper

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var dateValue: Date
    private var uptimeValue: UInt64 = 0

    init(date: Date) {
        dateValue = date
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return dateValue
    }

    func uptime() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return uptimeValue
    }

    func advance(_ interval: TimeInterval) {
        lock.lock()
        dateValue = dateValue.addingTimeInterval(interval)
        uptimeValue += UInt64(max(0, interval) * 1_000_000_000)
        lock.unlock()
    }
}

/// A deterministic hardware double. It changes its read-back mode and target
/// only through the injected operations, so these tests never open AppleSMC.
private final class FakeHardware: @unchecked Sendable {
    private let lock = NSLock()
    private let clock: TestClock
    private var temperatureValue: Double = 50
    private var modeValue = "automatic"
    private var fansValue: [FanReading]
    private var automaticFailuresRemaining = 0
    private var speedFailureID: Int?
    private let requiresFirmwareHandoff: Bool
    private var firmwareHandoffEnabled = false
    private var handoffFailuresRemaining = 0
    private(set) var handoffEvents: [Bool] = []
    private(set) var speedCallCount = 0
    private(set) var automaticCallCount = 0

    init(clock: TestClock, fanCount: Int = 1, requiresFirmwareHandoff: Bool = false) {
        self.clock = clock
        self.requiresFirmwareHandoff = requiresFirmwareHandoff
        self.fansValue = (0..<max(1, fanCount)).map {
            FanReading(id: $0, name: "Fan \($0)", actualRPM: 1_000,
                       minRPM: 1_000, maxRPM: 6_000, mode: "automatic")
        }
    }

    func setTemperature(_ value: Double) {
        lock.lock()
        temperatureValue = value
        lock.unlock()
    }

    func failNextAutomaticRestore(count: Int = 1) {
        lock.lock()
        automaticFailuresRemaining += max(0, count)
        lock.unlock()
    }

    func failSpeed(on id: Int) {
        lock.lock()
        speedFailureID = id
        lock.unlock()
    }

    func failNextFirmwareHandoff(count: Int = 1) {
        lock.lock()
        handoffFailuresRemaining += max(0, count)
        lock.unlock()
    }

    func isFirmwareHandoffEnabled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return firmwareHandoffEnabled
    }

    func snapshot() -> HardwareSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return HardwareSnapshot(timestamp: clock.now(),
                                fans: fansValue,
                                temperature: temperatureValue,
                                temperatureSource: "built-in CPU/GPU aggregate",
                                thermalState: "nominal",
                                controlAvailability: "available",
                                controlReason: nil,
                                mode: modeValue)
    }

    func setAutomatic() throws {
        lock.lock()
        if automaticFailuresRemaining > 0 {
            automaticFailuresRemaining -= 1
            automaticCallCount += 1
            lock.unlock()
            throw FanlineIPCError.hardwareFailure("injected restore failure")
        }
        automaticCallCount += 1
        modeValue = "automatic"
        fansValue = fansValue.map {
            FanReading(id: $0.id, name: $0.name, actualRPM: $0.actualRPM,
                       minRPM: $0.minRPM, maxRPM: $0.maxRPM,
                       mode: "automatic", targetRPM: nil)
        }
        lock.unlock()
    }

    func setSpeed(_ id: Int, _ rpm: Double) throws {
        lock.lock()
        defer { lock.unlock() }
        guard fansValue.contains(where: { $0.id == id }) else {
            throw FanlineIPCError.hardwareFailure("unknown fan")
        }
        if requiresFirmwareHandoff && !firmwareHandoffEnabled {
            throw FanlineIPCError.hardwareFailure("firmware handoff is not enabled")
        }
        if speedFailureID == id {
            speedFailureID = nil
            throw FanlineIPCError.hardwareFailure("injected speed write failure for fan \(id)")
        }
        speedCallCount += 1
        modeValue = "manual"
        fansValue = fansValue.map {
            guard $0.id == id else { return $0 }
            return FanReading(id: $0.id, name: $0.name, actualRPM: rpm,
                              minRPM: $0.minRPM, maxRPM: $0.maxRPM,
                              mode: "manual", targetRPM: rpm)
        }
    }

    func setFirmwareHandoff(_ enabled: Bool) throws {
        lock.lock()
        handoffEvents.append(enabled)
        if enabled && handoffFailuresRemaining > 0 {
            handoffFailuresRemaining -= 1
            lock.unlock()
            throw FanlineIPCError.hardwareFailure("injected firmware handoff failure")
        }
        firmwareHandoffEnabled = enabled
        lock.unlock()
    }
}

final class FanlineHelperEngineTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 10_000)

    private func profile() -> FanProfile {
        FanProfile(name: "Office", points: [
            CurvePoint(temperature: 20, rpm: 1_000),
            CurvePoint(temperature: 80, rpm: 6_000)
        ])
    }

    private func makeEngine(clock: TestClock,
                            hardware: FakeHardware,
                            requiresFirmwareHandoff: Bool = false) throws -> (FanlineHelperEngine, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FanlineHelperEngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stateURL = directory.appendingPathComponent("managed-state.json")
        let firmwareHandoff: (@Sendable (Bool) throws -> Void)?
        if requiresFirmwareHandoff {
            firmwareHandoff = { enabled in
                try hardware.setFirmwareHandoff(enabled)
            }
        } else {
            firmwareHandoff = nil
        }
        let operations = FanlineHelperOperations(
            snapshot: { hardware.snapshot() },
            setAutomatic: { try hardware.setAutomatic() },
            setSpeed: { try hardware.setSpeed($0, $1) },
            setFirmwareHandoff: firmwareHandoff
        )
        let engine = FanlineHelperEngine(
            operations: operations,
            stateURL: stateURL,
            heartbeatTimeout: 6,
            clock: FanlineHelperClock(now: { clock.now() }, uptimeNanoseconds: { clock.uptime() })
        )
        return (engine, directory)
    }

    func testCurveRefreshIsThrottledByMonotonicSecond() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock)
        let (engine, directory) = try makeEngine(clock: clock, hardware: hardware)
        defer { try? FileManager.default.removeItem(at: directory) }

        let applied = engine.process(.apply(profile()))
        XCTAssertEqual(applied.mode, "profile")
        XCTAssertEqual(hardware.speedCallCount, 1)

        hardware.setTemperature(70)
        clock.advance(0.5)
        XCTAssertEqual(engine.process(.status).mode, "profile")
        XCTAssertEqual(hardware.speedCallCount, 1, "sub-second status polling must not advance the curve")

        clock.advance(0.6)
        XCTAssertEqual(engine.process(.status).mode, "profile")
        XCTAssertEqual(hardware.speedCallCount, 2, "the next monotonic-second tick may apply the ramped target")
    }

    func testCurveRefreshCannotRenewHeartbeatLease() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock)
        let (engine, directory) = try makeEngine(clock: clock, hardware: hardware)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(engine.process(.apply(profile())).mode, "profile")
        hardware.setTemperature(70)
        clock.advance(1.1)
        XCTAssertEqual(engine.process(.status).mode, "profile")
        XCTAssertEqual(hardware.automaticCallCount, 0)

        // The profile refresh above must not move the lease deadline. Without
        // an explicit heartbeat, the six-second lease restores automatic.
        clock.advance(5.1)
        XCTAssertEqual(engine.process(.status).mode, "automatic")
        XCTAssertEqual(hardware.automaticCallCount, 1)
    }

    func testOverrideSafetyCheckRestoresOnCriticalTemperature() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock)
        let (engine, directory) = try makeEngine(clock: clock, hardware: hardware)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(engine.process(.override(rpm: 2_500, duration: nil)).mode, "override")
        hardware.setTemperature(100)
        clock.advance(1)
        XCTAssertEqual(engine.process(.status).mode, "automatic")
        XCTAssertEqual(hardware.automaticCallCount, 1)
    }

    func testPendingRestoreRetriesBeforeAnyCurveWrite() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock)
        let (engine, directory) = try makeEngine(clock: clock, hardware: hardware)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(engine.process(.apply(profile())).mode, "profile")
        let writesBeforeRestore = hardware.speedCallCount
        hardware.failNextAutomaticRestore()
        clock.advance(6.1)

        // The lease expiry attempts recovery, but the injected write fails.
        // The dirty/pending marker must prevent this tick from evaluating the
        // profile again.
        XCTAssertEqual(engine.process(.status).mode, "recovering")
        XCTAssertEqual(hardware.speedCallCount, writesBeforeRestore)

        // The next tick retries recovery first and only then reports automatic.
        XCTAssertEqual(engine.process(.status).mode, "automatic")
        XCTAssertEqual(hardware.speedCallCount, writesBeforeRestore)
        XCTAssertEqual(hardware.automaticCallCount, 2)
    }

    func testPendingRestoreBlocksControlAndHeartbeatUntilRecovery() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock)
        let (engine, directory) = try makeEngine(clock: clock, hardware: hardware)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(engine.process(.apply(profile())).mode, "profile")
        let writesBeforeRestore = hardware.speedCallCount
        hardware.failNextAutomaticRestore(count: 3)
        clock.advance(6.1)

        // tickLocked has to retry recovery before dispatching the command;
        // after that retry fails, no custom write or lease renewal is allowed.
        let blockedApply = engine.process(.apply(profile()))
        XCTAssertEqual(blockedApply.mode, "recovering")
        XCTAssertEqual(hardware.speedCallCount, writesBeforeRestore)
        XCTAssertEqual(hardware.automaticCallCount, 1)

        let blockedOverride = engine.process(.override(rpm: 2_500, duration: 10))
        XCTAssertEqual(blockedOverride.mode, "recovering")
        XCTAssertEqual(hardware.speedCallCount, writesBeforeRestore)
        XCTAssertEqual(hardware.automaticCallCount, 2)

        let blockedHeartbeat = engine.process(.heartbeat)
        XCTAssertEqual(blockedHeartbeat.mode, "recovering")
        XCTAssertEqual(hardware.speedCallCount, writesBeforeRestore)
        XCTAssertEqual(hardware.automaticCallCount, 3)
        XCTAssertTrue(blockedHeartbeat.error?.contains("heartbeat lease was not renewed") == true)

        // A later retry succeeds and status can observe the confirmed recovery.
        XCTAssertEqual(engine.process(.status).mode, "automatic")
        XCTAssertEqual(hardware.speedCallCount, writesBeforeRestore)
        XCTAssertEqual(hardware.automaticCallCount, 4)
    }

    func testPartialSpeedWriteRestoresEveryFan() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock, fanCount: 2)
        let (engine, directory) = try makeEngine(clock: clock, hardware: hardware)
        defer { try? FileManager.default.removeItem(at: directory) }

        hardware.failSpeed(on: 1)
        let reply = engine.process(.apply(profile()))

        XCTAssertEqual(reply.mode, "automatic")
        XCTAssertEqual(hardware.speedCallCount, 1, "the first fan write happened before the second failed")
        XCTAssertEqual(hardware.automaticCallCount, 1, "a partial write must immediately attempt recovery")
        let snapshot = hardware.snapshot()
        XCTAssertEqual(snapshot.fans.count, 2)
        XCTAssertTrue(snapshot.fans.allSatisfy { $0.mode == "automatic" })
        XCTAssertEqual(snapshot.mode, "automatic")
    }

    func testFirmwareHandoffCompletesAsynchronouslyOneFanPerTick() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock, fanCount: 2, requiresFirmwareHandoff: true)
        let (engine, directory) = try makeEngine(clock: clock,
                                                  hardware: hardware,
                                                  requiresFirmwareHandoff: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // The first Ftst request is transiently rejected. The XPC call still
        // returns promptly in the preparing state; the watchdog retries later.
        hardware.failNextFirmwareHandoff()
        let preparing = engine.process(.apply(profile()))
        XCTAssertEqual(preparing.mode, "preparing")
        XCTAssertNil(preparing.error)
        XCTAssertEqual(hardware.speedCallCount, 0)
        XCTAssertEqual(hardware.handoffEvents, [true])

        // A rising temperature while the handoff is pending must be reflected
        // in the same fresh target group sent to both fans.
        hardware.setTemperature(70)
        clock.advance(1.1)
        let completed = engine.process(.status)
        XCTAssertEqual(completed.mode, "profile")
        XCTAssertEqual(hardware.speedCallCount, 2)
        XCTAssertTrue(hardware.isFirmwareHandoffEnabled())
        XCTAssertEqual(hardware.handoffEvents, [true, true])
        let targets = hardware.snapshot().fans.compactMap(\.targetRPM)
        XCTAssertEqual(targets.count, 2)
        XCTAssertTrue(targets.allSatisfy { $0 > 3_500 }, "the fresh 70°C sample must raise both targets")
    }

    func testFirmwareHandoffTimeoutRestoresAutomaticAndFtstZero() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock, requiresFirmwareHandoff: true)
        let (engine, directory) = try makeEngine(clock: clock,
                                                  hardware: hardware,
                                                  requiresFirmwareHandoff: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        hardware.failNextFirmwareHandoff(count: 100)
        XCTAssertEqual(engine.process(.apply(profile())).mode, "preparing")
        clock.advance(9.1)
        let reply = engine.process(.status)

        XCTAssertEqual(reply.mode, "automatic")
        XCTAssertTrue(reply.error?.contains("timed out") == true)
        XCTAssertEqual(hardware.speedCallCount, 0)
        XCTAssertEqual(hardware.handoffEvents.last, false)
        XCTAssertFalse(hardware.isFirmwareHandoffEnabled())
        XCTAssertEqual(hardware.automaticCallCount, 1)
    }

    func testCancelPreparingRestoresAutomaticAndFtstZero() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock, requiresFirmwareHandoff: true)
        let (engine, directory) = try makeEngine(clock: clock,
                                                  hardware: hardware,
                                                  requiresFirmwareHandoff: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(engine.process(.apply(profile())).mode, "preparing")
        let cancelled = engine.process(.cancel)

        XCTAssertEqual(cancelled.mode, "automatic")
        XCTAssertEqual(hardware.speedCallCount, 0)
        XCTAssertEqual(hardware.handoffEvents, [true, false])
        XCTAssertFalse(hardware.isFirmwareHandoffEnabled())
    }

    func testFailedPreparingRecoveryReportsItsError() {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock)
        let operations = FanlineHelperOperations(
            snapshot: { hardware.snapshot() },
            setAutomatic: { try hardware.setAutomatic() },
            setSpeed: { try hardware.setSpeed($0, $1) },
            setFirmwareHandoff: { enabled in
                if !enabled { throw FanlineIPCError.hardwareFailure("injected handoff release failure") }
            }
        )
        let engine = FanlineHelperEngine(
            operations: operations,
            stateURL: nil,
            clock: FanlineHelperClock(now: { clock.now() }, uptimeNanoseconds: { clock.uptime() })
        )
        XCTAssertEqual(engine.process(.override(rpm: 2_000, duration: 10)).mode, "preparing")

        let cancelled = engine.process(.cancel)
        XCTAssertEqual(cancelled.mode, "recovering")
        XCTAssertTrue(cancelled.error?.contains("injected handoff release failure") == true)
        XCTAssertEqual(hardware.speedCallCount, 0)
    }

    func testDisconnectRestoreFailureCannotStartAnotherControlRequest() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock, fanCount: 2, requiresFirmwareHandoff: true)
        let (engine, directory) = try makeEngine(clock: clock,
                                                  hardware: hardware,
                                                  requiresFirmwareHandoff: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(engine.process(.apply(profile())).mode, "preparing")
        clock.advance(1.1)
        XCTAssertEqual(engine.process(.status).mode, "profile")
        let writesBeforeDisconnect = hardware.speedCallCount
        // The first failed release happens on disconnect. Keep a second
        // failure queued so the command arriving during pending recovery also
        // observes the recovering boundary instead of reopening control.
        hardware.failNextAutomaticRestore(count: 2)
        engine.clientDisconnected()

        // The failed restore is retried before the command, but the command
        // remains rejected because recovery is still pending at its arrival.
        let blocked = engine.process(.apply(profile()))
        XCTAssertEqual(blocked.mode, "recovering")
        XCTAssertTrue(blocked.error?.contains("pending") == true)
        XCTAssertEqual(hardware.speedCallCount, writesBeforeDisconnect)
        XCTAssertEqual(hardware.handoffEvents.last, false)
        XCTAssertFalse(hardware.isFirmwareHandoffEnabled())
    }

    func testFirmwareHandoffOverrideStartsDurationAfterConfirmation() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock, requiresFirmwareHandoff: true)
        let (engine, directory) = try makeEngine(clock: clock,
                                                  hardware: hardware,
                                                  requiresFirmwareHandoff: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let preparing = engine.process(.override(rpm: 2_500, duration: 3))
        XCTAssertEqual(preparing.mode, "preparing")
        XCTAssertNil(preparing.expiresAt)
        XCTAssertEqual(hardware.speedCallCount, 0)

        clock.advance(1.1)
        let completed = engine.process(.status)
        XCTAssertEqual(completed.mode, "override")
        XCTAssertEqual(hardware.speedCallCount, 1)
        guard let expiresAt = completed.expiresAt else {
            return XCTFail("a confirmed timed override must expose its expiration")
        }
        XCTAssertEqual(expiresAt.timeIntervalSince(clock.now()), 3, accuracy: 0.001)
    }

    func testTimedOverrideExpiresAndRestoresAutomatic() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock)
        let (engine, directory) = try makeEngine(clock: clock, hardware: hardware)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(engine.process(.override(rpm: 2_500, duration: 2)).mode, "override")
        clock.advance(2.1)
        let reply = engine.process(.status)

        XCTAssertEqual(reply.mode, "automatic")
        XCTAssertEqual(hardware.automaticCallCount, 1)
        XCTAssertNil(reply.expiresAt)
    }

    func testEditedRunningCurveUpdatesWithoutSecondHandoff() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock, requiresFirmwareHandoff: true)
        let (engine, directory) = try makeEngine(clock: clock, hardware: hardware, requiresFirmwareHandoff: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        var running = profile()
        XCTAssertEqual(engine.process(.apply(running)).mode, "preparing")
        clock.advance(1.1)
        XCTAssertEqual(engine.process(.status).mode, "profile")
        let handoffs = hardware.handoffEvents.count
        let before = try XCTUnwrap(hardware.snapshot().fans.first?.targetRPM)

        // The same profile with a gentler curve keeps the confirmed manual mode.
        running.points[1].rpm = 3_000
        clock.advance(1.1)
        let edited = engine.process(.apply(running))
        XCTAssertEqual(edited.mode, "profile")
        XCTAssertNil(edited.error)
        XCTAssertEqual(edited.activeProfileID, running.id)
        XCTAssertEqual(hardware.handoffEvents.count, handoffs)
        XCTAssertLessThan(try XCTUnwrap(hardware.snapshot().fans.first?.targetRPM), before)

        // A different profile still goes through the full handoff.
        let other = FanProfile(name: "Other", points: [
            CurvePoint(temperature: 20, rpm: 1_200),
            CurvePoint(temperature: 80, rpm: 5_000)
        ])
        XCTAssertEqual(engine.process(.apply(other)).mode, "preparing")
        clock.advance(1.1)
        XCTAssertEqual(engine.process(.heartbeat).mode, "profile")

        // A failed write during an in-place edit returns control to the system.
        var broken = other
        broken.points[1].rpm = 6_000
        hardware.failSpeed(on: 0)
        let failed = engine.process(.apply(broken))
        XCTAssertEqual(failed.mode, "automatic")
        XCTAssertNotNil(failed.error)
        XCTAssertFalse(hardware.isFirmwareHandoffEnabled())
    }

    func testClientDisconnectRestoresOnlyManagedControl() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock)
        let (engine, directory) = try makeEngine(clock: clock, hardware: hardware)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(engine.process(.override(rpm: 2_500, duration: nil)).mode, "override")
        engine.clientDisconnected()

        XCTAssertEqual(engine.process(.status).mode, "automatic")
        XCTAssertEqual(hardware.automaticCallCount, 1)
    }

    func testOversizedIPCRequestIsRejectedBeforeDecode() throws {
        let clock = TestClock(date: t0)
        let hardware = FakeHardware(clock: clock)
        let (engine, directory) = try makeEngine(clock: clock, hardware: hardware)
        defer { try? FileManager.default.removeItem(at: directory) }

        let oversized = Data(repeating: 0x41, count: 1_048_577)
        let replyData = engine.handle(oversized)
        let reply = try JSONDecoder().decode(ServiceReply.self, from: replyData)

        XCTAssertEqual(reply.mode, "unavailable")
        XCTAssertTrue(reply.error?.contains("1 MB") == true)
        XCTAssertEqual(hardware.speedCallCount, 0)
        XCTAssertEqual(hardware.automaticCallCount, 0)
    }

    func testIPCReplyCarriesLeaseAndProfileIdentity() throws {
        let profileID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
        let snapshot = HardwareSnapshot(timestamp: t0,
                                        fans: [FanReading(id: 0, name: "Fan 0", actualRPM: 1_000,
                                                          minRPM: 1_000, maxRPM: 6_000)],
                                        temperature: 50,
                                        temperatureSource: "built-in CPU/GPU aggregate",
                                        thermalState: "nominal")
        let reply = ServiceReply(snapshot: snapshot, mode: "override",
                                 expiresAt: t0.addingTimeInterval(30), activeProfileID: profileID)
        let encoded = try JSONEncoder().encode(reply)
        XCTAssertEqual(try JSONDecoder().decode(ServiceReply.self, from: encoded), reply)
    }
}
