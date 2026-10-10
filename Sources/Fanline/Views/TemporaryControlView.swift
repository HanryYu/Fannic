import SwiftUI
import FanlineCore

/// Edits an existing temporary override; no command is sent until Apply is pressed.
struct TemporaryControlView: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var rpmText = ""
    @State private var duration = 900.0
    @State private var applying = false
    @State private var failure: String?

    private var limits: ClosedRange<Double>? { TemporarySpeedInput.limits(for: store.snapshot?.fans ?? []) }
    private var enteredRPM: Double? { TemporarySpeedInput.value(rpmText) }
    private var validRPM: Double? { TemporarySpeedInput.validatedRPM(rpmText, limits: limits) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.tr("Temporary fixed speed")).font(.system(size: 20, weight: .semibold))
                Text(L10n.tr("Set a steady speed for all fans. This does not change your saved curves."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L10n.tr("Fan speed")).fontWeight(.medium)
                    Spacer()
                    TextField(L10n.tr("RPM"), text: $rpmText)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 90)
                        .accessibilityLabel(L10n.tr("Fixed fan speed"))
                    Text(L10n.tr("RPM")).foregroundStyle(.secondary)
                }
                if let limits {
                    Slider(value: Binding(
                        get: { min(limits.upperBound, max(limits.lowerBound, enteredRPM ?? limits.lowerBound)) },
                        set: { rpmText = String(Int($0.rounded())) }
                    ), in: limits)
                    .accessibilityLabel(L10n.tr("Fixed fan speed"))
                    HStack {
                        Text(L10n.tr("%@ RPM", Int(limits.lowerBound).formatted() as NSString))
                        Spacer()
                        Text(L10n.tr("%@ RPM", Int(limits.upperBound).formatted() as NSString))
                    }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Text(validRPM == nil
                         ? L10n.tr("Enter a whole-number RPM within the hardware limits.")
                         : L10n.tr("Range supported by every connected fan."))
                        .font(.caption)
                        .foregroundStyle(validRPM == nil ? Color.red : Color.secondary)
                } else {
                    Text(L10n.tr("A supported fan speed range is unavailable."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Picker(L10n.tr("Restore automatic after"), selection: $duration) {
                    Text(L10n.tr("5 minutes")).tag(300.0)
                    Text(L10n.tr("15 minutes")).tag(900.0)
                    Text(L10n.tr("30 minutes")).tag(1800.0)
                    Text(L10n.tr("1 hour")).tag(3600.0)
                    Text(L10n.tr("Until stopped")).tag(0.0)
                }
                Text(duration == 0
                     ? L10n.tr("Runs until you restore System Automatic or a safety recovery occurs.")
                     : L10n.tr("The timer starts when fan control is confirmed, then restores System Automatic."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
            .padding(16)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            .disabled(applying)
            if let failure {
                Label(failure, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !store.canApply && !applying {
                Text(store.hardwareError ?? L10n.tr("Fan control is not ready. Check the connection in Control settings."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(L10n.tr("Cancel")) { dismiss() }
                    .buttonStyle(FanlineControlStyle())
                    .keyboardShortcut(.cancelAction)
                    .disabled(applying)
                Spacer()
                if applying { ProgressView().controlSize(.small) }
                Button(L10n.tr("Apply fixed speed")) { apply() }
                    .buttonStyle(FanlineControlStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(applying || !store.canApply || validRPM == nil)
            }
        }
        .padding(24)
        .frame(width: 470)
        .interactiveDismissDisabled(applying)
        .onAppear {
            duration = store.preferences.defaultDuration
            if let limits {
                let current = store.overrideRPM ?? store.snapshot?.fans.map(\.actualRPM).max() ?? limits.lowerBound
                rpmText = String(Int(min(limits.upperBound, max(limits.lowerBound, current.isFinite ? current : limits.lowerBound)).rounded()))
            }
        }
    }

    private func apply() {
        guard !applying, store.canApply, let rpm = validRPM else { return }
        applying = true
        failure = nil
        Task {
            // Keep an error in this sheet instead of raising a second window alert.
            store.error = nil
            await store.setOverride(rpm: rpm, duration: duration == 0 ? nil : duration)
            applying = false
            if let error = store.error {
                failure = error
                store.error = nil
            } else if store.isPreparingControl || store.overrideRPM != nil {
                dismiss()
            } else {
                failure = L10n.tr("The service did not confirm the requested speed. Check the connection and try again.")
            }
        }
    }
}
