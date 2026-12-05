import Foundation
import XCTest
@testable import FanlineCore

final class LocalizationTests: XCTestCase {
    func testExplicitLanguagesAndUnknownKeyFallback() {
        XCTAssertEqual(L10n.format("System Automatic", language: .english), "System Automatic")
        XCTAssertEqual(L10n.format("Open Fanline", language: .english), "Open Fannic")
        XCTAssertEqual(L10n.format("System Automatic", language: .simplifiedChinese), "系统自动控制")
        XCTAssertEqual(L10n.format("Custom profile name", language: .simplifiedChinese), "Custom profile name")
    }

    func testSystemLanguageResolutionAndUnsupportedLanguageFallback() {
        XCTAssertEqual(AppLanguage.system.resolvedIdentifier(preferredLanguages: ["zh-Hans-CN", "en"]), "zh-Hans")
        XCTAssertEqual(AppLanguage.system.resolvedIdentifier(preferredLanguages: ["en-GB"]), "en")
        XCTAssertEqual(AppLanguage.system.resolvedIdentifier(preferredLanguages: ["fr-FR"]), "en")
        XCTAssertEqual(AppLanguage.english.resolvedIdentifier(preferredLanguages: ["zh-Hans"]), "en")
    }

    func testPlaceholdersPreserveUserNamesAndCounts() {
        XCTAssertEqual(L10n.format("Switching to %@…", arguments: ["Office 100%"], language: .simplifiedChinese), "正在切换到 Office 100%…")
        XCTAssertEqual(L10n.format("Imported %d profiles.", arguments: [3], language: .simplifiedChinese), "已导入 3 个配置。")
        XCTAssertEqual(L10n.format("%@ copy", arguments: ["自定义"], language: .english), "自定义 copy")
    }
}
