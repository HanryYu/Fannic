import SwiftUI
import FanlineCore
import FanlineHardware

enum MenuBarPanelLayout {
    static let width: CGFloat = 324
    static let rowHeight: CGFloat = 32
    /// A half row hints that a long profile list scrolls.
    static let visibleProfiles = 5.5
}

struct MenuBarView: View {
    @Bindable var store: AppStore
    /// The open main window, when one exists; avoids stacking duplicate windows.
    var mainWindow: () -> NSWindow? = { nil }
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var duration = 900.0

    var speeds: [Int] {
        TemporarySpeedPresetModel.resolvedValues(
            configured: store.preferences.temporarySpeedPresets,
            hardwareRange: TemporarySpeedInput.limits(for: store.snapshot?.fans ?? [])
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            MenuMonitorCard(store: store)
            controlSection
            if !speeds.isEmpty { speedSection }
            if let notice { noticeLine(notice.text, failure: notice.failure) }
            footer
        }
        .padding(12)
        .frame(width: MenuBarPanelLayout.width)
        .onAppear { duration = store.preferences.defaultDuration }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(verbatim: "Fannic")
                        .font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 5) {
                        Circle().fill(statusColor).frame(width: 6, height: 6)
                        Text(store.controlTitle)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 19)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                }
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                // Let the panel resign key before the window is presented and activated.
                DispatchQueue.main.async {
                    openSettings()
                    NSApp.activate(ignoringOtherApps: true)
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(MenuQuietButtonStyle(shape: .circle))
            .keyboardShortcut(",")
            .help(L10n.tr("Settings (⌘,)"))
            .accessibilityLabel(L10n.tr("Settings"))
        }
    }

    private var statusColor: Color {
        if store.snapshot == nil { return store.hardwareError == nil ? .secondary : .orange }
        return .green
    }

    private var detail: String {
        if let status = store.profileActivationStatus { return status }
        if store.isPreparingControl { return L10n.tr("Preparing fan control…") }
        if store.isRecoveringControl { return L10n.tr("Restoring System Automatic…") }
        if store.overrideRPM != nil {
            guard let until = store.overrideUntil else { return L10n.tr("Until stopped") }
            return L10n.tr("Automatic at %@", until.formatted(date: .omitted, time: .shortened) as NSString)
        }
        if store.activeProfile != nil { return L10n.tr("Curve active") }
        guard store.snapshot != nil else {
            return store.hardwareError == nil ? L10n.tr("Connecting…") : L10n.tr("Retrying…")
        }
        return store.systemAutomaticActive ? L10n.tr("Managed by macOS") : L10n.tr("Monitoring")
    }

    private var controlSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(L10n.tr("Fan control"))
            VStack(spacing: 1) {
                MenuChoiceRow(
                    title: L10n.tr("System Automatic"),
                    state: store.systemAutomaticActive ? .active : .idle,
                    available: (store.helperConnected && !store.isBusy) || store.pendingProfileID != nil,
                    action: { Task { await store.restoreAutomatic() } }
                ) {
                    Text(L10n.tr("Auto"))
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.5)
                        .textCase(.uppercase)
                        .foregroundStyle(store.systemAutomaticActive ? Color.accentColor : Color.secondary)
                }
                if Double(store.profiles.count) > MenuBarPanelLayout.visibleProfiles {
                    ScrollViewReader { proxy in
                        ScrollView { profileRows }
                            .onAppear { proxy.scrollTo(store.pendingProfileID ?? store.activeProfile?.id, anchor: .center) }
                    }
                    .frame(height: MenuBarPanelLayout.visibleProfiles * (MenuBarPanelLayout.rowHeight + 1))
                } else {
                    profileRows
                }
            }
            .padding(4)
            .fanlinePanel()
        }
    }

    private var profileRows: some View {
        VStack(spacing: 1) {
            ForEach(store.profiles) { profile in
                let active = store.activeProfile?.id == profile.id
                MenuChoiceRow(
                    title: profile.name,
                    state: store.pendingProfileID == profile.id ? .pending : active ? .active : .idle,
                    action: {
                        guard ProfileEditCommit.send(for: store) else { return }
                        store.requestProfileActivation(profile.id)
                    }
                ) {
                    CurveThumbnail(profile: profile, selected: active, marker: active ? store.snapshot?.temperature : nil)
                }
                .id(profile.id)
            }
        }
    }

    private var speedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                sectionTitle(L10n.tr("Temporary speed"))
                Text(L10n.tr("RPM"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                Menu {
                    Picker(L10n.tr("Restore automatic after"), selection: $duration) {
                        Text(L10n.tr("5 minutes")).tag(300.0)
                        Text(L10n.tr("15 minutes")).tag(900.0)
                        Text(L10n.tr("30 minutes")).tag(1800.0)
                        Text(L10n.tr("1 hour")).tag(3600.0)
                        Text(L10n.tr("Until stopped")).tag(0.0)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Text(durationTitle).font(.system(size: 11))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L10n.tr("Restore automatic after"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(speeds, id: \.self) { speed in
                    Button {
                        Task { await store.setOverride(rpm: Double(speed), duration: duration == 0 ? nil : duration) }
                    } label: {
                        Text(speed.formatted())
                    }
                    .buttonStyle(MenuSpeedChipStyle(selected: store.overrideRPM == Double(speed)))
                    .accessibilityLabel(L10n.tr("%@ RPM", speed.formatted() as NSString))
                }
            }
        }
        .disabled(!store.canApply)
    }

    private var durationTitle: String {
        switch duration {
        case 0: L10n.tr("Until stopped")
        case 3600: L10n.tr("1 hour")
        default: L10n.tr("%d minutes", Int(duration / 60))
        }
    }

    private var notice: (text: String, failure: Bool)? {
        if let error = store.error { return (error, true) }
        if let issue = store.controlSetupIssue ?? store.hardwareError { return (issue, false) }
        return nil
    }

    private func noticeLine(_ text: String, failure: Bool) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.system(size: 11))
            .foregroundStyle(failure ? Color.red : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button(L10n.tr("Open Fanline")) {
                if let window = mainWindow(), window.isVisible || window.isMiniaturized {
                    window.deminiaturize(nil)
                    window.makeKeyAndOrderFront(nil)
                } else {
                    openWindow(id: "main")
                }
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(FanlineControlStyle())
            Spacer(minLength: 0)
            Button(L10n.tr("Quit Fanline")) { NSApp.terminate(nil) }
                .buttonStyle(MenuQuietButtonStyle(shape: .rounded))
                .keyboardShortcut("q")
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 2)
    }
}

