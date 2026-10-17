import Foundation
import Observation

public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case system, english = "en", simplifiedChinese = "zh-Hans"

    public var title: String {
        switch self {
        case .system: L10n.tr("Follow System")
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }

    public func resolvedIdentifier(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        guard self == .system else { return rawValue }
        return Bundle.preferredLocalizations(from: ["en", "zh-Hans"], forPreferences: preferredLanguages).first ?? "en"
    }

    public var locale: Locale { Locale(identifier: resolvedIdentifier()) }
}

/// Shared by UI and background error formatting. Observation refreshes visible
/// text when the setting changes; the lock protects background readers.
@Observable public final class Localization: @unchecked Sendable {
    public static let shared = Localization()
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var storedLanguage: AppLanguage = .english

    public var language: AppLanguage {
        get {
            access(keyPath: \.language)
            return lock.withLock { storedLanguage }
        }
        set {
            withMutation(keyPath: \.language) {
                lock.withLock { storedLanguage = newValue }
            }
        }
    }
}

public enum L10n {
    /// Reads each Localizable.strings table directly, since SwiftPM versions differ
    /// in bundle layout and in the case of localization directory names.
    private static let tables: [String: [String: String]] = {
        guard let resources = Bundle.module.resourceURL,
              let entries = try? FileManager.default.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil)
        else { return [:] }
        var result: [String: [String: String]] = [:]
        for language in ["en", "zh-Hans"] {
            guard let directory = entries.first(where: {
                      $0.pathExtension == "lproj" && $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(language) == .orderedSame
                  }),
                  let table = NSDictionary(contentsOf: directory.appendingPathComponent("Localizable.strings")) as? [String: String]
            else { continue }
            result[language] = table
        }
        return result
    }()

    public static func tr(_ key: String, _ arguments: CVarArg...) -> String {
        format(key, arguments: arguments, language: Localization.shared.language)
    }

    /// Explicit language keeps tests and non-UI clients independent of app state.
    public static func format(_ key: String, arguments: [CVarArg] = [], language: AppLanguage) -> String {
        let identifier = language.resolvedIdentifier()
        // The privileged helper emits stable English diagnostics and runs outside
        // the app resource bundle. English also remains a resource-free fallback.
        let translation = identifier == "en" ? key : (tables[identifier]?[key] ?? key)
        guard !arguments.isEmpty else { return translation }
        return String(format: translation, locale: Locale(identifier: identifier), arguments: arguments)
    }
}
