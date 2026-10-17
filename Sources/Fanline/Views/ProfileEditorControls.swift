import SwiftUI
import FanlineCore
import FanlineHardware

@MainActor enum ProfileEditCommit {
    private final class Request { var accepted = true }
    static let notification = Notification.Name("FanlineProfileEditCommit")

    @discardableResult static func send(for store: AppStore) -> Bool {
        let request = Request()
        NotificationCenter.default.post(name: notification, object: store, userInfo: ["request": request])
        return request.accepted
    }

    static func reject(_ notification: Notification) {
        (notification.userInfo?["request"] as? Request)?.accepted = false
    }
}

struct ProfileEditorHeader<Accessory: View>: View {
    @Bindable var store: AppStore
    @ViewBuilder let accessory: Accessory
    @State private var name = ""
    @State private var nameDirty = false
    @State private var editingProfileID: UUID?
    @State private var confirmDelete = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                TextField(L10n.tr("Profile name"), text: Binding(
                    get: { name },
                    set: { name = $0; nameDirty = true }
                ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .semibold))
                    .focused($nameFocused)
                    .onSubmit { commitName() }
                    .accessibilityLabel(L10n.tr("Profile name"))
                Text(L10n.tr("Temperature curve · %d points", store.profile.points.count))
                    .font(.system(size: 11))
                    .foregroundStyle(Ink.secondary)
            }
            Spacer(minLength: 0)
            accessory
            Menu {
                Button(L10n.tr("Duplicate profile")) { guard ProfileEditCommit.send(for: store) else { return }; store.createProfile(duplicating: true) }
                Button(L10n.tr("Import profiles…")) { guard ProfileEditCommit.send(for: store) else { return }; store.importProfiles() }
                Button(L10n.tr("Export profiles…")) { guard ProfileEditCommit.send(for: store) else { return }; store.exportProfiles() }
                Divider()
                Button(L10n.tr("Delete profile…"), role: .destructive) {
                    guard ProfileEditCommit.send(for: store) else { return }
                    commitName()
                    confirmDelete = true
                }
                .disabled(store.profiles.count == 1 || store.activeProfile?.id == store.selectedProfileID || store.isPreparingControl)
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L10n.tr("Profile actions"))
        }
        .onAppear { loadName() }
        .onChange(of: store.profile.id) { _, _ in
            commitName()
            nameFocused = false
            loadName()
        }
        .onChange(of: store.profile.name) { _, newName in
            if !nameFocused {
                name = newName
                nameDirty = false
            }
        }
        .onChange(of: nameFocused) { wasFocused, isFocused in
            if wasFocused && !isFocused { commitName() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ProfileEditCommit.notification)) { notification in
            guard let source = notification.object as? AppStore, source === store else { return }
            commitName()
            nameFocused = false
        }
        .alert(L10n.tr("Delete %@?", store.profile.name as NSString), isPresented: $confirmDelete) {
            Button(L10n.tr("Cancel"), role: .cancel) {}
            Button(L10n.tr("Delete"), role: .destructive) { store.deleteProfile() }
        } message: { Text(L10n.tr("This removes the saved curve from your library.")) }
    }

    private func loadName() {
        editingProfileID = store.selectedProfileID
        name = store.profile.name
        nameDirty = false
    }

    private func commitName() {
        guard nameDirty else { return }
        defer { nameDirty = false }
        guard let editingProfileID,
              var profile = store.profiles.first(where: { $0.id == editingProfileID }) else { return }
        guard name != profile.name else { return }
        if editingProfileID == store.selectedProfileID {
            store.rename(name)
        } else {
            profile.name = name
            store.replaceProfile(profile)
        }
        name = store.profiles.first(where: { $0.id == editingProfileID })?.name ?? name
    }
}

/// Live readings and the fan-wide actions as a row of cards beneath the editor.
struct ControlDeck: View {
    @Bindable var store: AppStore
    @State private var showTemporarySpeed = false

    private enum Layout {
        static let height: CGFloat = 108
        static let spacing: CGFloat = 10
        static let temperatureMinWidth: CGFloat = 164
        static let fanWidth: CGFloat = 128
        static let controlWidth: CGFloat = 256
        static let maximumFans = 4
    }

    var body: some View {
        GeometryReader { geometry in
            let fans = visibleFans(in: geometry.size.width)
            HStack(spacing: Layout.spacing) {
                // The readings take the spare width, where their trends can use it.
                TemperatureTile(store: store)
                if let fan = fans.first, store.snapshot?.fans.count == 1 {
                    FanTile(fan: fan, history: store.history, fillsHeight: true)
                } else {
                    ForEach(fans, id: \.id) { fan in
                        FanTile(fan: fan, fillsHeight: true)
                            .frame(width: Layout.fanWidth)
                    }
                }
                controlTile
                    .frame(width: Layout.controlWidth)
            }
        }
        .frame(height: Layout.height)
        .sheet(isPresented: $showTemporarySpeed) {
            TemporaryControlView(store: store).fanlineAtmosphereOverlay()
        }
    }

    /// Narrow windows drop trailing fans before the actions lose room.
    private func visibleFans(in width: CGFloat) -> [FanReading] {
        let fans = store.snapshot?.fans ?? []
        let room = width - Layout.temperatureMinWidth - Layout.spacing - Layout.controlWidth
        let count = Int((room / (Layout.fanWidth + Layout.spacing)).rounded(.down))
        return Array(fans.prefix(max(0, min(Layout.maximumFans, count))))
    }