private struct MenuMonitorCard: View {
    @Bindable var store: AppStore

    private struct Readout: Identifiable {
        let id: String
        let title: String
        let caption: String
        let fraction: Double?
        var marker: Double?
        var tint: Color = .accentColor
        let value: String
        let unit: String
    }

    private var readouts: [Readout] {
        let unit = store.preferences.temperatureUnit
        let snapshot = store.snapshot
        let state = snapshot?.thermalState ?? "unknown"
        var result = [Readout(
            id: "temperature",
            title: L10n.tr("Temperature"),
            caption: state == "unknown" ? FanlineReading.missing : L10n.tr(state).localizedCapitalized,
            fraction: snapshot?.temperature.flatMap { FanlineReading.fraction($0, in: FanlineReading.temperatureRange) },
            tint: FanlineReading.temperatureTint(snapshot?.temperature),
            value: snapshot?.temperature.map { String(format: "%.0f", unit.display($0)) } ?? FanlineReading.missing,
            unit: unit.symbol
        )]
        for fan in snapshot?.fans ?? [] {
            result.append(Readout(
                id: "fan-\(fan.id)",
                title: FanlineReading.name(of: fan),
                caption: "\(FanlineReading.rpm(fan.minRPM))–\(FanlineReading.rpm(fan.maxRPM))",
                fraction: FanlineReading.fraction(of: fan),
                marker: FanlineReading.targetFraction(of: fan),
                value: FanlineReading.rpm(fan.actualRPM),
                unit: L10n.tr("RPM")
            ))
        }
        return result
    }

