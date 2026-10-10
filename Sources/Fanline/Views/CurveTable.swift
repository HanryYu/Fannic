import SwiftUI
import FanlineCore

struct CurveTable: View {
    @Bindable var store: AppStore
    @Bindable var draft: CurveTableDraft
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case temperature(UUID)
        case rpm(UUID)
        case newTemperature
        case newRPM
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(L10n.tr("Temperature (%@)", draft.temperatureUnit.symbol as NSString))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(L10n.tr("Fan speed (RPM)"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 64)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(height: 32)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Array(draft.rows.enumerated()), id: \.element.id) { index, row in
                            pointRow(row, index: index)
                        }
                        if let newPoint = draft.newPoint {
                            addRow(newPoint)
                                .id("curve-table-new-point")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .onChange(of: draft.newPoint?.id) { _, newID in
                    guard newID != nil else { return }
                    focusedField = .newTemperature
                    withAnimation { proxy.scrollTo("curve-table-new-point", anchor: .bottom) }
                }
            }

            if let summaryError = draft.summaryError {
                Text(summaryError)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
            }

            HStack {
                Spacer(minLength: 0)
                if draft.newPoint == nil {
                    Button {
                    guard draft.commit(in: store) else { return }
                    draft.beginAdding()
                    focusedField = .newTemperature
                    } label: {
                        Label(L10n.tr("Add point"), systemImage: "plus")
                    }
                    .disabled(store.profile.points.count >= 12)
                }
            }
            .buttonStyle(FanlineControlStyle())
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { draft.synchronize(with: store) }
        .onChange(of: store.selectedProfileID) { _, _ in draft.synchronize(with: store) }
        .onChange(of: store.preferences.temperatureUnit) { _, _ in draft.temperatureUnitChanged(in: store) }
        .onChange(of: focusedField) { previous, next in
            guard let previous else { return }
            switch previous {
            case .temperature, .rpm:
                // Add already committed existing rows. Do not discard the new
                // blank row when focus moves into its first input.
                if next != .newTemperature && next != .newRPM { _ = draft.commit(in: store) }
            case .newTemperature, .newRPM:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ProfileEditCommit.notification)) { notification in
            guard let source = notification.object as? AppStore, source === store else { return }
            if !draft.commit(in: store) { ProfileEditCommit.reject(notification) }
        }
    }

    private func pointRow(_ row: CurveTableRowDraft, index: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            valueInput(
                label: L10n.tr("Temperature (%@)", draft.temperatureUnit.symbol as NSString),
                text: Binding(
                    get: { draft.row(id: row.id)?.temperatureText ?? row.temperatureText },
                    set: { draft.setTemperature($0, for: row.id) }
                ),
                unit: draft.temperatureUnit.symbol,
                error: row.temperatureError,
                field: .temperature(row.id)
            )
            valueInput(
                label: L10n.tr("Fan speed (RPM)"),
                text: Binding(
                    get: { draft.row(id: row.id)?.rpmText ?? row.rpmText },
                    set: { draft.setRPM($0, for: row.id) }
                ),
                unit: L10n.tr("RPM"),
                error: row.rpmError,
                field: .rpm(row.id)
            )
            Button(role: .destructive) {
                focusedField = nil
                _ = draft.removePoint(id: row.id, in: store)
            } label: {
                Image(systemName: "trash")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L10n.tr("Remove point"))
            .accessibilityLabel(L10n.tr("Remove point"))
            .disabled(store.profile.points.count <= 2)
            .frame(width: 64, height: 28)
            .padding(.top, 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("Point %d", index + 1))
    }

    private func addRow(_ point: CurveTableNewPointDraft) -> some View {
        HStack(alignment: .top, spacing: 12) {
            valueInput(
                label: L10n.tr("Temperature (%@)", draft.temperatureUnit.symbol as NSString),
                text: Binding(
                    get: { draft.newPoint?.temperatureText ?? point.temperatureText },
                    set: { draft.setNewTemperature($0) }
                ),
                unit: draft.temperatureUnit.symbol,
                error: point.temperatureError,
                field: .newTemperature
            )
            valueInput(
                label: L10n.tr("Fan speed (RPM)"),
                text: Binding(
                    get: { draft.newPoint?.rpmText ?? point.rpmText },
                    set: { draft.setNewRPM($0) }
                ),
                unit: L10n.tr("RPM"),
                error: point.rpmError,
                field: .newRPM
            )
            HStack(spacing: 6) {
                Button {
                    guard draft.commit(in: store, discardEmptyNewPoint: false) else { return }
                    focusedField = nil
                } label: {
                    Image(systemName: "checkmark").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Confirm"))
                .accessibilityLabel(L10n.tr("Confirm"))
                .frame(width: 28, height: 28)

                Button {
                    draft.cancelAdding()
                    focusedField = nil
                } label: {
                    Image(systemName: "xmark").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Cancel"))
                .accessibilityLabel(L10n.tr("Cancel"))
                .frame(width: 28, height: 28)
            }
            .foregroundStyle(.secondary)
            .frame(width: 64, height: 28)
            .padding(.top, 1)
        }
        .padding(.vertical, 5)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
    }

    private func valueInput(
        label: String,
        text: Binding<String>,
        unit: String,
        error: String?,
        field: Field
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                TextField(label, text: text)
                    .focused($focusedField, equals: field)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .onSubmit { _ = draft.commit(in: store, discardEmptyNewPoint: field != .newTemperature && field != .newRPM) }
                    .accessibilityLabel(label)
                Text(unit)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.primary.opacity(focusedField == field ? 0.42 : 0.12),
                                  lineWidth: focusedField == field ? 1.5 : 0.5)
                    .allowsHitTesting(false)
            }
            if let error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(error)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
