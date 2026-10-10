import SwiftUI
import FanlineCore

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

struct ProfileEditorHeader: View {
    @Bindable var store: AppStore
    @State private var name = ""
    @State private var nameDirty = false
    @State private var editingProfileID: UUID?
    @State private var confirmDelete = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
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

struct ProfileControlBar: View {
    @Bindable var store: AppStore
    @State private var showTemporarySpeed = false

    var body: some View {
        HStack(spacing: 14) {
            Text(statusText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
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
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(height: 74)
        .sheet(isPresented: $showTemporarySpeed) { TemporaryControlView(store: store) }
    }

    private var statusText: String {
        if let status = store.profileActivationStatus { return status }
        if store.isPreparingControl { return L10n.tr("Preparing fan control…") }
        if store.isRecoveringControl { return L10n.tr("Restoring System Automatic…") }
        if let issue = store.controlSetupIssue { return issue }
        if store.draftDiffers { return L10n.tr("Saved changes haven’t been applied.") }
        if let active = store.activeProfile { return L10n.tr("%@ active", active.name as NSString) }
        if store.overrideRPM != nil { return store.controlTitle }
        return L10n.tr("Select a profile to activate it")
    }
}
