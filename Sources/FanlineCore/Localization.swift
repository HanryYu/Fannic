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
    private static let resourceBundleName = "Fanline_FanlineCore.bundle"

    /// Safely locates the SwiftPM resource bundle without calling SwiftPM's generated
    /// `Bundle.module`, which calls `fatalError` when a standalone helper process runs
    /// outside the main app's Resources directory.
    private static func locateResourceBundleURL() -> URL? {
        let fm = FileManager.default
        let mainURL = Bundle.main.bundleURL
        let classBundleURL = Bundle(for: Localization.self).bundleURL
        let executableDir = Bundle.main.executableURL?.deletingLastPathComponent()

        var candidates: [URL] = []
        if let mainRes = Bundle.main.resourceURL {
            candidates.append(mainRes.appendingPathComponent(resourceBundleName))
        }
        candidates.append(mainURL.appendingPathComponent(resourceBundleName))
        candidates.append(mainURL.appendingPathComponent("Contents/Resources/\(resourceBundleName)"))
        candidates.append(classBundleURL.appendingPathComponent(resourceBundleName))
        candidates.append(classBundleURL.deletingLastPathComponent().appendingPathComponent(resourceBundleName))
        if let executableDir {
            candidates.append(executableDir.appendingPathComponent(resourceBundleName))
            // Contents/Library/HelperTools/FanlineHelper -> Contents/Resources/
            candidates.append(
                executableDir
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("Resources/\(resourceBundleName)")
            )
            // Contents/MacOS/Fanline -> Contents/Resources/
            candidates.append(
                executableDir
                    .deletingLastPathComponent()
                    .appendingPathComponent("Resources/\(resourceBundleName)")
            )
        }

        for candidate in candidates {
            if let bundle = Bundle(url: candidate), let resURL = bundle.resourceURL,
               fm.fileExists(atPath: resURL.path) {
                return resURL
            }
        }
        return nil
    }

    /// Reads each Localizable.strings table directly, since SwiftPM versions differ
    /// in bundle layout and in the case of localization directory names.
    private static let tables: [String: [String: String]] = {
        guard let resources = locateResourceBundleURL(),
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
        let translation = tables[identifier]?[key] ?? key
        guard !arguments.isEmpty else { return translation }
        return String(format: translation, locale: Locale(identifier: identifier), arguments: arguments)
    }
}
