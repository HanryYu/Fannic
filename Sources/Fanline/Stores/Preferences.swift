import Foundation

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
        case .menuBarAndDock: "Menu bar and Dock"
        case .menuBarOnly: "Menu bar only"
        case .hidden: "Hide both"
        }
    }
    var showsMenuBar: Bool { self != .hidden }
    var showsDock: Bool { self == .menuBarAndDock }
}

struct Preferences: Codable, Equatable {
    var temperatureUnit: TemperatureUnit = .celsius
    var menuBarDisplay: MenuBarDisplay = .icon
    var monitoringInterval: Double = 2
    var defaultDuration: Double = 900
    var appVisibility: AppVisibility = .menuBarAndDock

    init() {}

    private enum CodingKeys: String, CodingKey {
        case temperatureUnit, menuBarDisplay, monitoringInterval, defaultDuration, appVisibility
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        temperatureUnit = try values.decodeIfPresent(TemperatureUnit.self, forKey: .temperatureUnit) ?? .celsius
        menuBarDisplay = try values.decodeIfPresent(MenuBarDisplay.self, forKey: .menuBarDisplay) ?? .icon
        monitoringInterval = try values.decodeIfPresent(Double.self, forKey: .monitoringInterval) ?? 2
        defaultDuration = try values.decodeIfPresent(Double.self, forKey: .defaultDuration) ?? 900
        appVisibility = (try? values.decode(AppVisibility.self, forKey: .appVisibility)) ?? .menuBarAndDock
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
