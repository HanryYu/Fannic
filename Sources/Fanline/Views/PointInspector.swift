import SwiftUI
import FanlineCore

enum ProfileEditCommit {
    static let notification = Notification.Name("FanlineProfileEditCommit")

    static func send(for store: AppStore) {
        NotificationCenter.default.post(name: notification, object: store)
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
                TextField("Profile name", text: Binding(
                    get: { name },
                    set: { name = $0; nameDirty = true }
                ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .semibold))
                    .focused($nameFocused)
                    .onSubmit { commitName() }
                    .accessibilityLabel("Profile name")
                Text("Temperature curve · \(store.profile.points.count) points")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Menu {
                Button("Duplicate profile") { ProfileEditCommit.send(for: store); store.createProfile(duplicating: true) }
                Button("Import profiles…") { ProfileEditCommit.send(for: store); store.importProfiles() }
                Button("Export profiles…") { ProfileEditCommit.send(for: store); store.exportProfiles() }
                Divider()
                Button("Delete profile…", role: .destructive) {
                    commitName()
                    confirmDelete = true
                }
                .disabled(store.profiles.count == 1 || store.activeProfile?.id == store.selectedProfileID || store.isPreparingControl)
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Profile actions")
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
        .alert("Delete \(store.profile.name)?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { store.deleteProfile() }
        } message: { Text("This removes the saved curve from your library.") }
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

struct PointInspector: View {
    @Bindable var store: AppStore
    @State private var editingProfileID: UUID?
    @State private var editingPointID: UUID?
    @State private var editingUnit: TemperatureUnit = .celsius
    @State private var temperatureText = ""
    @State private var rpmText = ""
    @State private var temperatureDirty = false
    @State private var rpmDirty = false
    @FocusState private var focusedField: InputField?

    private enum InputField: Hashable { case temperature, speed }

    var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Selected point")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Picker("Selected point", selection: Binding(
                    get: { store.selectedPointID ?? store.profile.points.first?.id ?? UUID() },
                    set: { selectPoint($0) }
                )) {
                    ForEach(Array(store.profile.points.enumerated()), id: \.element.id) { index, point in
                        Text("Point \(index + 1)").tag(point.id)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 122, height: 28, alignment: .leading)
            }
            Divider().frame(height: 39)
            numberInput("Temperature", text: Binding(
                get: { temperatureText },
                set: { temperatureText = $0; temperatureDirty = true }
            ), unit: store.preferences.temperatureUnit.symbol, field: .temperature, step: 1)
            numberInput("Fan speed", text: Binding(
                get: { rpmText },
                set: { rpmText = $0; rpmDirty = true }
            ), unit: "RPM", field: .speed, step: 50)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button { commitCurrent(); focusedField = nil; store.addPoint(); loadSelection() } label: { Label("Add", systemImage: "plus").labelStyle(.titleAndIcon) }
                    .disabled(store.profile.points.count >= 12)
                    .help("Add a point in the widest temperature interval")
                    .accessibilityLabel("Add point")
                Button { commitCurrent(); focusedField = nil; store.removePoint(); loadSelection() } label: { Image(systemName: "minus").frame(width: 12) }
                    .disabled(store.profile.points.count <= 2 || store.selectedPoint == nil)
                    .help("Remove the selected point")
                    .accessibilityLabel("Remove selected point")
            }
            .buttonStyle(FanlineControlStyle())
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(height: 80)
        .onAppear { loadSelection() }
        .onChange(of: store.selectedProfileID) { _, _ in
            focusedField = nil
            loadSelection()
        }
        .onChange(of: store.selectedPointID) { _, newID in
            guard editingProfileID != store.selectedProfileID || editingPointID != newID else { return }
            if focusedField != nil { commitCurrent(preserving: newID) }
            focusedField = nil
            loadSelection()
        }
        .onChange(of: store.selectedPoint) { _, newPoint in
            if editingProfileID != store.selectedProfileID || (focusedField == nil && newPoint?.id == editingPointID) {
                loadSelection()
            }
        }
        .onChange(of: store.preferences.temperatureUnit) { _, _ in
            if focusedField != nil { commitCurrent() }
            loadSelection()
        }
        .onChange(of: focusedField) { previous, next in
            if previous != nil && previous != next {
                commitCurrent()
                if next == nil { loadSelection() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ProfileEditCommit.notification)) { notification in
            guard let source = notification.object as? AppStore, source === store else { return }
            commitCurrent()
            focusedField = nil
        }
    }

