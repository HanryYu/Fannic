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
            HStack(spacing: 8) {
                tab(.general, title: L10n.tr("General"), icon: "gearshape")
                tab(.display, title: L10n.tr("Display"), icon: "menubar.rectangle")
                tab(.control, title: L10n.tr("Control"), icon: "fan")
                tab(.about, title: L10n.tr("About"), icon: "info.circle")
            }
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(.bar)
            Divider()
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
        .onAppear { store.serviceManager.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.serviceManager.refresh() }
    }
    private func tab(_ section: SettingsSection, title: String, icon: String) -> some View {
        Button { select(section) } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 19))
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
        configuration.label
            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            .background(backgroundColor(pressed: configuration.isPressed), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.primary.opacity(0.4), lineWidth: 1)
                }
            }
    }

    private func backgroundColor(pressed: Bool) -> Color {
        if pressed { return Color.primary.opacity(0.11) }
        if selected { return Color.accentColor.opacity(0.10) }
        if hovered { return Color.primary.opacity(0.06) }
        return .clear
    }
}

struct GeneralSettings: View {
    @Bindable var store: AppStore
    var body: some View {
        Form {
            Section(L10n.tr("Language")) {
                Picker(L10n.tr("App language"), selection: $store.preferences.language) {
                    ForEach(AppLanguage.allCases, id: \.self) { language in
                        Text(language.title).tag(language)
                    }
                }
                .pickerStyle(.menu)
            }
            Section(L10n.tr("Launch at login")) {
                HStack(spacing: 10) {
                    Toggle(L10n.tr("Launch Fanline at login"), isOn: Binding(
                        get: { store.serviceManager.loginEnabled },
                        set: { value in Task { await store.serviceManager.setLoginEnabled(value) } }))
                        .disabled(store.serviceManager.isUpdating || store.serviceManager.loginStatus == .notFound)
                    if store.serviceManager.isUpdating {
                        ProgressView().controlSize(.small).accessibilityLabel(L10n.tr("Updating login item"))
                    }
                }
                if store.serviceManager.loginStatus == .requiresApproval {
                    Text(L10n.tr("Approve Fanline in macOS Login Items to finish setup."))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(L10n.tr("Open System Settings…")) { store.serviceManager.openApprovalSettings() }
                        .buttonStyle(FanlineControlStyle())
                } else if store.serviceManager.loginStatus == .notFound {
                    Text(L10n.tr("The login item is unavailable in this build."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let error = store.serviceManager.loginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                Text(L10n.tr("Launching Fanline never resumes custom fan control automatically."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L10n.tr("Readings")) {
                Picker(L10n.tr("Temperature units"), selection: $store.preferences.temperatureUnit) {
                    Text(L10n.tr("Celsius (°C)")).tag(TemperatureUnit.celsius)
                    Text(L10n.tr("Fahrenheit (°F)")).tag(TemperatureUnit.fahrenheit)
                }
                .pickerStyle(.segmented)
                Picker(L10n.tr("Display refresh"), selection: $store.preferences.monitoringInterval) {
                    Text(L10n.tr("Every 2 seconds")).tag(2.0)
                    Text(L10n.tr("Every 5 seconds")).tag(5.0)
                    Text(L10n.tr("Every 10 seconds")).tag(10.0)
                }
                .pickerStyle(.menu)
                Text(L10n.tr("This changes how often readings appear. Fan control safety checks run independently."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
            .controlSize(.small)
    }
}

struct DisplaySettings: View {
    @Bindable var store: AppStore

    var body: some View {
        Form {
            Section(L10n.tr("Show Fanline in")) {
                Picker(L10n.tr("App visibility"), selection: $store.preferences.appVisibility) {
                    ForEach(AppVisibility.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                if store.preferences.appVisibility == .hidden {
                    Text(L10n.tr("Both icons are hidden. Reopen Fanline from Finder or Spotlight to return to Settings."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L10n.tr("Menu bar content")) {
                Picker(L10n.tr("Show"), selection: $store.preferences.menuBarDisplay) {
                    Text(L10n.tr("Icon")).tag(MenuBarDisplay.icon)
                    Text(L10n.tr("Temperature")).tag(MenuBarDisplay.temperature)
                    Text(L10n.tr("Fan speed")).tag(MenuBarDisplay.speed)
                }
                .pickerStyle(.segmented)
                .disabled(!store.preferences.appVisibility.showsMenuBar)
                if store.preferences.appVisibility.showsMenuBar {
                    HStack(spacing: 8) {
                        Text(L10n.tr("Preview"))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "fan")
                        if !store.menuBarText.isEmpty { Text(store.menuBarText).monospacedDigit() }
                    }
                    .font(.system(size: 12))
                    .accessibilityElement(children: .combine)
                    displayExplanation
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(L10n.tr("Choose a menu bar visibility option above to enable this control."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .controlSize(.small)
    }

    @ViewBuilder private var displayExplanation: some View {
        switch store.preferences.menuBarDisplay {
        case .icon:
            EmptyView()
        case .temperature:
            Text(L10n.tr("Shows the current built-in temperature reading. Source: %@.",
                         ((store.snapshot?.temperatureSource).map { L10n.tr($0) } ?? L10n.tr("Unavailable")) as NSString))
        case .speed:
            Text(L10n.tr("Shows the highest measured fan speed in RPM."))
        }
    }
}

struct ControlSettings: View {
    @Bindable var store: AppStore
    @State private var removing = false
    @State private var actionError: String?

    var body: some View {
        Form {
            Section(L10n.tr("Fan control service")) {
                LabeledContent(L10n.tr("Authorization"), value: store.serviceManager.statusTitle)
                LabeledContent(L10n.tr("Control connection"), value: store.helperConnected ? L10n.tr("Connected") : L10n.tr("Not connected"))
                statusExplanation
                    .font(.caption).foregroundStyle(.secondary)
                if let issue = store.controlSetupIssue {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                serviceAction.buttonStyle(FanlineControlStyle())
                if let error = store.serviceManager.controlError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                if let error = store.controlConnectionError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let actionError {
                    Text(actionError).font(.caption).foregroundStyle(.red)
                }
            }
            Section(L10n.tr("Temporary control")) {
                Picker(L10n.tr("Preferred duration"), selection: $store.preferences.defaultDuration) {
                    Text(L10n.tr("5 min")).tag(300.0)
                    Text(L10n.tr("15 min")).tag(900.0)
                    Text(L10n.tr("30 min")).tag(1800.0)
                    Text(L10n.tr("60 min")).tag(3600.0)
                }
                .pickerStyle(.segmented)
                Text(L10n.tr("Changing this does not start control. The timer starts when a fixed speed is confirmed."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L10n.tr("Temporary speed menu")) {
                TemporarySpeedPresetsEditor(
                    configuredPresets: $store.preferences.temporarySpeedPresets,
                    hardwareRange: TemporarySpeedInput.limits(for: store.snapshot?.fans ?? [])
                )
            }
            Section(L10n.tr("Automatic recovery")) {
                Text(L10n.tr("Sleep, stale readings, or disconnect restore System Automatic. Custom curves and fixed speeds require a healthy connection."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
            .controlSize(.small)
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

    @ViewBuilder private var statusExplanation: some View {
        if store.controlSetupIssue == nil {
            switch store.serviceManager.status {
            case .enabled:
                if store.helperConnected {
                    if store.canApply {
                        Text(L10n.tr("Control service connected and ready for fan speed changes. Disconnect restores System Automatic."))
                    } else {
                        Text(L10n.tr("Control service connected, but fan speed changes are unavailable under current conditions. Disconnect restores System Automatic."))
                    }
                } else {
                    Text(L10n.tr("Fanline retries this control connection automatically. Read-only monitoring keeps trying while fan writes are unavailable."))
                }
            case .requiresApproval:
                Text(L10n.tr("Approve Fanline in macOS Login Items to allow fan speed changes. Read-only monitoring continues automatically."))
            case .notRegistered:
                Text(L10n.tr("Authorize only to change fan speeds. Read-only monitoring starts and retries automatically without the service."))
            case .notFound:
                Text(L10n.tr("macOS cannot find the control service in this app. Automatic read-only monitoring remains available."))
            @unknown default:
                Text(L10n.tr("Control service status is unknown. Readings do not require authorization, and Fanline checks again automatically."))
            }
        }
    }
}

struct AboutSettings: View {
    @Bindable var store: AppStore
    var body: some View {
        VStack(spacing: 15) {
            VStack(spacing: 5) {
                Text(L10n.tr("Fanline")).font(.title2.bold())
                Text(L10n.tr("Version 0.1.0")).font(.caption).foregroundStyle(.secondary)
            }.padding(.top, 28)
            Form {
                LabeledContent(L10n.tr("Privacy"), value: L10n.tr("Local only · No analytics · No network"))
                LabeledContent(L10n.tr("License"), value: L10n.tr("MIT · Open source"))
                LabeledContent(L10n.tr("System"), value: ProcessInfo.processInfo.operatingSystemVersionString)
                LabeledContent(L10n.tr("Temperature source"), value: (store.snapshot?.temperatureSource).map { L10n.tr($0) } ?? L10n.tr("Unavailable"))
                Text(L10n.tr("Fanline reports observed built-in thermal readings. Apple does not publish the exact inputs to its factory fan policy; System Automatic remains under macOS control."))
                    .font(.caption).foregroundStyle(.secondary)
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            Button(L10n.tr("Export profile library…")) { guard ProfileEditCommit.send(for: store) else { return }; store.exportProfiles() }.buttonStyle(FanlineControlStyle()).padding(.bottom, 20)
        }
    }
}
