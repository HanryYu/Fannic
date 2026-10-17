import AppKit
import SwiftUI
import Observation

/// Owns the status item and its panel, so one click opens the panel and the next click closes it.
@MainActor final class MenuBarController: NSObject, NSWindowDelegate {
    private static let gap: CGFloat = 4
    private static let screenInset: CGFloat = 8

    private let store: AppStore
    private let makeContent: () -> AnyView
    private var statusItem: NSStatusItem?
    private var visibilityObservation: NSKeyValueObservation?
    private var panel: MenuBarPanel?
    private var eventMonitors: [Any] = []
    private var keyWindowObserver: NSObjectProtocol?

    init<Content: View>(store: AppStore, @ViewBuilder content: @escaping () -> Content) {
        self.store = store
        self.makeContent = { AnyView(content()) }
        super.init()
    }

    func start() {
        observeStore()
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let window, !self.belongsToPanel(window) else { return }
                self.closePanel()
            }
        }
    }

    // MARK: Status item

    private func observeStore() {
        withObservationTracking {
            updateStatusItem(visible: store.preferences.appVisibility.showsMenuBar, text: store.menuBarText)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStore() }
        }
    }

    private func updateStatusItem(visible: Bool, text: String) {
        guard visible else { removeStatusItem(); return }
        let item = statusItem ?? makeStatusItem()
        guard let button = item.button else { return }
        if button.title != text { button.title = text }
        button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
    }

    private func makeStatusItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.behavior = .removalAllowed
        if let button = item.button {
            button.image = MenuBarFanIcon.image
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.setAccessibilityLabel("Fannic")
            button.target = self
            button.action = #selector(togglePanel)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        // Command-dragging the item out of the menu bar hides it, matching the Settings choice.
        visibilityObservation = item.observe(\.isVisible, options: [.new]) { [weak self] item, _ in
            let removed = !item.isVisible
            MainActor.assumeIsolated {
                guard removed, let self, self.store.preferences.appVisibility.showsMenuBar else { return }
                self.store.preferences.appVisibility = .hidden
            }
        }
        statusItem = item
        return item
    }

    private func removeStatusItem() {
        guard let item = statusItem else { return }
        closePanel()
        visibilityObservation = nil
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
    }

    // MARK: Panel

    @objc private func togglePanel() {
        if panel?.isVisible == true { closePanel() } else { showPanel() }
    }

    private func showPanel() {
        guard statusItem?.button?.window != nil else { return }
        let panel = self.panel ?? makePanel()
        // A fresh hosting view gives each opening the same state as the first one.
        let hostingView = NSHostingView(rootView: makeContent())
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        let container = panel.contentView!
        container.subviews.forEach { $0.removeFromSuperview() }
        container.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: container.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        panel.setContentSize(hostingView.fittingSize)
        place(panel)
        panel.makeKeyAndOrderFront(nil)
        statusItem?.button?.highlight(true)
        installEventMonitors()
    }

    private func closePanel() {
        removeEventMonitors()
        statusItem?.button?.highlight(false)
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        panel.contentView?.subviews.forEach { $0.removeFromSuperview() }
    }

    private func makePanel() -> MenuBarPanel {
        let panel = MenuBarPanel()
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.closePanel() }
        self.panel = panel
        return panel
    }

    /// Hangs the panel below the status item and keeps it on the item's screen.
    private func place(_ panel: NSPanel) {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? anchor
        let width = panel.frame.width
        let x = min(max(anchor.minX, visible.minX + Self.screenInset), visible.maxX - width - Self.screenInset)
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: anchor.minY - Self.gap))
    }

    func windowDidResize(_ notification: Notification) {
        guard let panel, panel.isVisible else { return }
        place(panel)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        statusItem?.button?.highlight(true)
    }

    // MARK: Dismissal

    private func installEventMonitors() {
        guard eventMonitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.closePanel() }
        }) {
            eventMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let window = event.window
            MainActor.assumeIsolated {
                guard let self else { return }
                // The status item's own click is handled by togglePanel.
                if let window, window === self.statusItem?.button?.window || self.belongsToPanel(window) { return }
                self.closePanel()
            }
            return event
        }) {
            eventMonitors.append(local)
        }
    }

    private func removeEventMonitors() {
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors.removeAll()
    }

    private func belongsToPanel(_ window: NSWindow) -> Bool {
        guard let panel else { return false }
        return sequence(first: window, next: \.parent).contains { $0 === panel }
    }
}

final class MenuBarPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: MenuBarPanelLayout.width, height: 100),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { standardWindowButton($0)?.isHidden = true }
        isMovable = false
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]

        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        contentView = background
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onCancel?() }
}
