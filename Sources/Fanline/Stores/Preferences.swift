import Foundation
import FanlineCore

enum SettingsSection: Hashable { case general, display, control, about }

enum TemperatureUnit: String, Codable, CaseIterable {
    case celsius = "Celsius", fahrenheit = "Fahrenheit"
    var symbol: String { self == .celsius ? "°C" : "°F" }
    func display(_ celsius: Double) -> Double { self == .celsius ? celsius : celsius * 1.8 + 32 }
    func celsius(_ display: Double) -> Double { self == .celsius ? display : (display - 32) / 1.8 }
}

enum MenuBarDisplay: String, Codable, CaseIterable {
    case icon = "Icon only", temperature = "Temperature", speed = "Fan speed"
}

enum AppVisibility: String, Codable, CaseIterable {
    case menuBarAndDock, menuBarOnly, hidden

    var title: String {
        switch self {
        case .menuBarAndDock: L10n.tr("Menu bar and Dock")
        case .menuBarOnly: L10n.tr("Menu bar only")
        case .hidden: L10n.tr("Hide both")
        }
    }
    var showsMenuBar: Bool { self != .hidden }
    var showsDock: Bool { self == .menuBarAndDock }
}

struct Preferences: Codable, Equatable {
    var language: AppLanguage = .system
    var temperatureUnit: TemperatureUnit = .celsius
    var menuBarDisplay: MenuBarDisplay = .icon
    var monitoringInterval: Double = 2
    var defaultDuration: Double = 900
    /// `nil` preserves the built-in temporary-speed menu presets for existing installs.
    var temporarySpeedPresets: [Int]? = nil
    var appVisibility: AppVisibility = .menuBarAndDock
    var animatesMenuBarIcon = true
    /// Bring the chosen curve back after sleep, a relaunch, or a dropped control connection.
    var resumesControl = true
    /// The curve the user last asked for; cleared when they hand the fans back to macOS.
    var resumeProfileID: UUID?
    /// Tracks whether launch-at-login was automatically enabled on first launch from Applications.
    var didApplyInitialLoginDefault = false
    /// Periodically check GitHub Releases for newer signed versions.
    var automaticallyChecksForUpdates = true
    var lastUpdateCheckAt: Date?
    var skippedUpdateVersion: String?

    init() {}

    private enum CodingKeys: String, CodingKey {
        case language, temperatureUnit, menuBarDisplay, monitoringInterval, defaultDuration, temporarySpeedPresets, appVisibility
        case animatesMenuBarIcon, resumesControl, resumeProfileID
        case didApplyInitialLoginDefault, automaticallyChecksForUpdates, lastUpdateCheckAt, skippedUpdateVersion
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        language = (try? values.decode(AppLanguage.self, forKey: .language)) ?? .system
        temperatureUnit = try values.decodeIfPresent(TemperatureUnit.self, forKey: .temperatureUnit) ?? .celsius
        menuBarDisplay = try values.decodeIfPresent(MenuBarDisplay.self, forKey: .menuBarDisplay) ?? .icon
        monitoringInterval = try values.decodeIfPresent(Double.self, forKey: .monitoringInterval) ?? 2
        defaultDuration = try values.decodeIfPresent(Double.self, forKey: .defaultDuration) ?? 900
        temporarySpeedPresets = (try? values.decode([Int].self, forKey: .temporarySpeedPresets))
            .map(TemporarySpeedPresetModel.normalizedValues)
        appVisibility = (try? values.decode(AppVisibility.self, forKey: .appVisibility)) ?? .menuBarAndDock
        animatesMenuBarIcon = (try? values.decode(Bool.self, forKey: .animatesMenuBarIcon)) ?? true
        resumesControl = (try? values.decode(Bool.self, forKey: .resumesControl)) ?? true
        resumeProfileID = try? values.decode(UUID.self, forKey: .resumeProfileID)
        didApplyInitialLoginDefault = (try? values.decode(Bool.self, forKey: .didApplyInitialLoginDefault)) ?? false
        automaticallyChecksForUpdates = (try? values.decode(Bool.self, forKey: .automaticallyChecksForUpdates)) ?? true
        lastUpdateCheckAt = try? values.decode(Date.self, forKey: .lastUpdateCheckAt)
        skippedUpdateVersion = try? values.decode(String.self, forKey: .skippedUpdateVersion)
    }

    static func load(from defaults: UserDefaults = .standard) -> Preferences {
        guard let data = defaults.data(forKey: "preferences.v1"),
              var value = try? JSONDecoder().decode(Preferences.self, from: data) else { return Preferences() }
        if ![2.0, 5, 10].contains(value.monitoringInterval) { value.monitoringInterval = 2 }
        if ![300.0, 900, 1800, 3600].contains(value.defaultDuration) { value.defaultDuration = 900 }
        return value
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: "preferences.v1") }
    }
}