    private var controlTile: some View {
        VStack(alignment: .leading, spacing: 0) {
            TileHeader(title: L10n.tr("Fan control"), systemImage: "slider.horizontal.3")
            HStack(spacing: 7) {
                Circle().fill(statusColor).frame(width: 6, height: 6)
                Text(store.controlTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.top, 7)
            .help(store.controlTitle)
            statusDetail
                .font(.system(size: 11))
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .padding(.leading, 13)
                .padding(.top, 1)
            Spacer(minLength: 6)
            HStack(spacing: 8) { actions }
                .lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .fanlineTile()
    }

    @ViewBuilder private var actions: some View {
        if store.pendingProfileID != nil || store.isPreparingControl {
            if store.pendingProfileID != nil && store.serviceManager.status == .requiresApproval {
                Button(L10n.tr("Open System Settings…")) { store.serviceManager.openApprovalSettings() }
                    .buttonStyle(FanlineControlStyle())
                    .disabled(store.serviceManager.isUpdating)
                    .help(L10n.tr("Finish the first-time macOS approval; the selected profile will activate automatically"))
            }
            Button(L10n.tr("Cancel")) {
                if store.pendingProfileID != nil { store.cancelProfileActivation() }
                else { Task { await store.restoreAutomatic() } }
            }
            .buttonStyle(FanlineControlStyle())
            .help(L10n.tr("Cancel activation and restore System Automatic if control is preparing"))
        } else if store.helperConnected {
            Button(L10n.tr("System Automatic")) {
                ProfileEditCommit.send(for: store)
                Task { await store.restoreAutomatic() }
            }
            .buttonStyle(FanlineControlStyle())
            .disabled(store.isBusy)
            if !store.isRecoveringControl {
                Button(L10n.tr("Fixed RPM…")) {
                    guard ProfileEditCommit.send(for: store) else { return }
                    showTemporarySpeed = true
                }
                .buttonStyle(FanlineControlStyle())
                .disabled(!store.canApply)
                .help(L10n.tr("Set a temporary fixed speed and choose when automatic control resumes"))
            }
        }
    }

    private var statusColor: Color {
        if store.snapshot == nil { return store.hardwareError == nil ? Ink.tertiary : .orange }
        return Ink.live
    }

    @ViewBuilder private var statusDetail: some View {
        if let status = store.profileActivationStatus {
            Text(status)
        } else if store.isPreparingControl {
            Text(L10n.tr("Preparing fan control…"))
        } else if store.isRecoveringControl {
            Text(L10n.tr("Restoring System Automatic…"))
        } else if store.overrideRPM != nil {
            if let until = store.overrideUntil { Text(until, style: .timer).monospacedDigit() }
            else { Text(L10n.tr("Until stopped")) }
        } else if store.snapshot == nil {
            Text(store.hardwareError == nil ? L10n.tr("Connecting…") : L10n.tr("Retrying…"))
        } else if store.activeProfile != nil {
            Text(L10n.tr("Curve active"))
        } else {
            Text(store.systemAutomaticActive ? L10n.tr("Managed by macOS") : L10n.tr("Monitoring"))
        }
    }
}

/// The current temperature with its recent trend and range.
private struct TemperatureTile: View {
    @Bindable var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrub: SparklinePoint?
    @State private var showHardware = false

    var body: some View {
        let unit = store.preferences.temperatureUnit
        let temperature = FanlineReading.degrees(store.snapshot?.temperature, in: unit)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                TileHeader(title: L10n.tr("Temperature"), systemImage: "thermometer.medium")
                Spacer(minLength: 0)
                Button { showHardware.toggle() } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 18, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Ink.secondary)
                .help(L10n.tr("Temperature source and supported fan speeds"))
                .accessibilityLabel(L10n.tr("Sensor & limits"))
                .popover(isPresented: $showHardware, arrowEdge: .top) { hardwareDetails }
            }
            HStack(alignment: .center, spacing: 10) {
                Text(temperature)
                    .font(FanlineType.display(34))
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: temperature)
                    .fixedSize()
                Sparkline(points: FanlineReading.temperatureSeries(store.history), window: AppStore.historyWindow, scrub: $scrub)
                    .frame(height: 34)
            }
            .frame(maxHeight: .infinity)
            Text(scrub.map { FanlineReading.stamped(FanlineReading.degrees($0.value, in: unit), at: $0.time,
                                                    locale: store.preferences.language.locale) }
                 ?? FanlineReading.highLow(store.history, in: unit) ?? FanlineReading.missing)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(scrub == nil ? Ink.tertiary : Ink.secondary)
        }
        .lineLimit(1)
        .padding(11)
        .frame(minWidth: 164, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .fanlineTile()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("Temperature"))
        .accessibilityValue(temperature)
    }

    private var hardwareDetails: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L10n.tr("Temperature source"), systemImage: "thermometer.medium")
                .font(.system(size: 13, weight: .semibold))
            Text((store.snapshot?.temperatureSource).map { L10n.tr($0) } ?? L10n.tr("Detecting built-in thermal sensors…"))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let fans = store.snapshot?.fans, !fans.isEmpty {
                Divider()
                Text(L10n.tr("Hardware limits")).fontWeight(.semibold)
                ForEach(fans, id: \.id) { fan in
                    HStack {
                        Text(FanlineReading.name(of: fan))
                        Spacer()
                        Text(L10n.tr("%@–%@ RPM", Int(fan.minRPM).formatted() as NSString, Int(fan.maxRPM).formatted() as NSString))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.system(size: 12))
        .padding(20)
        .frame(width: 330)
        .fanlineAtmosphereOverlay()
    }
}
