import SwiftUI
import Observation
import FanlineCore

@main struct FanlineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store: AppStore
    @Environment(\.openWindow) private var openWindow

    init() {
        Localization.shared.language = Preferences.load().language
        let model = AppStore()
        _store = State(initialValue: model)
        AppDelegate.store = model
    }

    var body: some Scene {
        // The menu bar panel is AppKit; it reaches the scenes through these actions.
        let _ = delegate.adopt(openMainWindow: { openWindow(id: "main") })
        WindowGroup("Fannic", id: "main") { MainWindowContent(store: store, delegate: delegate) }
            .defaultSize(width: MainWindowLayout.width, height: MainWindowLayout.height)
            .windowResizability(.contentSize)
            .windowStyle(.hiddenTitleBar)
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button(L10n.tr("Settings…")) { delegate.showSettings() }.keyboardShortcut(",")
                    Button(L10n.tr("Check for Updates…")) {
                        delegate.showSettings(section: .about)
                        store.checkForUpdatesNow()
                    }
                }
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
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var store: AppStore?
    static weak var shared: AppDelegate?
    var openMainWindow: (() -> Void)?
    weak var mainWindow: NSWindow?
    private var sceneOpenMainWindow: (() -> Void)?
    /// Settings is a plain titled window, so it always carries the standard window buttons.
    private var settingsWindow: NSWindow?
    private var statusItem: StatusItemController?
    private var terminating = false

    override init() {
        super.init()
        Self.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        observeVisibility()
        NSApp.activate(ignoringOtherApps: true)
        if let store = Self.store {
            statusItem = StatusItemController(store: store,
                                              showMainWindow: { [weak self] in self?.showMainWindow() },
                                              showSettings: { [weak self] in self?.showSettings() })
            store.applyInitialLoginDefaultIfNeeded()
            store.checkForUpdatesIfDue()
        }
        Self.store?.startMonitoring()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Self.store?.refreshServiceStatusNow()
    }

    func adopt(openMainWindow: @escaping () -> Void) {
        sceneOpenMainWindow = openMainWindow
    }

    /// Brings back the open main window when there is one, rather than stacking a duplicate.
    func showMainWindow() {
        if let mainWindow, mainWindow.isVisible || mainWindow.isMiniaturized {
            mainWindow.deminiaturize(nil)
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            (openMainWindow ?? sceneOpenMainWindow)?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func showSettings(section: SettingsSection? = nil) {
        if let section { Self.store?.settingsSection = section }
        Self.store?.refreshServiceStatusNow()
        guard let window = settingsWindow ?? makeSettingsWindow() else { return }
        if !window.isVisible { window.center() }
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeSettingsWindow() -> NSWindow? {
        guard let store = Self.store else { return nil }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: SettingsWindowLayout.width, height: SettingsWindowLayout.height),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
        window.title = L10n.tr("Settings")
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsWindowContent(store: store))
        settingsWindow = window
        return window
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
            if NSApp.activationPolicy() != policy {
                NSApp.setActivationPolicy(policy)
                DispatchQueue.main.async { [weak self] in
                    self?.statusItem?.ensureVisible()
                }
            }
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
            .onAppear {
                delegate.openMainWindow = { openWindow(id: "main") }
            }
    }
}

private struct SettingsWindowContent: View {
    @Bindable var store: AppStore

    var body: some View {
        SettingsView(store: store).environment(\.locale, store.preferences.language.locale)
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
