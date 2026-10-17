import SwiftUI
import ServiceManagement
import FanlineCore
import FanlineHardware

enum SettingsWindowLayout {
    static let width: CGFloat = 570
    static let height: CGFloat = 540
}

struct SettingsView: View {
    @Bindable var store: AppStore
    @FocusState private var focusedTab: SettingsSection?
    @State private var hoveredTab: SettingsSection?
    private let sections: [SettingsSection] = [.general, .display, .control, .about]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                tab(.general, title: L10n.tr("General"), icon: "gearshape")
                tab(.display, title: L10n.tr("Display"), icon: "menubar.rectangle")
                tab(.control, title: L10n.tr("Control"), icon: "fan")
                tab(.about, title: L10n.tr("About"), icon: "info.circle")
            }
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background {
                Color.black.opacity(0.18)
                    .overlay(alignment: .bottom) { Ink.hairline.frame(height: 1) }
            }
            Group {
                switch store.settingsSection {
                case .general: GeneralSettings(store: store)
                case .display: DisplaySettings(store: store)
                case .control: ControlSettings(store: store)
                case .about: AboutSettings(store: store)
                }
            }
            .id(store.settingsSection)
            .animation(nil, value: store.settingsSection)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .frame(width: SettingsWindowLayout.width, height: SettingsWindowLayout.height)
        .foregroundStyle(Color.white)
        .fanlineAtmosphere(store.snapshot?.temperature, muted: true)
        .background(TitleBarTint(color: ThermalAtmosphere.colors(for: store.snapshot?.temperature, muted: true)[0]))
        .onAppear { store.serviceManager.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.serviceManager.refresh() }
    }

    private func tab(_ section: SettingsSection, title: String, icon: String) -> some View {
        Button { select(section) } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .frame(width: 78, height: 50)
            .contentShape(Rectangle())
        }
            .buttonStyle(SettingsTabButtonStyle(
                selected: store.settingsSection == section,
                hovered: hoveredTab == section,
                focused: focusedTab == section
            ))
            .focusable(true)
            .focused($focusedTab, equals: section)
            .focusEffectDisabled()
            .onHover { inside in
                if inside { hoveredTab = section }
                else if hoveredTab == section { hoveredTab = nil }
            }
            .onKeyPress(.leftArrow) { moveTab(-1); return .handled }
            .onKeyPress(.rightArrow) { moveTab(1); return .handled }
            .accessibilityAddTraits(store.settingsSection == section ? .isSelected : [])
    }

    private func select(_ section: SettingsSection) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { store.settingsSection = section }
    }

    private func moveTab(_ offset: Int) {
        guard let index = sections.firstIndex(of: focusedTab ?? store.settingsSection) else { return }
        let next = (index + offset + sections.count) % sections.count
        select(sections[next])
        focusedTab = sections[next]
    }
}

private struct SettingsTabButtonStyle: ButtonStyle {
    let selected: Bool
    let hovered: Bool
    let focused: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .foregroundStyle(selected ? Color.white : Ink.secondary)
            .background(Color.white.opacity(fill(pressed: configuration.isPressed)), in: shape)
            .overlay {
                if focused { shape.strokeBorder(Color.white.opacity(0.45), lineWidth: 1) }
            }
    }

    private func fill(pressed: Bool) -> Double {
        if pressed { return 0.18 }
        if selected { return 0.13 }
        return hovered ? 0.07 : 0
    }
}

/// The window's own title bar takes the backdrop's top colour, so the page reads as one surface.
private struct TitleBarTint: NSViewRepresentable {
    let color: Color

    func makeNSView(context: Context) -> TintView { TintView() }
    func updateNSView(_ view: TintView, context: Context) {
        view.tint = NSColor(color)
        view.apply()
    }

    final class TintView: NSView {
        var tint: NSColor?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }
        func apply() {
            guard let window, let tint else { return }
            window.titlebarAppearsTransparent = true
            window.backgroundColor = tint
        }
    }
}

private struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 12) { content }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
        }
        .controlSize(.small)
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TileHeader(title: title, systemImage: systemImage)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 4)
            content
        }
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanlineTile()
    }
}

private struct SettingsRow<Accessory: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            accessory
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(minHeight: 40)
    }
}

private struct SettingsRule: View {
    var body: some View { Ink.hairline.frame(height: 1).padding(.leading, 14) }
}

