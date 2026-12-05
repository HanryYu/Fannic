import AppKit
import SwiftUI
import Observation
import FanlineCore

/// The menu bar item and the panel that hangs from it.
///
/// The panel is positioned and shaped here rather than by `MenuBarExtra`, so it can
/// sit flush under the menu bar, round its corners, and point at its icon.
@MainActor final class StatusItemController: NSObject, NSWindowDelegate {
    private static let statusAutosaveName = "io.fanline.status"
    private static let legacyVisibilityKey = "NSStatusItem Visible io.fanline.status"

    private let store: AppStore
    private let animator = MenuBarIconAnimator()
    private let showMainWindow: () -> Void
    private let showSettings: () -> Void
    private var item: NSStatusItem?
    private var panel: MenuPanel?
    private var outsideClicks: Any?
    private var keyWindowObserver: NSObjectProtocol?
    private var anchorTop: CGFloat = 0
    /// When the panel last closed. A press on the item dismisses the panel through focus loss or
    /// the outside-click monitor before the item's action runs, so that press must not reopen it.
    private var closedAt: TimeInterval = 0

    init(store: AppStore, showMainWindow: @escaping () -> Void, showSettings: @escaping () -> Void) {
        self.store = store
        self.showMainWindow = showMainWindow
        self.showSettings = showSettings
        super.init()
        animator.attach(to: store)
        observe()
        // Another of the app's windows taking focus ends the panel, as a menu would.
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let window, window !== self.panel,
                      window !== self.item?.button?.window else { return }
                self.close()
            }
        }
    }

    /// Re-assert status item visibility after macOS activation policy transitions.
    func ensureVisible() {
        render()
    }

    private func observe() {
        withObservationTracking { render() } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func render() {
        guard store.preferences.appVisibility.showsMenuBar else {
            close()
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        let item = item ?? install()
        if !item.isVisible {
            UserDefaults.standard.removeObject(forKey: Self.legacyVisibilityKey)
            item.isVisible = true
        }
        guard let button = item.button else { return }
        let image = MenuBarFanIcon.image(step: animator.step, badge: store.menuBarBadge)
        if button.image !== image { button.image = image }
        let text = store.menuBarText
        let desiredPosition: NSControl.ImagePosition = text.isEmpty ? .imageOnly : .imageLeading
        if button.title != text || button.imagePosition != desiredPosition {
            button.attributedTitle = NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            ])
            button.imagePosition = desiredPosition
        }
    }

    private func install() -> NSStatusItem {
        // Clear any stale hidden flag that AppKit previously persisted for this autosave name.
        UserDefaults.standard.removeObject(forKey: Self.legacyVisibilityKey)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.statusAutosaveName
        item.isVisible = true
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: .leftMouseDown)
        item.button?.imagePosition = .imageOnly
        item.button?.setAccessibilityLabel("Fannic")
        self.item = item
        return item
    }

    @objc private func toggle() {
        if panel != nil { close(); return }
        guard ProcessInfo.processInfo.systemUptime - closedAt > 0.35 else { return }
        open()
    }

    private func open() {
        guard let button = item?.button, let anchor = button.window else { return }
        let target = anchor.convertToScreen(button.convert(button.bounds, to: nil))
        let width = MenuBarPanelLayout.width
        let bounds = (anchor.screen ?? NSScreen.main)?.visibleFrame ?? target
        let x = min(max(target.midX - width / 2, bounds.minX + 8), max(bounds.minX + 8, bounds.maxX - width - 8))
        anchorTop = target.minY - 1

        let panel = MenuPanel(contentRect: NSRect(x: x, y: anchorTop, width: width, height: 1),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: MenuPanelContent(
            store: store,
            arrowX: target.midX - x,
            showMainWindow: { [weak self] in self?.leave(for: self?.showMainWindow) },
            showSettings: { [weak self] in self?.leave(for: self?.showSettings) },
            heightChanged: { [weak self] height in self?.fit(height) }
        ))
        panel.contentView = host
        self.panel = panel
        fit(host.fittingSize.height)
        panel.orderFrontRegardless()
        panel.makeKey()
        button.highlight(true)
        // The shadow follows the drawn outline, which exists only after the first frame.
        DispatchQueue.main.async { [weak panel] in panel?.invalidateShadow() }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
    }

    /// The panel grows downward from the menu bar as its content changes.
    private func fit(_ height: CGFloat) {
        guard let panel, height > 1, abs(panel.frame.height - height) > 0.5 || panel.frame.maxY != anchorTop else { return }
        panel.setFrame(NSRect(x: panel.frame.minX, y: anchorTop - height, width: panel.frame.width, height: height), display: true)
        panel.invalidateShadow()
    }

    private func close() {
        if panel != nil { closedAt = ProcessInfo.processInfo.systemUptime }
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        item?.button?.highlight(false)
    }

    /// Let the panel go before another window is presented and activated.
    private func leave(for action: (() -> Void)?) {
        close()
        DispatchQueue.main.async { action?() }
    }

    func windowDidResignKey(_ notification: Notification) {
        // A press on the status item is handled by `toggle`; closing here too would reopen it.
        if let button = item?.button, let anchor = button.window,
           anchor.convertToScreen(button.convert(button.bounds, to: nil)).contains(NSEvent.mouseLocation) { return }
        close()
    }
}

/// Key without activating the app, so hover and shortcuts work while another app stays in front.
private final class MenuPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private struct MenuPanelContent: View {
    @Bindable var store: AppStore
    let arrowX: CGFloat
    let showMainWindow: () -> Void
    let showSettings: () -> Void
    let heightChanged: (CGFloat) -> Void

    var body: some View {
        MenuBarView(store: store, arrowX: arrowX, showMainWindow: showMainWindow, showSettings: showSettings)
            .environment(\.locale, store.preferences.language.locale)
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { heightChanged(geometry.size.height) }
                        .onChange(of: geometry.size.height) { _, height in heightChanged(height) }
                }
            }
            .fixedSize()
    }
}
