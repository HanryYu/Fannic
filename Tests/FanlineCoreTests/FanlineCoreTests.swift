import Foundation
import XCTest
@testable import FanlineCore

final class FanlineCoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    private func profile(
        name: String = "Test",
        points: [(Double, Double)] = [(20, 1_000), (60, 3_000), (100, 5_000)]
    ) -> FanProfile {
        FanProfile(
            name: name,
            points: points.map { CurvePoint(temperature: $0.0, rpm: $0.1) }
        )
    }

    private func decisionRPM(_ decision: ControlDecision, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard case let .setRPM(rpm) = decision else {
            XCTFail("Expected a setRPM decision, got \(decision)", file: file, line: line)
            return -1
        }
        return rpm
    }

    private func assertAutomatic(
        _ decision: ControlDecision,
        _ reason: AutomaticReason,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(decision, .systemAutomatic(reason: reason), file: file, line: line)
    }

    func testCurvePointHasStableIdentityAndRoundTripsCodable() throws {
        let id = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
        let point = CurvePoint(id: id, temperature: 42.5, rpm: 2_345)
        let data = try JSONEncoder().encode(point)
        XCTAssertEqual(try JSONDecoder().decode(CurvePoint.self, from: data), point)
        XCTAssertEqual(point.id, id)
    }

    func testPresetCurvesAreValidAndUseProductValues() throws {
        XCTAssertEqual(FanProfile.presets.map(\.name), ["Balanced", "Quiet", "Cooling"])
        for preset in FanProfile.presets {
            XCTAssertEqual(try preset.validated(), preset)
        }
        XCTAssertEqual(FanProfile.presets[0].points.map(\.rpm), [1_500, 2_000, 3_200, 4_400, 6_000])
        XCTAssertEqual(FanProfile.presets[1].points.map(\.rpm), [1_200, 1_500, 2_600, 4_200, 6_000])
        XCTAssertEqual(FanProfile.presets[2].points.map(\.rpm), [1_800, 2_500, 3_500, 4_800, 6_000])
    }

    func testLinearInterpolationAndEndpointClamping() {
        let curve = profile(points: [(30, 1_000), (50, 3_000), (80, 6_000)])
        XCTAssertEqual(curve.rpm(at: 10), 1_000)
        XCTAssertEqual(curve.rpm(at: 30), 1_000)
        XCTAssertEqual(curve.rpm(at: 40), 2_000, accuracy: 0.000_001)
        XCTAssertEqual(curve.rpm(at: 50), 3_000)
        XCTAssertEqual(curve.rpm(at: 65), 4_500, accuracy: 0.000_001)
        XCTAssertEqual(curve.rpm(at: 80), 6_000)
        XCTAssertEqual(curve.rpm(at: 200), 6_000)
    }

    func testNonFiniteTemperatureNeverReachesHardwareCommand() throws {
        var controller = CurveController(policy: ControlPolicy(criticalTemperature: 100))
        try controller.setProfile(profile())

        assertAutomatic(controller.update(temperature: .nan, timestamp: t0, at: t0), .invalidSample)
        XCTAssertTrue(controller.mode.isSystemAutomatic)
        XCTAssertNil(controller.update(temperature: .infinity, timestamp: t0, at: t0).targetRPM)
    }

    func testValidationRejectsNamePointCountAndNonFiniteValues() {
        XCTAssertThrowsError(try FanProfile(name: " \n\t", points: [(20, 0), (30, 1)].map { CurvePoint(temperature: $0.0, rpm: $0.1) }).validated()) { error in
            XCTAssertEqual(error as? FanProfile.ValidationError, .nameEmpty)
        }
        XCTAssertThrowsError(try FanProfile(name: "one", points: [CurvePoint(temperature: 20, rpm: 0)]).validated()) { error in
            XCTAssertEqual(error as? FanProfile.ValidationError, .pointCountOutOfRange(actual: 1))
        }
        XCTAssertThrowsError(try profile(name: String(repeating: "x", count: 41)).validated()) { error in
            XCTAssertEqual(error as? FanProfile.ValidationError, .nameTooLong(actual: 41, maximum: 40))
        }
        XCTAssertThrowsError(try profile(points: [(20, .nan), (50, 2_000)]).validated()) { error in
            XCTAssertEqual(error as? FanProfile.ValidationError, .nonFinitePoint(index: 0))
        }
        XCTAssertThrowsError(try profile(points: [(19.999, 0), (50, 2_000)]).validated()) { error in
            XCTAssertEqual(error as? FanProfile.ValidationError, .temperatureOutOfRange(index: 0, value: 19.999))
        }
        XCTAssertThrowsError(try profile(points: Array(repeating: (20.0, 0.0), count: 13)).validated()) { error in
            XCTAssertEqual(error as? FanProfile.ValidationError, .pointCountOutOfRange(actual: 13))
        }
    }

    func testValidationRejectsDuplicateAndUnsortedNodesAndDecreasingRPM() {
        let duplicateID = UUID()
        let duplicate = FanProfile(name: "duplicate", points: [
            CurvePoint(id: duplicateID, temperature: 20, rpm: 0),
            CurvePoint(id: duplicateID, temperature: 30, rpm: 100)
        ])
        XCTAssertThrowsError(try duplicate.validated()) { error in
            guard case let .duplicatePointID(index, firstIndex, id) = error as? FanProfile.ValidationError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(index, 1)
            XCTAssertEqual(firstIndex, 0)
            XCTAssertEqual(id, duplicateID)
        }

        XCTAssertThrowsError(try profile(points: [(20, 0), (40, 1_000), (40, 2_000)]).validated()) { error in
            guard case let .temperatureNotStrictlyIncreasing(index, _, _) = error as? FanProfile.ValidationError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(index, 2)
        }
        XCTAssertThrowsError(try profile(points: [(50, 0), (40, 1_000)]).validated()) { error in
            guard case let .temperatureNotStrictlyIncreasing(index, _, _) = error as? FanProfile.ValidationError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(index, 1)
        }
        XCTAssertThrowsError(try profile(points: [(20, 2_000), (40, 1_000)]).validated()) { error in
            guard case let .rpmDecreases(index, _, _) = error as? FanProfile.ValidationError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(index, 1)
        }
        XCTAssertThrowsError(try profile(points: [(20, 0), (40, 10_001)]).validated()) { error in
            XCTAssertEqual(error as? FanProfile.ValidationError, .rpmOutOfRange(index: 1, value: 10_001))
        }
    }

    func testValidationTrimsNameButDoesNotMutateInput() throws {
        let original = profile(name: "  Office  ")
        let validated = try original.validated()
        XCTAssertEqual(validated.name, "Office")
        XCTAssertEqual(original.name, "  Office  ")
    }

    func testControllerClampsAndRampsFastUpSlowDown() throws {
        let policy = ControlPolicy(
            minRPM: 1_000,
            maxRPM: 5_000,
            rampUpRPMPerSecond: 2_000,
            rampDownRPMPerSecond: 500,
            temperatureDeadband: 0,
            staleSampleTimeout: 10,
            criticalTemperature: 110,
            leaseHeartbeatTimeout: 10
        )
        var controller = CurveController(policy: policy)
        try controller.setProfile(profile(points: [(20, 0), (100, 10_000)]))

        XCTAssertEqual(decisionRPM(controller.update(temperature: 100, timestamp: t0, at: t0)), 5_000)
        XCTAssertEqual(decisionRPM(controller.update(temperature: 20, timestamp: t0.addingTimeInterval(1), at: t0.addingTimeInterval(1))), 4_500)
        XCTAssertEqual(decisionRPM(controller.update(temperature: 20, timestamp: t0.addingTimeInterval(2), at: t0.addingTimeInterval(2))), 4_000)
        XCTAssertEqual(decisionRPM(controller.update(temperature: 100, timestamp: t0.addingTimeInterval(2.5), at: t0.addingTimeInterval(2.5))), 5_000)
    }

    func testTemperatureDeadbandHoldsCurveTarget() throws {
        let policy = ControlPolicy(
            rampUpRPMPerSecond: 100_000,
            rampDownRPMPerSecond: 100_000,
            temperatureDeadband: 2,
            staleSampleTimeout: 10,
            criticalTemperature: 110
        )
        var controller = CurveController(policy: policy)
        try controller.setProfile(profile(points: [(20, 1_000), (40, 3_000)]))
        XCTAssertEqual(decisionRPM(controller.update(temperature: 30, timestamp: t0, at: t0)), 2_000)
        XCTAssertEqual(decisionRPM(controller.update(temperature: 31, timestamp: t0.addingTimeInterval(1), at: t0.addingTimeInterval(1))), 2_000)
        XCTAssertEqual(decisionRPM(controller.update(temperature: 33, timestamp: t0.addingTimeInterval(2), at: t0.addingTimeInterval(2))), 2_300, accuracy: 0.000_001)
    }

    func testStaleAndOutOfOrderSamplesReturnSystemAutomatic() throws {
        var controller = CurveController(policy: ControlPolicy(staleSampleTimeout: 5, criticalTemperature: 110))
        try controller.setProfile(profile())
        let old = t0.addingTimeInterval(-6)
        assertAutomatic(controller.update(temperature: 50, timestamp: old, at: t0), .staleSample)

        var second = CurveController(policy: ControlPolicy(staleSampleTimeout: 10, criticalTemperature: 110))
        try second.setProfile(profile())
        _ = second.update(temperature: 50, timestamp: t0, at: t0)
        assertAutomatic(second.update(temperature: 50, timestamp: t0.addingTimeInterval(-1), at: t0.addingTimeInterval(1)), .staleSample)
    }

    func testOverheatHandsControlBackToSystemAutomatic() throws {
        var controller = CurveController(policy: ControlPolicy(criticalTemperature: 90))
        try controller.setProfile(profile())
        assertAutomatic(controller.update(temperature: 90, timestamp: t0, at: t0), .overheat)
        XCTAssertTrue(controller.mode.isSystemAutomatic)
        XCTAssertEqual(controller.currentRPM, controller.policy.minimumRPM)
    }

    func testTimedOverrideExpiresAndIsClamped() throws {
        let policy = ControlPolicy(minRPM: 1_000, maxRPM: 4_000, rampUpRPMPerSecond: 100_000, staleSampleTimeout: 10, leaseHeartbeatTimeout: 20)
        var controller = CurveController(policy: policy)
        let lease = try controller.beginOverride(rpm: 10_000, duration: .seconds(10), at: t0)
        XCTAssertEqual(lease.expiresAt, t0.addingTimeInterval(10))
        XCTAssertEqual(decisionRPM(controller.update(temperature: 50, timestamp: t0, at: t0)), 4_000)
        XCTAssertFalse(controller.advance(to: t0.addingTimeInterval(9)).isSystemAutomatic)
        assertAutomatic(controller.advance(to: t0.addingTimeInterval(10)), .leaseExpired)
        XCTAssertTrue(controller.mode.isSystemAutomatic)
    }

    func testUntilStoppedOverrideStillRequiresHeartbeat() throws {
        let policy = ControlPolicy(rampUpRPMPerSecond: 100_000, staleSampleTimeout: 10, leaseHeartbeatTimeout: 5)
        var controller = CurveController(policy: policy)
        _ = try controller.beginOverride(rpm: 2_500, duration: .untilStopped, at: t0)
        _ = controller.update(temperature: 50, timestamp: t0, at: t0)
        XCTAssertFalse(controller.mode.isSystemAutomatic)
        assertAutomatic(controller.advance(to: t0.addingTimeInterval(5.001)), .leaseExpired)
    }

    func testHeartbeatKeepsLeaseAliveButCannotExtendDuration() throws {
        let policy = ControlPolicy(staleSampleTimeout: 10, leaseHeartbeatTimeout: 3)
        var controller = CurveController(policy: policy)
        _ = try controller.beginOverride(rpm: 2_500, duration: .seconds(10), at: t0)
        XCTAssertTrue(controller.heartbeatOverride(at: t0.addingTimeInterval(2)))
        _ = controller.advance(to: t0.addingTimeInterval(4))
        XCTAssertFalse(controller.mode.isSystemAutomatic)
        assertAutomatic(controller.advance(to: t0.addingTimeInterval(10)), .leaseExpired)
        XCTAssertFalse(controller.heartbeatOverride(at: t0.addingTimeInterval(11)))
    }

    func testMalformedTimedLeaseCannotBecomeUntilStopped() {
        var lease = OverrideLease(rpm: 2_000, duration: .seconds(.nan), startedAt: t0)
        XCTAssertFalse(lease.isActive(at: t0, heartbeatTimeout: 30))
        XCTAssertTrue(lease.isExpired(at: t0, heartbeatTimeout: 30))
        XCTAssertFalse(lease.heartbeat(at: t0.addingTimeInterval(1)))
    }

    func testSleepHandsBackAndWakeRequiresFreshSample() throws {
        let policy = ControlPolicy(rampUpRPMPerSecond: 100_000, staleSampleTimeout: 10, criticalTemperature: 110)
        var controller = CurveController(policy: policy)
        try controller.setProfile(profile())
        _ = controller.update(temperature: 60, timestamp: t0, at: t0)

        controller.sleep(at: t0.addingTimeInterval(1))
        assertAutomatic(controller.update(temperature: 60, timestamp: t0.addingTimeInterval(1), at: t0.addingTimeInterval(1)), .sleeping)
        XCTAssertFalse(controller.mode.isSystemAutomatic)

        controller.wake(at: t0.addingTimeInterval(10))
        assertAutomatic(controller.update(temperature: 60, timestamp: t0.addingTimeInterval(9), at: t0.addingTimeInterval(10)), .awaitingFreshSample)
        XCTAssertFalse(controller.mode.isSystemAutomatic)
        XCTAssertEqual(decisionRPM(controller.update(temperature: 60, timestamp: t0.addingTimeInterval(10), at: t0.addingTimeInterval(10))), 3_000)
    }

    func testDisconnectCancelsOverride() throws {
        var controller = CurveController(policy: ControlPolicy(staleSampleTimeout: 10))
        _ = try controller.beginOverride(rpm: 2_000, duration: .untilStopped, at: t0)
        controller.clientDisconnected(at: t0.addingTimeInterval(1))
        assertAutomatic(controller.lastDecision, .clientDisconnected)
        XCTAssertNil(controller.overrideLease)
    }

    func testProfileDocumentValidatesVersionAndRoundTrips() throws {
        let input = profile(name: "  Office  ")
        let document = try ProfileDocument(profiles: [input])
        XCTAssertEqual(document.profiles[0].name, "Office")
        let data = try document.encoded()
        XCTAssertEqual(try ProfileDocument.decode(data), document)

        XCTAssertThrowsError(try ProfileDocument(version: 2, profiles: [input])) { error in
            XCTAssertEqual(error as? ProfileDocument.ValidationError, .unsupportedVersion(2))
        }
        XCTAssertThrowsError(try ProfileDocument(profiles: [document.profiles[0], document.profiles[0]])) { error in
            XCTAssertEqual(error as? ProfileDocument.ValidationError, .duplicateProfileID(document.profiles[0].id))
        }
        XCTAssertThrowsError(try ProfileDocument(profiles: [])) { error in
            XCTAssertEqual(error as? ProfileDocument.ValidationError, .profileCountOutOfRange(actual: 0))
        }
        let tooMany = (0..<65).map { _ in profile() }
        XCTAssertThrowsError(try ProfileDocument(profiles: tooMany)) { error in
            XCTAssertEqual(error as? ProfileDocument.ValidationError, .profileCountOutOfRange(actual: 65))
        }
    }

    func testProfileDocumentRejectsInvalidJSONVersion() {
        let data = Data(#"{"version":2,"profiles":[]}"#.utf8)
        XCTAssertThrowsError(try ProfileDocument.decode(data)) { error in
            XCTAssertEqual(error as? ProfileDocument.ValidationError, .unsupportedVersion(2))
        }
    }

    func testProfileDocumentRejectsOversizedInputBeforeDecoding() {
        let data = Data(repeating: 0, count: ProfileDocument.maximumEncodedSize + 1)
        XCTAssertThrowsError(try ProfileDocument.decode(data)) { error in
            XCTAssertEqual(
                error as? ProfileDocument.ValidationError,
                .fileTooLarge(actual: ProfileDocument.maximumEncodedSize + 1, maximum: ProfileDocument.maximumEncodedSize)
            )
        }
    }
}
