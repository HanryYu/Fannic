import SwiftUI

@main struct FanlineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store: AppStore

    init() {
        let model = AppStore()
        _store = State(initialValue: model)
        AppDelegate.store = model
    }

    var body: some Scene {
        WindowGroup("Fanline", id: "main") { ContentView(store: store) }
            .defaultSize(width: 1120, height: 740)
            .windowToolbarStyle(.unifiedCompact)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("New Profile") { store.createProfile() }.keyboardShortcut("n")
                    Button("Duplicate Profile") { store.createProfile(duplicating: true) }.keyboardShortcut("d", modifiers: [.command, .shift])
                    Divider()
                    Button("Import Profiles…") { store.importProfiles() }.keyboardShortcut("o")
                    Button("Export Profiles…") { store.exportProfiles() }.keyboardShortcut("e", modifiers: [.command, .shift])
                }
                CommandMenu("Control") {
                    Button("Apply Profile") { Task { await store.applyProfile() } }.keyboardShortcut(.return, modifiers: .command).disabled(!store.canApply)
                    Button("System Automatic") { Task { await store.restoreAutomatic() } }.keyboardShortcut("a", modifiers: [.command, .shift]).disabled(!store.helperConnected)
                }
            }
        Settings { SettingsView(store: store) }
        MenuBarExtra {
            MenuBarView(store: store)
        } label: {
            Image(systemName: "fan")
            if !store.menuBarText.isEmpty { Text(store.menuBarText) }
        }.menuBarExtraStyle(.menu)
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var store: AppStore?
    private var terminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Self.store?.startMonitoring()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating else { return .terminateNow }
        terminating = true
        Task {
            await Self.store?.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
