import Foundation

enum SettingsSection: Hashable { case general, control, about }

enum TemperatureUnit: String, Codable, CaseIterable {
    case celsius = "Celsius", fahrenheit = "Fahrenheit"
    var symbol: String { self == .celsius ? "°C" : "°F" }
    func display(_ celsius: Double) -> Double { self == .celsius ? celsius : celsius * 1.8 + 32 }
    func celsius(_ display: Double) -> Double { self == .celsius ? display : (display - 32) / 1.8 }
}

enum MenuBarDisplay: String, Codable, CaseIterable {
    case icon = "Icon only", temperature = "Temperature", speed = "Fan speed"
}

struct Preferences: Codable, Equatable {
    var temperatureUnit: TemperatureUnit = .celsius
    var menuBarDisplay: MenuBarDisplay = .icon
    var monitoringInterval: Double = 2
    var defaultDuration: Double = 900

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
