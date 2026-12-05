import Foundation
import SwiftUI
import FanlineCore

struct TemporarySpeedPresetsEditor: View {
    @Binding var configuredPresets: [Int]?
    let hardwareRange: ClosedRange<Double>?

    @State private var newPreset = ""
    @State private var rowDrafts: [Int: String] = [:]
    @State private var validationError: TemporarySpeedPresetModel.ValidationError?
    @FocusState private var focusedPreset: Int?

    private var values: [Int] {
        TemporarySpeedPresetModel.editorValues(
            configured: configuredPresets,
            hardwareRange: hardwareRange
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if values.isEmpty {
                Text(L10n.tr("No speed presets. Add one below."))
                    .font(.system(size: 11))
                    .foregroundStyle(Ink.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 6) {
                    ForEach(values, id: \.self) { rpm in
                        presetRow(rpm)
                    }
                }
            }

            HStack(spacing: 8) {
                field(L10n.tr("RPM"), text: $newPreset)
                    .frame(width: 120)
                    .onSubmit(addPreset)
                Button(L10n.tr("Add"), action: addPreset)
                    .buttonStyle(FanlineControlStyle())
                Spacer(minLength: 0)
            }
            .padding(.top, 2)

            if let validationError, let message = message(for: validationError) {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(Ink.warning)
            }

            Group {
                Text(L10n.tr("Customize the speeds available in the menu. Changes do not start fan control."))
                if let hardwareRange {
                    Text(L10n.tr(
                        "Current shared fan range: %@–%@ RPM.",
                        String(format: "%.0f", ceil(hardwareRange.lowerBound)) as NSString,
                        String(format: "%.0f", floor(hardwareRange.upperBound)) as NSString
                    ))
                } else {
                    Text(L10n.tr("Fan range is unavailable; presets will be checked when hardware readings are available."))
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Ink.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: synchronizeDrafts)
        .onChange(of: values) { _, _ in synchronizeDrafts() }
        .onChange(of: focusedPreset) { previous, current in
            guard let previous, previous != current else { return }
            commitEdit(of: previous)
        }
        .onDisappear(perform: commitPendingEdits)
    }

    private func presetRow(_ rpm: Int) -> some View {
        HStack(spacing: 6) {
            field(L10n.tr("RPM"), text: draft(for: rpm))
                .focused($focusedPreset, equals: rpm)
                .onSubmit { commitEdit(of: rpm) }
            Button(role: .destructive) { removePreset(rpm) } label: {
                Image(systemName: "trash")
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Ink.secondary)
            .accessibilityLabel(L10n.tr("Remove speed preset"))
        }
    }

    /// A value field with its unit inside the same surface, as in the curve table.
    private func field(_ label: String, text: Binding<String>) -> some View {
        HStack(spacing: 6) {
            TextField(label, text: text)
                .textFieldStyle(.plain)
                .labelsHidden()
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(label)
            Text(L10n.tr("RPM"))
                .font(.system(size: 10))
                .foregroundStyle(Ink.secondary)
                .fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Ink.hairline, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }

    private func draft(for rpm: Int) -> Binding<String> {
        Binding(
            get: { rowDrafts[rpm] ?? String(rpm) },
            set: { value in
                rowDrafts[rpm] = value
                validationError = nil
            }
        )
    }

    private func synchronizeDrafts() {
        var next = rowDrafts.filter { values.contains($0.key) }
        for rpm in values where next[rpm] == nil {
            next[rpm] = String(rpm)
        }
        rowDrafts = next
    }

    private func commitPendingEdits() {
        for rpm in values {
            commitEdit(of: rpm)
        }
    }

    private func addPreset() {
        do {
            let value = try TemporarySpeedPresetModel.validatedValue(
                newPreset,
                existingValues: values,
                hardwareRange: hardwareRange
            )
            configuredPresets = TemporarySpeedPresetModel.normalizedValues(values + [value])
            newPreset = ""
            validationError = nil
        } catch let error as TemporarySpeedPresetModel.ValidationError {
            validationError = error
        } catch {
            validationError = .invalidInteger
        }
    }

    private func commitEdit(of oldValue: Int) {
        guard values.contains(oldValue), let draft = rowDrafts[oldValue] else { return }
        do {
            let value = try TemporarySpeedPresetModel.validatedValue(
                draft,
                existingValues: values,
                excluding: oldValue,
                hardwareRange: hardwareRange
            )
            guard value != oldValue else {
                rowDrafts[oldValue] = String(oldValue)
                validationError = nil
                return
            }
            let updated = values.map { $0 == oldValue ? value : $0 }
            configuredPresets = TemporarySpeedPresetModel.normalizedValues(updated)
            rowDrafts.removeValue(forKey: oldValue)
            validationError = nil
        } catch let error as TemporarySpeedPresetModel.ValidationError {
            validationError = error
        } catch {
            validationError = .invalidInteger
        }
    }

    private func removePreset(_ rpm: Int) {
        configuredPresets = values.filter { $0 != rpm }
        rowDrafts.removeValue(forKey: rpm)
        validationError = nil
    }

    private func message(for error: TemporarySpeedPresetModel.ValidationError) -> String? {
        switch error {
        case .invalidInteger:
            L10n.tr("Enter a non-negative whole number of RPM.")
        case .duplicate:
            L10n.tr("That RPM is already in the list.")
        case .outsideHardwareRange:
            if let hardwareRange {
                L10n.tr(
                    "Enter an RPM within the shared fan range of %@–%@.",
                    String(format: "%.0f", ceil(hardwareRange.lowerBound)) as NSString,
                    String(format: "%.0f", floor(hardwareRange.upperBound)) as NSString
                )
            } else {
                L10n.tr("That RPM is outside the shared fan range.")
            }
        }
    }
}
