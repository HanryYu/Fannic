import SwiftUI
import Observation
import FanlineCore

@main struct FanlineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store: AppStore

    init() {
        Localization.shared.language = Preferences.load().language
        let model = AppStore()
        _store = State(initialValue: model)
        AppDelegate.store = model
    }

    var body: some Scene {
        WindowGroup("Fannic", id: "main") { MainWindowContent(store: store, delegate: delegate) }
            .defaultSize(width: MainWindowLayout.width, height: MainWindowLayout.height)
            .windowResizability(.contentSize)
            .windowToolbarStyle(.unifiedCompact)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button(L10n.tr("New Profile")) { guard ProfileEditCommit.send(for: store) else { return }; store.createProfile() }.keyboardShortcut("n")
                    Button(L10n.tr("Duplicate Profile")) { guard ProfileEditCommit.send(for: store) else { return }; store.createProfile(duplicating: true) }.keyboardShortcut("d", modifiers: [.command, .shift])
                    Divider()
                    Button(L10n.tr("Import Profiles…")) { guard ProfileEditCommit.send(for: store) else { return }; store.importProfiles() }.keyboardShortcut("o")
                    Button(L10n.tr("Export Profiles…")) { guard ProfileEditCommit.send(for: store) else { return }; store.exportProfiles() }.keyboardShortcut("e", modifiers: [.command, .shift])
                }
                CommandMenu(L10n.tr("Control")) {
                    Button(L10n.tr("Activate Profile")) { guard ProfileEditCommit.send(for: store) else { return }; store.requestProfileActivation(store.selectedProfileID) }.keyboardShortcut(.return, modifiers: .command)
                    Button(L10n.tr("System Automatic")) { Task { await store.restoreAutomatic() } }.keyboardShortcut("a", modifiers: [.command, .shift]).disabled(!store.helperConnected)
                }
            }
        Settings { SettingsView(store: store).environment(\.locale, store.preferences.language.locale) }
        MenuBarExtra(isInserted: Binding(
            get: { store.preferences.appVisibility.showsMenuBar },
            set: { inserted in
                if !inserted { store.preferences.appVisibility = .hidden }
                else if !store.preferences.appVisibility.showsMenuBar { store.preferences.appVisibility = .menuBarOnly }
            }
        )) {
            MenuBarView(store: store, mainWindow: { [delegate] in delegate.mainWindow })
                .environment(\.locale, store.preferences.language.locale)
        } label: {
            Image(nsImage: MenuBarFanIcon.image)
                .renderingMode(.template)
                .frame(width: 18, height: 18)
                .accessibilityLabel("Fannic")
            if !store.menuBarText.isEmpty { Text(store.menuBarText) }
        }.menuBarExtraStyle(.window)
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var store: AppStore?
    var openMainWindow: (() -> Void)?
    weak var mainWindow: NSWindow?
    private var terminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        observeVisibility()
        NSApp.activate(ignoringOtherApps: true)
        Self.store?.startMonitoring()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let mainWindow {
            mainWindow.deminiaturize(nil)
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
        }
        sender.activate(ignoringOtherApps: true)
        return false
    }

    private func observeVisibility() {
        guard let store = Self.store else { return }
        withObservationTracking {
            let policy: NSApplication.ActivationPolicy = store.preferences.appVisibility.showsDock ? .regular : .accessory
            if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeVisibility() }
        }
    }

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

private struct MainWindowContent: View {
    @Bindable var store: AppStore
    let delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ContentView(store: store)
            .environment(\.locale, store.preferences.language.locale)
            .background(MainWindowReference(delegate: delegate))
            .onAppear { delegate.openMainWindow = { openWindow(id: "main") } }
    }
}

// Keep only a weak window reference; SwiftUI continues to own the window scene.
private struct MainWindowReference: NSViewRepresentable {
    let delegate: AppDelegate

    func makeNSView(context: Context) -> WindowReferenceView {
        let view = WindowReferenceView()
        view.appDelegate = delegate
        return view
    }
    func updateNSView(_ nsView: WindowReferenceView, context: Context) {}

    final class WindowReferenceView: NSView {
        weak var appDelegate: AppDelegate?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { appDelegate?.mainWindow = window }
        }
    }
}
