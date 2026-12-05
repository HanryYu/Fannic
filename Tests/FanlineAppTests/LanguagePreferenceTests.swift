import Foundation
import XCTest
@testable import Fanline
import FanlineCore

@MainActor final class LanguagePreferenceTests: XCTestCase {
    func testExistingPreferencesMigrateWithoutChangingOtherChoices() throws {
        let data = Data(#"{"temperatureUnit":"Fahrenheit","menuBarDisplay":"Fan speed","monitoringInterval":5,"defaultDuration":300,"appVisibility":"menuBarOnly"}"#.utf8)
        let preferences = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(preferences.language, .system)
        XCTAssertEqual(preferences.temperatureUnit, .fahrenheit)
        XCTAssertEqual(preferences.appVisibility, .menuBarOnly)
        XCTAssertEqual(preferences.monitoringInterval, 5)
    }

    func testLanguageRoundTripAndUnknownLanguageFallback() throws {
        var preferences = Preferences()
        preferences.language = .simplifiedChinese
        let data = try JSONEncoder().encode(preferences)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data).language, .simplifiedChinese)
        let future = Data(#"{"language":"unsupported-future-language"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: future).language, .system)
    }

    func testLanguageChangePreservesProfileDataAndSelection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let persistence = ProfilePersistence(directory: directory)
        let profile = FanProfile(name: "System Automatic", points: [.init(temperature: 30, rpm: 1000), .init(temperature: 90, rpm: 5000)])
        try persistence.save([profile])
        let previousLanguage = Localization.shared.language
        defer {
            Localization.shared.language = previousLanguage
            try? FileManager.default.removeItem(at: directory)
        }
        let store = AppStore(persistence: persistence, persistPreferences: false, monitoringEnabled: false)
        store.controlTitle = "System Automatic"
        store.preferences.language = .simplifiedChinese
        XCTAssertEqual(store.controlTitle, "系统自动控制")
        XCTAssertEqual(store.profile, profile)
        XCTAssertEqual(store.selectedProfileID, profile.id)
        XCTAssertEqual(try persistence.load(), [profile])
        store.activeProfile = profile
        XCTAssertEqual(store.controlTitle, "System Automatic", "A user name that matches a key must remain verbatim")
        store.preferences.language = .english
        XCTAssertEqual(Localization.shared.language, .english)
    }
}
