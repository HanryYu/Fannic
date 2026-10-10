import SwiftUI
import FanlineCore

struct MenuBarView: View {
    @Bindable var store: AppStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    var speeds: [Int] {
        TemporarySpeedPresetModel.resolvedValues(
            configured: store.preferences.temporarySpeedPresets,
            hardwareRange: TemporarySpeedInput.limits(for: store.snapshot?.fans ?? [])
        )
    }
    var body: some View {
        Text(store.menuControlTitle)
        if let until = store.overrideUntil {
            Text(L10n.tr("Automatic at %@", until.formatted(date: .omitted, time: .shortened) as NSString))
        }
        Text(L10n.tr("Temperature: %@", store.currentTemperature as NSString))
        Text(L10n.tr("Fan speed: %@", store.currentFanSpeed as NSString))
        Divider()
        Button(L10n.tr("System Automatic")) { Task { await store.restoreAutomatic() } }
            .disabled(!store.helperConnected || store.isBusy)
        Menu(L10n.tr("Curve profiles")) {
            ForEach(store.profiles) { profile in
                Button(String(profile.name.prefix(28))) {
                    guard ProfileEditCommit.send(for: store) else { return }
                    store.requestProfileActivation(profile.id)
                }
            }
        }
        Section(L10n.tr("Temporary speed")) {
            ForEach(speeds, id: \.self) { speed in
                Menu(L10n.tr("%@ RPM", speed.formatted() as NSString)) {
                    ForEach([300.0, 900, 1800, 3600], id: \.self) { duration in
                        Button { Task { await store.setOverride(rpm: Double(speed), duration: duration) } } label: {
                            Text(duration == 3600
                                 ? L10n.tr("1 hour")
                                 : L10n.tr("%d minutes", Int(duration / 60)))
                        }
                    }
                    Divider()
                    Button(L10n.tr("Until stopped")) { Task { await store.setOverride(rpm: Double(speed), duration: nil) } }
                }
            }
        }.disabled(!store.canApply)
        Divider()
        Button(L10n.tr("Open Fanline")) { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
        Button(L10n.tr("Settings…")) {
            // Let the status menu dismiss before presenting and activating the window.
            DispatchQueue.main.async {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        Divider()
        Button(L10n.tr("Quit Fanline")) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
