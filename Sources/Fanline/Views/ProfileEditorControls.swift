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
                    .foregroundStyle(.secondary)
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

/// Live readings and the control actions share one strip along the window's base.
struct ControlDeck: View {
    @Bindable var store: AppStore
    @State private var showTemporarySpeed = false

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 9) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.controlTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    statusDetail
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .frame(width: MainWindowLayout.sidebarWidth, alignment: .leading)
            .help(store.controlTitle)
            Divider().frame(height: 32)
            // Narrow windows drop trailing fans before the actions lose room.
            ViewThatFits(in: .horizontal) {
                let fans = Array((store.snapshot?.fans ?? []).prefix(4))
                ForEach((0...fans.count).reversed(), id: \.self) { count in
                    readouts(fans: Array(fans.prefix(count)))
                }
            }
            .padding(.leading, 20)
            Spacer(minLength: 12)
            HStack(spacing: 8) { actions }
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
                .padding(.trailing, 22)
        }
        .frame(height: 64)
        .sheet(isPresented: $showTemporarySpeed) { TemporaryControlView(store: store) }
    }

    private func readouts(fans: [FanReading]) -> some View {
        HStack(spacing: 20) {
            let unit = store.preferences.temperatureUnit
            DeckReadout(
                title: L10n.tr("Temperature"),
                value: store.snapshot?.temperature.map { String(format: "%.0f", unit.display($0)) } ?? FanlineReading.missing,
                unit: unit.symbol,
                fraction: store.snapshot?.temperature.flatMap { FanlineReading.fraction($0, in: FanlineReading.temperatureRange) },
                tint: FanlineReading.temperatureTint(store.snapshot?.temperature)
            )
            .help((store.snapshot?.temperatureSource).map { L10n.tr($0) } ?? L10n.tr("Detecting built-in thermal sensors…"))
            ForEach(fans, id: \.id) { fan in
                DeckReadout(
                    title: FanlineReading.name(of: fan),
                    value: FanlineReading.rpm(fan.actualRPM),
                    unit: L10n.tr("RPM"),
                    fraction: FanlineReading.fraction(of: fan)
                )
                .help(L10n.tr("%@–%@ RPM", FanlineReading.rpm(fan.minRPM) as NSString, FanlineReading.rpm(fan.maxRPM) as NSString))
            }
        }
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
        } else {
            if store.helperConnected {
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
            if store.draftDiffers && store.activeProfile?.id == store.selectedProfileID {
                Button(L10n.tr("Apply changes")) {
                    guard ProfileEditCommit.send(for: store) else { return }
                    store.requestProfileActivation(store.selectedProfileID)
                }
                .buttonStyle(FanlineControlStyle(prominent: true))
                .disabled(store.isBusy || store.isRecoveringControl)
            }
        }
    }

    private var statusColor: Color {
        if store.snapshot == nil { return store.hardwareError == nil ? .secondary : .orange }
        return .green
    }

    @ViewBuilder private var statusDetail: some View {
        if let status = store.profileActivationStatus {
            Text(status)
        } else if store.isPreparingControl {
            Text(L10n.tr("Preparing fan control…"))
        } else if store.isRecoveringControl {
            Text(L10n.tr("Restoring System Automatic…"))
        } else if store.draftDiffers {
            Text(L10n.tr("Unapplied changes")).help(L10n.tr("Saved changes haven’t been applied."))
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

private struct DeckReadout: View {
    let title: String
    let value: String
    let unit: String
    let fraction: Double?
    var tint: Color = .accentColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(FanlineType.numeral(15))
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: value)
                Text(unit)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            LevelBar(fraction: fraction, tint: tint)
        }
        .lineLimit(1)
        .frame(minWidth: 76, alignment: .leading)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(value) \(unit)")
    }
}
