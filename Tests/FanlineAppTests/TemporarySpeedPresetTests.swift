import Foundation
import XCTest
@testable import Fanline

final class TemporarySpeedPresetTests: XCTestCase {
    func testLegacyPreferencesKeepAutomaticEndpointsAndDefaultChoices() throws {
        let data = Data(#"{"temperatureUnit":"Fahrenheit","menuBarDisplay":"Fan speed","defaultDuration":300}"#.utf8)
        let preferences = try JSONDecoder().decode(Preferences.self, from: data)

        XCTAssertNil(preferences.temporarySpeedPresets)
        XCTAssertEqual(
            TemporarySpeedPresetModel.resolvedValues(configured: nil, hardwareRange: 1_800...6_000),
            [1_800, 2_000, 3_000, 4_000, 5_000, 6_000]
        )
        XCTAssertEqual(
            TemporarySpeedPresetModel.resolvedValues(configured: nil, hardwareRange: nil),
            [1_200, 2_000, 3_000, 4_000, 5_000, 6_000]
        )
        XCTAssertEqual(preferences.defaultDuration, 300)
    }

    func testDefaultMenuUsesIntegerEndpointsAndFiltersEveryChoiceToSharedRange() {
        XCTAssertEqual(
            TemporarySpeedPresetModel.resolvedValues(configured: nil, hardwareRange: 2_300.5...4_900.7),
            [2_301, 3_000, 4_000, 4_900]
        )
    }

    func testExplicitListIsCompleteAndFilteredWhenHardwareRangeExists() {
        XCTAssertEqual(
            TemporarySpeedPresetModel.resolvedValues(
                configured: [6_000, 2_300, 5_900, 2_000, 2_300],
                hardwareRange: 2_300...5_900
            ),
            [2_300, 5_900]
        )
        XCTAssertEqual(
            TemporarySpeedPresetModel.resolvedValues(configured: [], hardwareRange: 2_300...5_900),
            []
        )
        XCTAssertEqual(
            TemporarySpeedPresetModel.editorValues(configured: [2_000, 6_000], hardwareRange: 2_300...5_900),
            [2_000, 6_000],
            "Out-of-range entries stay visible in Settings so they can be edited or removed."
        )
    }

    func testCustomPresetPreferencesPersistAndEmptyListRemainsCustom() throws {
        let suiteName = "FanlineTemporarySpeedPresetTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var preferences = Preferences()
        preferences.temporarySpeedPresets = [5_000, 2_000, 3_000, 3_000, -10, 99_999]
        preferences.save(to: defaults)
        XCTAssertEqual(Preferences.load(from: defaults).temporarySpeedPresets, [2_000, 3_000, 5_000, 99_999])

        preferences.temporarySpeedPresets = []
        preferences.save(to: defaults)
        XCTAssertEqual(Preferences.load(from: defaults).temporarySpeedPresets, [])
    }

    func testInvalidStoredFieldFallsBackToLegacyDefaults() throws {
        let data = Data(#"{"temporarySpeedPresets":"not-an-array"}"#.utf8)
        let preferences = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertNil(preferences.temporarySpeedPresets)
    }

    func testRPMValidationCoversIntegerDuplicatesAndHardwareBounds() throws {
        XCTAssertEqual(
            try TemporarySpeedPresetModel.validatedValue(" 0 ", existingValues: [], hardwareRange: nil),
            0
        )
        XCTAssertEqual(
            try TemporarySpeedPresetModel.validatedValue("999999", existingValues: [], hardwareRange: nil),
            999_999,
            "Without hardware data, configuration does not guess an upper RPM limit."
        )
        XCTAssertEqual(
            try TemporarySpeedPresetModel.validatedValue("3000", existingValues: [2_000, 3_000], excluding: 3_000),
            3_000
        )

        for text in ["", "-1", "2.5", "NaN", "3000 RPM", "abc"] {
            XCTAssertThrowsError(try TemporarySpeedPresetModel.validatedValue(text, existingValues: []), text) { error in
                XCTAssertEqual(error as? TemporarySpeedPresetModel.ValidationError, .invalidInteger)
            }
        }
        XCTAssertThrowsError(
            try TemporarySpeedPresetModel.validatedValue("3000", existingValues: [2_000, 3_000]),
            "duplicate"
        ) { error in
            XCTAssertEqual(error as? TemporarySpeedPresetModel.ValidationError, .duplicate)
        }
        for value in ["2300", "5901"] {
            XCTAssertThrowsError(
                try TemporarySpeedPresetModel.validatedValue(value, existingValues: [], hardwareRange: 2_300.5...5_900),
                value
            ) { error in
                XCTAssertEqual(error as? TemporarySpeedPresetModel.ValidationError, .outsideHardwareRange)
            }
        }
        XCTAssertEqual(
            try TemporarySpeedPresetModel.validatedValue("2301", existingValues: [], hardwareRange: 2_300.5...5_900),
            2_301
        )
    }
}
