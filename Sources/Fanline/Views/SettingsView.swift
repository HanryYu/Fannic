import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @Bindable var store: AppStore
    var body: some View {
        TabView(selection: $store.settingsSection) {
            GeneralSettings(store: store).tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsSection.general)
            ControlSettings(store: store).tabItem { Label("Control", systemImage: "fan") }.tag(SettingsSection.control)
            AboutSettings(store: store).tabItem { Label("About", systemImage: "info.circle") }.tag(SettingsSection.about)
        }
        .frame(width: 570, height: 540)
        .onAppear { store.serviceManager.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.serviceManager.refresh() }
    }
}

private struct GeneralSettings: View {
    @Bindable var store: AppStore
    var body: some View {
        Form {
            Section {
                Toggle("Launch Fanline at login", isOn: Binding(
                    get: { store.serviceManager.loginEnabled },
                    set: { value in Task { await store.serviceManager.setLoginEnabled(value) } }))
                    .disabled(store.serviceManager.isUpdating)
                Text("Fanline starts without applying a custom profile. Custom control is never resumed silently after launch.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Appearance") {
                Picker("Menu bar", selection: $store.preferences.menuBarDisplay) {
                    ForEach(MenuBarDisplay.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Temperature", selection: $store.preferences.temperatureUnit) {
                    ForEach(TemperatureUnit.allCases, id: \.self) { Text("\($0.rawValue) (\($0.symbol))").tag($0) }
                }
            }
            Section("Monitoring") {
                Picker("Refresh readings", selection: $store.preferences.monitoringInterval) {
                    Text("Every 2 seconds").tag(2.0)
                    Text("Every 5 seconds").tag(5.0)
                    Text("Every 10 seconds").tag(10.0)
                }
                Text("Only display refresh changes. The control service keeps its own safety checks running.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = store.serviceManager.error { Text(error).font(.caption).foregroundStyle(.red) }
        }.formStyle(.grouped)
    }
}

private struct ControlSettings: View {
    @Bindable var store: AppStore
    @State private var removing = false
    var body: some View {
        Form {
            Section("Fan control service") {
                LabeledContent("Authorization", value: store.serviceManager.statusTitle)
                LabeledContent("Connection", value: store.helperConnected ? "Connected" : "Not connected")
                Text("A small, signed service handles fan writes and restores automatic control when the app disconnects. macOS asks you to authorize it once.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Hardware control is experimental in 0.1. Compatibility depends on your Mac and macOS version.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    if store.serviceManager.status == .enabled {
                        Button("Remove service…", role: .destructive) { removing = true }.disabled(store.isBusy || !store.helperConnected)
                    } else if store.serviceManager.status == .requiresApproval {
                        Button("Open System Settings…") { store.serviceManager.openApprovalSettings() }
                    } else {
                        Button("Authorize fan control…") { store.serviceManager.authorize() }
                    }
                    Button("Refresh status") { store.serviceManager.refresh(); Task { await store.refreshTelemetry() } }
                }
                if let error = store.serviceManager.error { Text(error).font(.caption).foregroundStyle(.red) }
            }
            Section("Temporary control") {
                Picker("Preferred duration", selection: $store.preferences.defaultDuration) {
                    Text("5 minutes").tag(300.0)
                    Text("15 minutes").tag(900.0)
                    Text("30 minutes").tag(1800.0)
                    Text("1 hour").tag(3600.0)
                }
                Text("Your preferred duration is marked in the menu. You still choose a duration each time. Expiration always restores System Automatic.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Always protected") {
                Label("Automatic recovery on disconnect, stale readings, and sleep", systemImage: "checkmark.shield")
                Text("Persistent profiles are temperature curves. Until stopped overrides also require a healthy connection to Fanline.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
        .confirmationDialog("Remove the fan control service?", isPresented: $removing) {
            Button("Restore automatic and remove", role: .destructive) {
                Task {
                    let restored = await store.restoreAutomatic()
                    if restored { await store.serviceManager.unregister() }
                }
            }
        } message: { Text("Curve editing and read-only monitoring remain available.") }
    }
}

private struct AboutSettings: View {
    @Bindable var store: AppStore
    var body: some View {
        VStack(spacing: 15) {
            Image(systemName: "fan").font(.system(size: 48, weight: .light)).foregroundStyle(Color.accentColor).padding(.top, 23)
            VStack(spacing: 5) {
                Text("Fanline").font(.title2.bold())
                Text("Version 0.1.0 · Native by design").font(.caption).foregroundStyle(.secondary)
            }
            Text("A thoughtful curve for every workload.").foregroundStyle(.secondary)
            Form {
                LabeledContent("Privacy", value: "Local only · No analytics · No network")
                LabeledContent("License", value: "MIT · Open source")
                LabeledContent("System", value: ProcessInfo.processInfo.operatingSystemVersionString)
                LabeledContent("Temperature source", value: store.snapshot?.temperatureSource ?? "Unavailable")
                Text("Apple does not publish the exact inputs of its factory fan policy. Fanline labels observed built-in thermal readings honestly. System Automatic delegates the full policy to Apple.")
                    .font(.caption).foregroundStyle(.secondary)
            }.formStyle(.grouped)
            Button("Export profile library…") { store.exportProfiles() }.padding(.bottom, 20)
        }
    }
}
