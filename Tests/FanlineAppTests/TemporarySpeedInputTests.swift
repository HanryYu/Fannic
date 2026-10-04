import XCTest
import FanlineHardware
@testable import Fanline

final class TemporarySpeedInputTests: XCTestCase {
    private func fan(_ lower: Double, _ upper: Double) -> FanReading {
        FanReading(id: 0, name: "Test fan", actualRPM: 3000, minRPM: lower, maxRPM: upper)
    }

    func testFixedTargetMustFitEveryFan() {
        XCTAssertEqual(TemporarySpeedInput.limits(for: [fan(1200, 6500), fan(2300, 5900)]), 2300...5900)
        XCTAssertNil(TemporarySpeedInput.limits(for: [fan(1200, 2000), fan(3000, 5000)]))
    }

    func testMissingOrInvalidHardwareDisablesInput() {
        XCTAssertNil(TemporarySpeedInput.limits(for: []))
        XCTAssertNil(TemporarySpeedInput.limits(for: [fan(3000, 3000)]))
        XCTAssertNil(TemporarySpeedInput.limits(for: [fan(.nan, 5000)]))
        XCTAssertNil(TemporarySpeedInput.limits(for: [fan(1200, .infinity)]))
        XCTAssertNil(TemporarySpeedInput.validatedRPM("3000", limits: nil))
    }

    func testTypedRPMRequiresFiniteWholeValueInsideLimits() {
        for text in ["", "NaN", "inf", "-1", "2200", "6000", "2500.5", "3000 RPM"] {
            XCTAssertNil(TemporarySpeedInput.validatedRPM(text, limits: 2300...5900), text)
        }
        XCTAssertEqual(TemporarySpeedInput.validatedRPM("2300", limits: 2300...5900), 2300)
        XCTAssertEqual(TemporarySpeedInput.validatedRPM("5900", limits: 2300...5900), 5900)
        XCTAssertEqual(TemporarySpeedInput.validatedRPM(" 3000 ", limits: 2300...5900), 3000)
    }
}
