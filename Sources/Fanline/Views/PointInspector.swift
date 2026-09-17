import SwiftUI
import FanlineCore

struct PointInspector: View {
    @Bindable var store: AppStore
    @Environment(\.openSettings) private var openSettings
    @State private var name = ""
    @State private var confirmDelete = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
        ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 9) {
                Text("PROFILE").font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
                HStack {
                    TextField("Profile name", text: $name).textFieldStyle(.plain).font(.headline)
                        .focused($nameFocused)
                        .onSubmit { store.rename(name); name = store.profile.name }
                        .accessibilityLabel("Profile name")
                    Menu {
                        Button("Duplicate profile") { store.createProfile(duplicating: true) }
                        Button("Export profiles…") { store.exportProfiles() }
                        Divider()
                        Button("Delete profile…", role: .destructive) { confirmDelete = true }
                            .disabled(store.profiles.count == 1 || store.activeProfile?.id == store.selectedProfileID || store.isPreparingControl)
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize().help("Profile actions")
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 17) {
                Text("Selected point").font(.system(size: 16, weight: .semibold))
                if let point = store.selectedPoint {
                    PointInputs(store: store, point: point).id(point.id)
                } else { Text("Select a point on the curve.").foregroundStyle(.secondary) }
                HStack(spacing: 8) {
                    Button { store.addPoint() } label: { Label("Add", systemImage: "plus.circle.fill") }
                        .disabled(store.profile.points.count >= 12).help("Add a point in the widest temperature interval")
                    Button { store.removePoint() } label: { Label("Remove", systemImage: "minus.circle.fill") }
                        .disabled(store.profile.points.count <= 2 || store.selectedPoint == nil).help("Remove the selected point")
                }.controlSize(.regular)
            }
            Text("Drag points or use the arrow keys. Speed rises with temperature; each fan stays within its hardware limits.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
            if let fans = store.snapshot?.fans, !fans.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(fans, id: \.id) { fan in
                        Text("\(fan.name): \(Int(fan.minRPM).formatted())–\(Int(fan.maxRPM).formatted()) RPM")
                    }
                }.font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 7) {
                Label("Temperature source", systemImage: "thermometer.medium").font(.system(size: 11, weight: .medium))
                Text(store.snapshot?.temperatureSource ?? "Detecting built-in thermal sensors…")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(24)
        }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Button { Task { await store.applyProfile() } } label: {
                    HStack(spacing: 8) {
                        if store.isBusy || store.isPreparingControl || store.isRecoveringControl { ProgressView().controlSize(.small) }
                        else { Image(systemName: "play.fill") }
                        Text(store.isRecoveringControl ? "Restoring automatic…" : store.isPreparingControl ? "Preparing control…" : "Apply profile")
                    }.frame(maxWidth: .infinity).padding(.vertical, 6)
                }.buttonStyle(.borderedProminent).disabled(!store.canApply)
                if store.isPreparingControl {
                    Button("Cancel and restore automatic") { Task { await store.restoreAutomatic() } }
                        .buttonStyle(.link).font(.system(size: 11)).disabled(store.isBusy)
                }
                Text(store.draftDiffers ? "Saved changes have not been applied." : "Edits are saved. Apply when you're ready.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                if !store.helperConnected {
                    Button { store.settingsSection = .control; openSettings(); NSApp.activate(ignoringOtherApps: true) } label: {
                        Label("Set up fan control…", systemImage: "lock.shield")
                    }.buttonStyle(.link).font(.system(size: 12))
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }.frame(width: 278)
        .onAppear { name = store.profile.name }
        .onChange(of: store.profile.id) { _, _ in name = store.profile.name }
        .onChange(of: store.profile.name) { _, new in name = new }
        .onChange(of: nameFocused) { wasFocused, isFocused in
            if wasFocused && !isFocused { store.rename(name); name = store.profile.name }
        }
        .alert("Delete \(store.profile.name)?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { store.deleteProfile() }
        } message: { Text("This removes the saved curve from your library.") }
    }
}

private struct PointInputs: View {
    @Bindable var store: AppStore
    let point: CurvePoint
    @State private var temperature = 0.0
    @State private var rpm = 0.0
    @FocusState private var focusedField: String?
    var body: some View {
        VStack(spacing: 15) {
            inputRow("Temperature", value: $temperature, unit: store.preferences.temperatureUnit.symbol, step: 1) { commit() }
            inputRow("Fan speed", value: $rpm, unit: "RPM", step: 50) { commit() }
        }
        .onAppear { sync() }
        .onChange(of: point) { _, _ in sync() }
        .onChange(of: store.preferences.temperatureUnit) { _, _ in sync() }
        .onChange(of: focusedField) { previous, _ in if previous != nil { commit() } }
    }
    private func sync() { temperature = store.preferences.temperatureUnit.display(point.temperature); rpm = point.rpm }
    private func commit() {
        store.movePoint(point.id, temperature: store.preferences.temperatureUnit.celsius(temperature), rpm: rpm, save: true)
        sync()
    }
    private func inputRow(_ title: String, value: Binding<Double>, unit: String, step: Double, action: @escaping () -> Void) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 77, alignment: .leading)
                TextField(title, value: value, format: .number.precision(.fractionLength(0)))
                    .focused($focusedField, equals: title)
                    .textFieldStyle(.roundedBorder).onSubmit(action).accessibilityLabel(title)
                Stepper(title, onIncrement: { value.wrappedValue += step; action() }, onDecrement: { value.wrappedValue -= step; action() })
                    .labelsHidden().fixedSize()
                Text(unit).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 27, alignment: .leading)
        }
    }
}
