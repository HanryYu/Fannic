import Foundation

/// A point on a fan speed curve.
///
/// `temperature` is expressed in degrees Celsius and `rpm` is the requested
/// fan speed.  The model intentionally contains no hardware-specific units or
/// assumptions beyond the public range checked by `FanProfile.validated()`.
public struct CurvePoint: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var temperature: Double
    public var rpm: Double

    public init(id: UUID = UUID(), temperature: Double, rpm: Double) {
        self.id = id
        self.temperature = temperature
        self.rpm = rpm
    }
}

/// A named, validated set of fan curve points.
public struct FanProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var points: [CurvePoint]

    public init(id: UUID = UUID(), name: String, points: [CurvePoint]) {
        self.id = id
        self.name = name
        self.points = points
    }

    /// Profiles shipped with the app.  They are all valid under the same
    /// validation rules as user-created profiles.
    public static let presets: [FanProfile] = [
        FanProfile(
            name: "Balanced",
            points: [
                CurvePoint(temperature: 35, rpm: 1_500),
                CurvePoint(temperature: 50, rpm: 2_000),
                CurvePoint(temperature: 70, rpm: 3_200),
                CurvePoint(temperature: 82, rpm: 4_400),
                CurvePoint(temperature: 95, rpm: 6_000)
            ]
        ),
        FanProfile(
            name: "Quiet",
            points: [
                CurvePoint(temperature: 35, rpm: 1_200),
                CurvePoint(temperature: 55, rpm: 1_500),
                CurvePoint(temperature: 70, rpm: 2_600),
                CurvePoint(temperature: 82, rpm: 4_200),
                CurvePoint(temperature: 95, rpm: 6_000)
            ]
        ),
        FanProfile(
            name: "Cooling",
            points: [
                CurvePoint(temperature: 30, rpm: 1_800),
                CurvePoint(temperature: 45, rpm: 2_500),
                CurvePoint(temperature: 60, rpm: 3_500),
                CurvePoint(temperature: 75, rpm: 4_800),
                CurvePoint(temperature: 90, rpm: 6_000)
            ]
        )
    ]

    /// Errors produced when a profile cannot safely be used by a controller.
    public enum ValidationError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
        case pointCountOutOfRange(actual: Int)
        case nameEmpty
        case nameTooLong(actual: Int, maximum: Int)
        case duplicatePointID(index: Int, firstIndex: Int, id: UUID)
        case nonFinitePoint(index: Int)
        case temperatureOutOfRange(index: Int, value: Double)
        case temperatureNotStrictlyIncreasing(index: Int, previous: Double, value: Double)
        case rpmOutOfRange(index: Int, value: Double)
        case rpmDecreases(index: Int, previous: Double, value: Double)

        public var description: String {
            switch self {
            case let .pointCountOutOfRange(actual):
                return "Profile requires 2...12 points; received \(actual)."
            case .nameEmpty:
                return "Profile name must not be empty."
            case let .nameTooLong(actual, maximum):
                return "Profile name must be at most \(maximum) characters; received \(actual)."
            case let .duplicatePointID(index, firstIndex, id):
                return "Point \(index) reuses the identifier from point \(firstIndex) (\(id.uuidString))."
            case let .nonFinitePoint(index):
                return "Point \(index) contains a non-finite value."
            case let .temperatureOutOfRange(index, value):
                return "Point \(index) temperature \(value) is outside 20...110°C."
            case let .temperatureNotStrictlyIncreasing(index, previous, value):
                return "Point \(index) temperature \(value) must be greater than previous temperature \(previous)."
            case let .rpmOutOfRange(index, value):
                return "Point \(index) RPM \(value) is outside 0...10000."
            case let .rpmDecreases(index, previous, value):
                return "Point \(index) RPM \(value) must not be lower than previous RPM \(previous)."
            }
        }

        public var errorDescription: String? {
            switch self {
            case let .pointCountOutOfRange(actual):
                return L10n.tr("Profile requires 2...12 points; received %@.", String(actual))
            case .nameEmpty:
                return L10n.tr("Profile name must not be empty.")
            case let .nameTooLong(actual, maximum):
                return L10n.tr("Profile name must be at most %@ characters; received %@.", String(maximum), String(actual))
            case let .duplicatePointID(index, firstIndex, id):
                return L10n.tr("Point %@ reuses the identifier from point %@ (%@).", String(index), String(firstIndex), id.uuidString)
            case let .nonFinitePoint(index):
                return L10n.tr("Point %@ contains a non-finite value.", String(index))
            case let .temperatureOutOfRange(index, value):
                return L10n.tr("Point %@ temperature %@ is outside 20...110°C.", String(index), String(value))
            case let .temperatureNotStrictlyIncreasing(index, previous, value):
                return L10n.tr("Point %@ temperature %@ must be greater than previous temperature %@.", String(index), String(value), String(previous))
            case let .rpmOutOfRange(index, value):
                return L10n.tr("Point %@ RPM %@ is outside 0...10000.", String(index), String(value))
            case let .rpmDecreases(index, previous, value):
                return L10n.tr("Point %@ RPM %@ must not be lower than previous RPM %@.", String(index), String(value), String(previous))
            }
        }
    }

    /// Returns a normalized, safe copy of this profile or throws a validation
    /// error.  Trimming is intentionally limited to the name; point values are
    /// never silently changed by validation.
    public func validated() throws -> FanProfile {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw ValidationError.nameEmpty
        }
        guard trimmedName.count <= 40 else {
            throw ValidationError.nameTooLong(actual: trimmedName.count, maximum: 40)
        }
        guard (2...12).contains(points.count) else {
            throw ValidationError.pointCountOutOfRange(actual: points.count)
        }

        var previousTemperature: Double?
        var previousRPM: Double?
        for (index, point) in points.enumerated() {
            if let firstIndex = points[..<index].firstIndex(where: { $0.id == point.id }) {
                throw ValidationError.duplicatePointID(index: index, firstIndex: firstIndex, id: point.id)
            }
            guard point.temperature.isFinite, point.rpm.isFinite else {
                throw ValidationError.nonFinitePoint(index: index)
            }
            guard (20...110).contains(point.temperature) else {
                throw ValidationError.temperatureOutOfRange(index: index, value: point.temperature)
            }
            if let previousTemperature, point.temperature <= previousTemperature {
                throw ValidationError.temperatureNotStrictlyIncreasing(
                    index: index,
                    previous: previousTemperature,
                    value: point.temperature
                )
            }
            guard (0...10_000).contains(point.rpm) else {
                throw ValidationError.rpmOutOfRange(index: index, value: point.rpm)
            }
            if let previousRPM, point.rpm < previousRPM {
                throw ValidationError.rpmDecreases(index: index, previous: previousRPM, value: point.rpm)
            }
            previousTemperature = point.temperature
            previousRPM = point.rpm
        }

        return FanProfile(id: id, name: trimmedName, points: points)
    }

    /// Evaluates the curve with endpoint clamping and segment-linear
    /// interpolation.  This method is total: invalid or empty profiles return
    /// a finite, non-negative fallback rather than propagating NaN through a
    /// hardware command.  Controllers should validate profiles before use.
    public func rpm(at temperature: Double) -> Double {
        guard !points.isEmpty else { return 0 }
        guard temperature.isFinite else {
            // A non-finite sensor value must never become a hardware command.
            // Returning zero lets a controller's safety policy take over.
            return 0
        }
        guard let first = points.first else { return 0 }
        if temperature <= first.temperature { return first.rpm }
        guard let last = points.last else { return 0 }
        if temperature >= last.temperature { return last.rpm }

        for pair in zip(points, points.dropFirst()) {
            let lower = pair.0
            let upper = pair.1
            if temperature <= upper.temperature {
                let span = upper.temperature - lower.temperature
                guard span > 0, span.isFinite else { return lower.rpm }
                let fraction = (temperature - lower.temperature) / span
                return lower.rpm + (upper.rpm - lower.rpm) * fraction
            }
        }
        return last.rpm
    }
}