private struct SettingsNote: View {
    enum Tone { case plain, caution, failure }
    let text: String
    var tone = Tone.plain

    var body: some View {
        Group {
            if tone == .plain { Text(text) }
            else { Label(text, systemImage: tone == .caution ? "exclamationmark.triangle" : "exclamationmark.circle") }
        }
        .font(.system(size: 11))
        .foregroundStyle(tone == .plain ? Ink.secondary : tone == .caution ? Color.orange : Ink.warning)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

struct GeneralSettings: View {
    @Bindable var store: AppStore

    var body: some View {
        SettingsPage {
            SettingsCard(title: L10n.tr("Language"), systemImage: "globe") {
                SettingsRow(title: L10n.tr("App language")) {
                    Picker(L10n.tr("App language"), selection: $store.preferences.language) {
                        ForEach(AppLanguage.allCases, id: \.self) { language in
                            Text(language.title).tag(language)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsCard(title: L10n.tr("Launch at login"), systemImage: "power") {
                SettingsRow(title: L10n.tr("Launch Fanline at login")) {
                    if store.serviceManager.isUpdating {
                        ProgressView().controlSize(.small).accessibilityLabel(L10n.tr("Updating login item"))
                    }
                    Toggle(L10n.tr("Launch Fanline at login"), isOn: Binding(
                        get: { store.serviceManager.loginEnabled },
                        set: { value in Task { await store.serviceManager.setLoginEnabled(value) } }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .disabled(store.serviceManager.isUpdating || store.serviceManager.loginStatus == .notFound)
                }
                if store.serviceManager.loginStatus == .requiresApproval {
                    SettingsRule()
                    SettingsRow(title: L10n.tr("Approve Fanline in macOS Login Items to finish setup.")) {
                        Button(L10n.tr("Open System Settings…")) { store.serviceManager.openApprovalSettings() }
                            .buttonStyle(FanlineControlStyle())
                    }
                } else if store.serviceManager.loginStatus == .notFound {
                    SettingsNote(text: L10n.tr("The login item is unavailable in this build."))
                }
                if let error = store.serviceManager.loginError {
                    SettingsNote(text: error, tone: .failure)
                }
            }
            SettingsCard(title: L10n.tr("Readings"), systemImage: "thermometer.medium") {
                SettingsRow(title: L10n.tr("Temperature units")) {
                    Picker(L10n.tr("Temperature units"), selection: $store.preferences.temperatureUnit) {
                        Text(L10n.tr("Celsius (°C)")).tag(TemperatureUnit.celsius)
                        Text(L10n.tr("Fahrenheit (°F)")).tag(TemperatureUnit.fahrenheit)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRule()
                SettingsRow(title: L10n.tr("Display refresh"),
                            detail: L10n.tr("This changes how often readings appear. Fan control safety checks run independently.")) {
                    Picker(L10n.tr("Display refresh"), selection: $store.preferences.monitoringInterval) {
                        Text(L10n.tr("Every 2 seconds")).tag(2.0)
                        Text(L10n.tr("Every 5 seconds")).tag(5.0)
                        Text(L10n.tr("Every 10 seconds")).tag(10.0)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }
}

struct DisplaySettings: View {
    @Bindable var store: AppStore

    var body: some View {
        let showsMenuBar = store.preferences.appVisibility.showsMenuBar
        SettingsPage {
            SettingsCard(title: L10n.tr("Show Fanline in"), systemImage: "dock.rectangle") {
                Picker(L10n.tr("App visibility"), selection: $store.preferences.appVisibility) {
                    ForEach(AppVisibility.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                if store.preferences.appVisibility == .hidden {
                    SettingsNote(text: L10n.tr("Both icons are hidden. Reopen Fanline from Finder or Spotlight to return to Settings."))
                }
            }
            SettingsCard(title: L10n.tr("Menu bar content"), systemImage: "menubar.rectangle") {
                if showsMenuBar {
                    menuBarPreview
                    SettingsRule()
                }
                SettingsRow(title: L10n.tr("Show")) {
                    Picker(L10n.tr("Show"), selection: $store.preferences.menuBarDisplay) {
                        Text(L10n.tr("Icon")).tag(MenuBarDisplay.icon)
                        Text(L10n.tr("Temperature")).tag(MenuBarDisplay.temperature)
                        Text(L10n.tr("Fan speed")).tag(MenuBarDisplay.speed)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if showsMenuBar, let explanation = displayExplanation {
                    SettingsNote(text: explanation)
                }
                SettingsRule()
                SettingsRow(title: L10n.tr("Animate the icon"),
                            detail: L10n.tr("The fan in the menu bar turns with the measured fan speed.")) {
                    Toggle(L10n.tr("Animate the icon"), isOn: $store.preferences.animatesMenuBarIcon)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                if !showsMenuBar {
                    SettingsNote(text: L10n.tr("Choose a menu bar visibility option above to enable this control."))
                }
            }
            .disabled(!showsMenuBar)
        }
    }

    /// The status item as it currently appears, on a strip standing in for the menu bar.
    private var menuBarPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Image(nsImage: MenuBarFanIcon.image(badge: store.menuBarBadge))
                    .renderingMode(.template)
                if !store.menuBarText.isEmpty {
                    Text(store.menuBarText).font(.system(size: 13).monospacedDigit())
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(L10n.tr("Preview"))
            Text(L10n.tr("The badge shows what is running: A for System Automatic, a number for the profile's place in the list, M for a temporary speed."))
                .font(.system(size: 11))
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var displayExplanation: String? {
        switch store.preferences.menuBarDisplay {
        case .icon:
            nil
        case .temperature:
            L10n.tr("Shows the current built-in temperature reading. Source: %@.",
                    ((store.snapshot?.temperatureSource).map { L10n.tr($0) } ?? L10n.tr("Unavailable")) as NSString)
        case .speed:
            L10n.tr("Shows the highest measured fan speed in RPM.")
        }
    }
}

struct ControlSettings: View {
    @Bindable var store: AppStore
    @State private var removing = false
    @State private var actionError: String?

    var body: some View {
        SettingsPage {
            SettingsCard(title: L10n.tr("Fan control service"), systemImage: "lock.shield") {
                SettingsRow(title: L10n.tr("Authorization")) {
                    Text(store.serviceManager.statusTitle).font(.system(size: 12)).foregroundStyle(Ink.secondary)
                }
                SettingsRule()
                SettingsRow(title: L10n.tr("Control connection")) {
                    HStack(spacing: 6) {
                        Circle().fill(store.helperConnected ? Ink.live : Ink.tertiary).frame(width: 6, height: 6)
                        Text(store.helperConnected ? L10n.tr("Connected") : L10n.tr("Not connected"))
                            .font(.system(size: 12))
                            .foregroundStyle(Ink.secondary)
                    }
                }
                if let explanation = statusExplanation {
                    SettingsNote(text: explanation)
                }
                if let issue = store.controlSetupIssue {
                    SettingsNote(text: issue, tone: .caution)
                }
                if let error = store.serviceManager.controlError {
                    SettingsNote(text: error, tone: .failure)
                }
                if let error = store.controlConnectionError {
                    SettingsNote(text: error, tone: .caution)
                }
                if let actionError {
                    SettingsNote(text: actionError, tone: .failure)
                }
                serviceAction
                    .buttonStyle(FanlineControlStyle())
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
            }
            SettingsCard(title: L10n.tr("Automatic recovery"), systemImage: "arrow.counterclockwise") {
                SettingsRow(title: L10n.tr("Resume my curve automatically"),
                            detail: L10n.tr("After sleep, a relaunch, or a dropped connection, the curve you last chose is applied again. Choosing System Automatic yourself is always kept.")) {
                    Toggle(L10n.tr("Resume my curve automatically"), isOn: $store.preferences.resumesControl)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                SettingsRule()
                SettingsNote(text: L10n.tr("Sleep, stale readings, or disconnect restore System Automatic. Custom curves and fixed speeds require a healthy connection."))
            }
            SettingsCard(title: L10n.tr("Temporary control"), systemImage: "timer") {
                SettingsRow(title: L10n.tr("Preferred duration"),
                            detail: L10n.tr("Changing this does not start control. The timer starts when a fixed speed is confirmed.")) {
                    Picker(L10n.tr("Preferred duration"), selection: $store.preferences.defaultDuration) {
                        Text(L10n.tr("5 min")).tag(300.0)
                        Text(L10n.tr("15 min")).tag(900.0)
                        Text(L10n.tr("30 min")).tag(1800.0)
                        Text(L10n.tr("60 min")).tag(3600.0)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsCard(title: L10n.tr("Temporary speed menu"), systemImage: "list.bullet") {
                TemporarySpeedPresetsEditor(
                    configuredPresets: $store.preferences.temporarySpeedPresets,
                    hardwareRange: TemporarySpeedInput.limits(for: store.snapshot?.fans ?? [])
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .confirmationDialog(L10n.tr("Remove the fan control service?"), isPresented: $removing) {
            Button(L10n.tr("Restore automatic and remove"), role: .destructive) {
                Task {
                    actionError = nil
                    let restored = await store.restoreAutomatic(showError: false)
                    if restored { await store.serviceManager.unregister() }
                    else { actionError = L10n.tr("Could not verify System Automatic. The service remains installed.") }
                }
            }
        } message: { Text(L10n.tr("Curve editing and read-only monitoring remain available.")) }
    }

    @ViewBuilder private var serviceAction: some View {
        switch store.serviceManager.status {
        case .enabled:
            Button(L10n.tr("Remove service…"), role: .destructive) { removing = true }
                .disabled(store.isBusy || !store.helperConnected || store.serviceManager.isUpdating)
        case .requiresApproval:
            if store.controlSetupIssue == nil {
                Button(L10n.tr("Open System Settings…")) { store.serviceManager.openApprovalSettings() }
                    .disabled(store.serviceManager.isUpdating)
            }
        case .notRegistered:
            if store.controlSetupIssue == nil {
                Button(L10n.tr("Authorize fan control…")) { store.serviceManager.authorize() }
                    .disabled(store.serviceManager.isUpdating)
            }
        case .notFound:
            EmptyView()
        @unknown default:
            EmptyView()
        }
    }

    private var statusExplanation: String? {
        guard store.controlSetupIssue == nil else { return nil }
        switch store.serviceManager.status {
        case .enabled:
            if store.helperConnected {
                return store.canApply
                    ? L10n.tr("Control service connected and ready for fan speed changes. Disconnect restores System Automatic.")
                    : L10n.tr("Control service connected, but fan speed changes are unavailable under current conditions. Disconnect restores System Automatic.")
            }
            return L10n.tr("Fanline retries this control connection automatically. Read-only monitoring keeps trying while fan writes are unavailable.")
        case .requiresApproval:
            return L10n.tr("Approve Fanline in macOS Login Items to allow fan speed changes. Read-only monitoring continues automatically.")
        case .notRegistered:
            return L10n.tr("Authorize only to change fan speeds. Read-only monitoring starts and retries automatically without the service.")
        case .notFound:
            return L10n.tr("macOS cannot find the control service in this app. Automatic read-only monitoring remains available.")
        @unknown default:
            return L10n.tr("Control service status is unknown. Readings do not require authorization, and Fanline checks again automatically.")
        }
    }
}

struct AboutSettings: View {
    @Bindable var store: AppStore

    var body: some View {
        SettingsPage {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.tr("Fanline")).font(.system(size: 20, weight: .semibold))
                    Text(L10n.tr("Version 0.1.0")).font(.system(size: 11)).foregroundStyle(Ink.secondary)
                }
                Spacer(minLength: 0)
                Button(L10n.tr("Export profile library…")) {
                    guard ProfileEditCommit.send(for: store) else { return }
                    store.exportProfiles()
                }
                .buttonStyle(FanlineControlStyle())
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            SettingsCard(title: L10n.tr("About"), systemImage: "info.circle") {
                value(L10n.tr("Privacy"), L10n.tr("Local only · No analytics · No network"))
                SettingsRule()
                value(L10n.tr("License"), L10n.tr("MIT · Open source"))
                SettingsRule()
                value(L10n.tr("System"), ProcessInfo.processInfo.operatingSystemVersionString)
            }
            SettingsCard(title: L10n.tr("Temperature source"), systemImage: "thermometer.medium") {
                SettingsNote(text: (store.snapshot?.temperatureSource).map { L10n.tr($0) } ?? L10n.tr("Unavailable"))
                    .foregroundStyle(Color.white)
                SettingsRule()
                SettingsNote(text: L10n.tr("Fanline reports observed built-in thermal readings. Apple does not publish the exact inputs to its factory fan policy; System Automatic remains under macOS control."))
            }
        }
    }

    private func value(_ title: String, _ value: String) -> some View {
        SettingsRow(title: title) {
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(Ink.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}
