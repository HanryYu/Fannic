import Foundation
import FanlineHardware

/// The fixed-speed editor sends one target to every fan, so use their shared range.
enum TemporarySpeedInput {
    static func limits(for fans: [FanReading]) -> ClosedRange<Double>? {
        guard !fans.isEmpty,
              fans.allSatisfy({ $0.minRPM.isFinite && $0.maxRPM.isFinite }),
              let lower = fans.map(\.minRPM).max(),
              let upper = fans.map(\.maxRPM).min(), lower >= 0, upper > lower else { return nil }
        return lower...upper
    }

    static func value(_ text: String) -> Double? {
        guard let number = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)), number.isFinite else { return nil }
        return number
    }

    static func validatedRPM(_ text: String, limits: ClosedRange<Double>?) -> Double? {
        guard let limits, let number = value(text), limits.contains(number), number.rounded() == number else { return nil }
        return number
    }
}
