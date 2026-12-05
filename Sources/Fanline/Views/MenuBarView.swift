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
    /// Where the status item sits above the panel, so the pointer can aim at it.
    var arrowX: CGFloat?
    var showMainWindow: () -> Void = {}
    var showSettings: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var duration = 900.0
    @State private var scrub: SparklinePoint?

    var speeds: [Int] {
        TemporarySpeedPresetModel.resolvedValues(
            configured: store.preferences.temporarySpeedPresets,
            hardwareRange: TemporarySpeedInput.limits(for: store.snapshot?.fans ?? [])
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            hero
            fanTiles
            controlSection
            if !speeds.isEmpty { speedSection }
            if let notice { noticeLine(notice.text, failure: notice.failure) }
            if let update = store.visibleAvailableUpdate { updateRow(update) }
            footer
        }
        .padding(12)
        .padding(.top, arrowX == nil ? 0 : MenuPanelShape.arrowSize.height)
        .frame(width: MenuBarPanelLayout.width)
        .foregroundStyle(Color.white)
        .fanlineAtmosphere(store.snapshot?.temperature, in: MenuPanelShape(arrowX: arrowX))
        .onAppear { duration = store.preferences.defaultDuration }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Circle().fill(statusColor).frame(width: 6, height: 6)
            Text(store.controlTitle)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            if let state = store.snapshot?.thermalState, state != "unknown" {
                Label(L10n.tr(state).localizedCapitalized, systemImage: FanlineReading.thermalSymbol(state))
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Button(action: showSettings) {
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

    /// The reading the panel is about, set the way Weather sets the current temperature.
    private var hero: some View {
        let unit = store.preferences.temperatureUnit
        let temperature = FanlineReading.degrees(store.snapshot?.temperature, in: unit)
        return HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(temperature)
                    .font(FanlineType.display(58))
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: temperature)
                    .frame(height: 60)
                Text(detail)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.tr("Temperature"))
            .accessibilityValue("\(temperature), \(detail)")
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 5) {
                Sparkline(points: FanlineReading.temperatureSeries(store.history), window: AppStore.historyWindow, scrub: $scrub)
                    .frame(width: 136, height: 42)
                Text(scrub.map { FanlineReading.stamped(FanlineReading.degrees($0.value, in: unit), at: $0.time,
                                                        locale: store.preferences.language.locale) }
                     ?? FanlineReading.highLow(store.history, in: unit) ?? L10n.tr("Temperature · last 5 minutes"))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
                    .help(L10n.tr("Temperature · last 5 minutes"))
            }
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var fanTiles: some View {
        let fans = store.snapshot?.fans ?? []
        if let fan = fans.first, fans.count == 1 {
            // A lone fan has the row to itself, so it carries its recent speed too.
            FanTile(fan: fan, history: store.history)
        } else if !fans.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                ForEach(fans, id: \.id) { FanTile(fan: $0) }
            }
        }
    }

    private var statusColor: Color {
        if store.snapshot == nil { return store.hardwareError == nil ? Ink.tertiary : .orange }
        return Ink.live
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
        VStack(alignment: .leading, spacing: 5) {
            TileHeader(title: L10n.tr("Fan control"), systemImage: "slider.horizontal.3")
                .padding(.horizontal, 7)
            VStack(spacing: 1) {
                MenuChoiceRow(
                    title: L10n.tr("System Automatic"),
                    state: store.systemAutomaticActive ? .active : .idle,
                    available: (store.helperConnected && !store.isBusy) || store.pendingProfileID != nil,
                    action: { Task { await store.restoreAutomatic() } }
                ) {
                    Text(L10n.tr("Auto"))
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.5)
                        .textCase(.uppercase)
                        .foregroundStyle(store.systemAutomaticActive ? Color.white : Ink.secondary)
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
        }
        .padding(.horizontal, 4)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .fanlineTile()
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                TileHeader(title: L10n.tr("Temporary speed"), systemImage: "timer")
                Text(L10n.tr("RPM"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Ink.tertiary)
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
        .padding(11)
        .fanlineTile()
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
        if let issue = store.controlSetupIssue ?? store.hardwareError ?? store.fallbackNotice { return (issue, false) }
        return nil
    }

    private func noticeLine(_ text: String, failure: Bool) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.system(size: 11))
            .foregroundStyle(failure ? Ink.warning : Ink.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private func updateRow(_ update: AppReleaseUpdate) -> some View {
        Button {
            store.settingsSection = .about
            showSettings()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(L10n.tr("Update available: %@", update.version.description as NSString))
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Ink.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .fanlineTile()
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button(L10n.tr("Open Fanline"), action: showMainWindow)
                .buttonStyle(FanlineControlStyle())
            Spacer(minLength: 0)
            Button(L10n.tr("Quit Fanline")) { NSApp.terminate(nil) }
                .buttonStyle(MenuQuietButtonStyle(shape: .rounded))
                .keyboardShortcut("q")
        }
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
                        .transition(FanlineMotion.arrival)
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
        // Hover stays instant while scanning the list; only a change of choice moves.
        .motion(FanlineMotion.enter, value: state)
        .help(title)
        .accessibilityAddTraits(state == .active ? .isSelected : [])
    }

    /// Keeps the running choice at full strength even while its action is unavailable.
    private struct RowStyle: ButtonStyle {
        let fill: Color
        let dimmed: Bool

        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            configuration.label
                .foregroundStyle(Color.white)
                .background {
                    shape.fill(fill).overlay { shape.fill(Color.white.opacity(configuration.isPressed ? 0.06 : 0)) }
                }
                .opacity(dimmed ? 0.42 : 1)
        }
    }

    private var fill: Color {
        if state == .active { return Color.white.opacity(0.17) }
        return hovered && available ? Color.white.opacity(0.08) : .clear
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
                .foregroundStyle(selected ? Color.black.opacity(0.82) : Color.white.opacity(isEnabled ? 0.94 : 0.4))
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background {
                    shape.fill(Color.white.opacity(selected ? 0.94 : hovered && isEnabled ? 0.18 : 0.10))
                        .overlay { shape.fill(Color.black.opacity(configuration.isPressed ? 0.12 : 0)) }
                }
                .overlay { shape.strokeBorder(Color.white.opacity(selected ? 0 : 0.10), lineWidth: 1 / displayScale) }
                .contentShape(shape)
                .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1)
                .onHover { hovered = $0 }
                .motion(FanlineMotion.feedback, value: hovered)
                .motion(FanlineMotion.feedback, value: configuration.isPressed)
                .motion(FanlineMotion.feedback, value: selected)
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
            let fill = Color.white.opacity(configuration.isPressed ? 0.24 : hovered ? 0.18 : shape == .circle ? 0.12 : 0)
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(hovered ? 1 : 0.78))
                .padding(.horizontal, shape == .circle ? 0 : 10)
                .frame(minHeight: 28)
                .background {
                    if shape == .circle { Circle().fill(fill) }
                    else { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill) }
                }
                .onHover { hovered = $0 }
                .motion(FanlineMotion.feedback, value: hovered)
                .motion(FanlineMotion.feedback, value: configuration.isPressed)
        }
    }
}