    private func numberInput(_ title: String, text: Binding<String>, unit: String, field: InputField, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField(title, text: text)
                    .focused($focusedField, equals: field)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .onSubmit { commitCurrent() }
                    .accessibilityLabel(title)
                Text(unit)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Stepper(title, onIncrement: { adjust(field, by: step) }, onDecrement: { adjust(field, by: -step) })
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
            }
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .frame(height: 28)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.primary.opacity(focusedField == field ? 0.42 : 0.12),
                                  lineWidth: focusedField == field ? 1.5 : 0.5)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: 170)
    }

    private func selectPoint(_ id: UUID) {
        commitCurrent(preserving: id)
        focusedField = nil
        store.selectedPointID = id
        loadSelection()
    }

    private func loadSelection() {
        editingProfileID = store.selectedProfileID
        temperatureDirty = false
        rpmDirty = false
        guard let point = store.selectedPoint else {
            editingPointID = nil
            return
        }
        editingPointID = point.id
        editingUnit = store.preferences.temperatureUnit
        temperatureText = String(format: "%.0f", store.preferences.temperatureUnit.display(point.temperature))
        rpmText = String(format: "%.0f", point.rpm)
    }

    private func commitCurrent(preserving targetID: UUID? = nil) {
        guard editingProfileID == store.selectedProfileID,
              let pointID = editingPointID,
              let point = store.profile.points.first(where: { $0.id == pointID }) else { return }
        guard temperatureDirty || rpmDirty else { return }
        guard let enteredTemperature = temperatureDirty ? numericValue(temperatureText) : point.temperature,
              let newRPM = rpmDirty ? numericValue(rpmText) : point.rpm else { loadSelection(); return }
        let newTemperature = temperatureDirty ? editingUnit.celsius(enteredTemperature) : point.temperature
        guard newTemperature.isFinite, newRPM.isFinite else { loadSelection(); return }
        if newTemperature != point.temperature || newRPM != point.rpm {
            store.movePoint(pointID, temperature: newTemperature, rpm: newRPM, save: true)
        }
        if let targetID { store.selectedPointID = targetID }
        if store.selectedPointID == pointID { loadSelection() }
    }

    private func adjust(_ field: InputField, by amount: Double) {
        switch field {
        case .temperature:
            let value = numericValue(temperatureText) ?? store.preferences.temperatureUnit.display(store.selectedPoint?.temperature ?? 0)
            temperatureText = String(format: "%.0f", value + amount)
            temperatureDirty = true
        case .speed:
            let value = numericValue(rpmText) ?? store.selectedPoint?.rpm ?? 0
            rpmText = String(format: "%.0f", value + amount)
            rpmDirty = true
        }
        commitCurrent()
    }

    private func numericValue(_ text: String) -> Double? {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.number(from: text)?.doubleValue ?? Double(text)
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
                    Button("Open System Settings…") { store.serviceManager.openApprovalSettings() }
                        .buttonStyle(FanlineControlStyle())
                        .disabled(store.serviceManager.isUpdating)
                        .help("Finish the first-time macOS approval; the selected profile will activate automatically")
                }
                Button("Cancel") {
                    if store.pendingProfileID != nil { store.cancelProfileActivation() }
                    else { Task { await store.restoreAutomatic() } }
                }
                    .buttonStyle(FanlineControlStyle())
                    .help("Cancel activation and restore System Automatic if control is preparing")
            } else {
                if store.helperConnected {
                    Button("System Automatic") {
                        ProfileEditCommit.send(for: store)
                        Task { await store.restoreAutomatic() }
                    }
                    .buttonStyle(FanlineControlStyle())
                    .disabled(store.isBusy)
                    if !store.isRecoveringControl {
                        Button("Fixed RPM…") {
                            ProfileEditCommit.send(for: store)
                            showTemporarySpeed = true
                        }
                        .buttonStyle(FanlineControlStyle())
                        .disabled(!store.canApply)
                        .help("Set a temporary fixed speed and choose when automatic control resumes")
                    }
                }
                if store.draftDiffers && store.activeProfile?.id == store.selectedProfileID {
                    Button("Apply changes") {
                        ProfileEditCommit.send(for: store)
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
        if store.isPreparingControl { return "Preparing fan control…" }
        if store.isRecoveringControl { return "Restoring System Automatic…" }
        if let issue = store.controlSetupIssue { return issue }
        if store.draftDiffers { return "Saved changes haven’t been applied." }
        if let active = store.activeProfile { return "\(active.name) active" }
        if store.overrideRPM != nil { return store.controlTitle }
        return "Select a profile to activate it"
    }
}