    var body: some View {
        let readouts = readouts
        VStack(spacing: 0) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: min(3, readouts.count)), spacing: 12) {
                ForEach(readouts) { readout in
                    VStack(spacing: 5) {
                        DialGauge(fraction: readout.fraction, marker: readout.marker, tint: readout.tint,
                                  value: readout.value, unit: readout.unit)
                            .frame(width: 84, height: 84)
                        VStack(spacing: 1) {
                            Text(readout.title)
                                .font(.system(size: 11, weight: .medium))
                            Text(readout.caption)
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(readout.title)
                    .accessibilityValue("\(readout.value) \(readout.unit)")
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 14)
            .padding(.bottom, 11)
            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(L10n.tr("Temperature · last 5 minutes"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                TemperatureTrend(samples: store.history, window: AppStore.historyWindow, unit: store.preferences.temperatureUnit)
                    .frame(height: 36)
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 11)
        }
        .fanlinePanel(cornerRadius: 12)
    }
}

private enum MenuChoiceState { case idle, active, pending }

private struct MenuChoiceRow<Leading: View>: View {
    let title: String
    let state: MenuChoiceState
    var available = true
    let action: () -> Void
    @ViewBuilder let leading: Leading
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                leading.frame(width: 36, height: 16)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                switch state {
                case .active:
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                case .pending:
                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                case .idle:
                    EmptyView()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: MenuBarPanelLayout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle(fill: fill, dimmed: !available && state != .active))
        // A disabled control would grey out the accent that marks the running choice.
        .allowsHitTesting(available)
        .disabled(!available && state != .active)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(state == .active ? .isSelected : [])
    }

    /// Keeps the running choice at full strength even while its action is unavailable.
    private struct RowStyle: ButtonStyle {
        let fill: Color
        let dimmed: Bool

        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            configuration.label
                .foregroundStyle(Color.primary)
                .background {
                    shape.fill(fill).overlay { shape.fill(Color.primary.opacity(configuration.isPressed ? 0.06 : 0)) }
                }
                .opacity(dimmed ? 0.42 : 1)
        }
    }

    private var fill: Color {
        if state == .active { return Color.accentColor.opacity(0.14) }
        return hovered && available ? Color.primary.opacity(0.07) : .clear
    }
}

private struct MenuSpeedChipStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Chip(configuration: configuration, selected: selected)
    }

    private struct Chip: View {
        let configuration: ButtonStyle.Configuration
        let selected: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.displayScale) private var displayScale
        @State private var hovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            configuration.label
                .font(FanlineType.numeral(12, weight: .medium))
                .foregroundStyle(selected ? Color.white : Color.primary.opacity(isEnabled ? 0.9 : 0.35))
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background {
                    shape.fill(selected ? Color.accentColor : Color.primary.opacity(hovered && isEnabled ? 0.11 : 0.06))
                        .overlay { shape.fill(Color.black.opacity(configuration.isPressed ? 0.12 : 0)) }
                }
                .overlay { shape.strokeBorder(Color.primary.opacity(selected ? 0 : 0.09), lineWidth: 1 / displayScale) }
                .contentShape(shape)
                .onHover { hovered = $0 }
        }
    }
}

private struct MenuQuietButtonStyle: ButtonStyle {
    enum Outline { case circle, rounded }
    let shape: Outline

    func makeBody(configuration: Configuration) -> some View {
        Surface(configuration: configuration, shape: shape)
    }

    private struct Surface: View {
        let configuration: ButtonStyle.Configuration
        let shape: Outline
        @State private var hovered = false

        var body: some View {
            let fill = Color.primary.opacity(configuration.isPressed ? 0.16 : hovered ? 0.11 : shape == .circle ? 0.07 : 0)
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.primary.opacity(hovered ? 0.9 : 0.62))
                .padding(.horizontal, shape == .circle ? 0 : 10)
                .frame(minHeight: 28)
                .background {
                    if shape == .circle { Circle().fill(fill) }
                    else { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill) }
                }
                .onHover { hovered = $0 }
        }
    }
}
