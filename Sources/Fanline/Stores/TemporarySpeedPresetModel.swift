import Foundation

/// Pure rules for the configurable fixed-speed menu entries.
enum TemporarySpeedPresetModel {
    /// Intermediate choices shown alongside the hardware's automatic range endpoints.
    static let defaultValues = [2_000, 3_000, 4_000, 5_000]
    private static let fallbackDisplayEndpoints = [1_200, 6_000]

    enum ValidationError: Error, Equatable {
        case invalidInteger
        case duplicate
        case outsideHardwareRange
    }

    /// Resolves the complete menu list. Legacy `nil` keeps automatic endpoints
    /// and built-in choices; an explicit array replaces the entire list. Without
    /// hardware readings, values remain visible while the menu can stay disabled.
    static func resolvedValues(configured: [Int]?, hardwareRange: ClosedRange<Double>?) -> [Int] {
        if let configured {
            let values = normalizedValues(configured)
            guard let hardwareRange else { return values }
            return values.filter { hardwareRange.contains(Double($0)) }
        }

        guard let hardwareRange,
              hardwareRange.lowerBound.isFinite,
              hardwareRange.upperBound.isFinite,
              hardwareRange.lowerBound >= 0,
              hardwareRange.upperBound > hardwareRange.lowerBound else {
            return normalizedValues(fallbackDisplayEndpoints + defaultValues)
        }

        var values = defaultValues.filter { hardwareRange.contains(Double($0)) }
        if let lower = integerRPM(ceil(hardwareRange.lowerBound)), hardwareRange.contains(Double(lower)) {
            values.append(lower)
        }
        if let upper = integerRPM(floor(hardwareRange.upperBound)), hardwareRange.contains(Double(upper)) {
            values.append(upper)
        }
        return normalizedValues(values)
    }

    /// Settings uses the same legacy expansion, but keeps custom values that
    /// are outside today's hardware range visible for repair or removal.
    static func editorValues(configured: [Int]?, hardwareRange: ClosedRange<Double>?) -> [Int] {
        if let configured { return normalizedValues(configured) }
        return resolvedValues(configured: nil, hardwareRange: hardwareRange)
    }

    /// Keeps stored values safe and stable without guessing a hardware maximum.
    static func normalizedValues(_ values: [Int]) -> [Int] {
        Array(Set(values.filter { $0 >= 0 })).sorted()
    }

    /// Accepts whole non-negative RPM values, rejects duplicates, and checks the
    /// common fan range whenever a valid hardware range is available.
    static func validatedValue(
        _ text: String,
        existingValues: [Int],
        excluding valueToReplace: Int? = nil,
        hardwareRange: ClosedRange<Double>? = nil
    ) throws -> Int {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(input), value >= 0 else {
            throw ValidationError.invalidInteger
        }
        guard !existingValues.contains(where: { $0 == value && $0 != valueToReplace }) else {
            throw ValidationError.duplicate
        }
        if let hardwareRange, !hardwareRange.contains(Double(value)) {
            throw ValidationError.outsideHardwareRange
        }
        return value
    }

    private static func integerRPM(_ value: Double) -> Int? {
        guard value.isFinite, value >= 0 else { return nil }
        return Int(exactly: value)
    }
}
