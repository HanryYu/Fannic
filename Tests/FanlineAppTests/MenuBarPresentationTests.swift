import XCTest
import FanlineCore
import FanlineHardware
@testable import Fanline

@MainActor final class MenuBarPresentationTests: XCTestCase {
    func testMenuDistinguishesProfileNamesFromStatus() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(persistence: ProfilePersistence(directory: directory), persistPreferences: false, monitoringEnabled: false)
        let language = Localization.shared.language
        defer { Localization.shared.language = language }
        Localization.shared.language = .english
        var profile = store.profile
        profile.name = "Cooling"
        store.activeProfile = profile
        store.controlTitle = profile.name
        XCTAssertEqual(store.menuControlTitle, "Profile: Cooling")
        XCTAssertEqual(store.controlTitle, "Cooling")
        Localization.shared.language = .simplifiedChinese
        XCTAssertEqual(store.menuControlTitle, "配置：Cooling")
        store.activeProfile = nil
        store.controlTitle = "System Automatic"
        XCTAssertEqual(store.menuControlTitle, "系统自动控制")
    }

    func testMeasuredSpeedDoesNotUseRequestedTarget() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(persistence: ProfilePersistence(directory: directory), persistPreferences: false, monitoringEnabled: false)
        XCTAssertEqual(store.currentFanSpeed, "—")
        store.snapshot = HardwareSnapshot(fans: [
            FanReading(id: 0, name: "Fan 1", actualRPM: 0, minRPM: 1200, maxRPM: 6000, targetRPM: 5000)
        ])
        XCTAssertEqual(store.currentFanSpeed, "0 RPM")
        store.snapshot = HardwareSnapshot(fans: [
            FanReading(id: 0, name: "Fan 1", actualRPM: 1200, minRPM: 1200, maxRPM: 6000),
            FanReading(id: 1, name: "Fan 2", actualRPM: 2500, minRPM: 1200, maxRPM: 6000, targetRPM: 5000)
        ])
        XCTAssertEqual(store.currentFanSpeed, L10n.tr("%@ RPM", 2500.0.formatted(.number.precision(.fractionLength(0)))))
        store.preferences.menuBarDisplay = .speed
        XCTAssertEqual(store.menuBarText, store.currentFanSpeed)
        store.snapshot = HardwareSnapshot(fans: [
            FanReading(id: 0, name: "Fan 1", actualRPM: .nan, minRPM: 1200, maxRPM: 6000)
        ])
        XCTAssertEqual(store.currentFanSpeed, "—")
    }
}
