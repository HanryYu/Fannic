import SwiftUI

struct MenuBarView: View {
    @Bindable var store: AppStore
    @Environment(\.openWindow) private var openWindow
    var speeds: [Int] {
        let maximum = Int(store.snapshot?.fans.map(\.maxRPM).min() ?? 6000)
        let minimum = Int(store.snapshot?.fans.map(\.minRPM).max() ?? 1200)
        return Array(Set(([minimum, 2000, 3000, 4000, 5000, maximum]).filter { $0 >= minimum && $0 <= maximum })).sorted()
    }
    var body: some View {
        Text(store.controlTitle)
        if let until = store.overrideUntil {
            Text("Automatic at \(until.formatted(date: .omitted, time: .shortened))")
        }
        Text("Temperature: \(store.currentTemperature)")
        Divider()
        Button("System Automatic") { Task { await store.restoreAutomatic() } }
            .disabled(!store.helperConnected || store.isBusy)
        Menu("Curve profiles") {
            ForEach(store.profiles) { profile in
                Button(String(profile.name.prefix(28))) {
                    store.select(profile.id)
                    Task { await store.applyProfile() }
                }
            }
        }.disabled(!store.canApply)
        Section("Temporary speed") {
            ForEach(speeds, id: \.self) { speed in
                Menu("\(speed.formatted()) RPM") {
                    ForEach([300.0, 900, 1800, 3600], id: \.self) { duration in
                        Button {
                            Task { await store.setOverride(rpm: Double(speed), duration: duration) }
                        } label: {
                            if duration == store.preferences.defaultDuration {
                                Label(duration == 3600 ? "1 hour" : "\(Int(duration / 60)) minutes", systemImage: "star")
                            } else { Text(duration == 3600 ? "1 hour" : "\(Int(duration / 60)) minutes") }
                        }
                    }
                    Divider()
                    Button("Until stopped") { Task { await store.setOverride(rpm: Double(speed), duration: nil) } }
                }
            }
        }.disabled(!store.canApply)
        Divider()
        Button("Open Fanline") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit Fanline") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
