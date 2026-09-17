import Foundation

/// A single fan sample read from the machine's hardware telemetry.
///
/// `actualRPM` is the tachometer value reported by the controller.  The
/// minimum and maximum values are the limits reported by the controller and
/// are not guessed from a product model table.
public struct FanReading: Codable, Equatable, Sendable {
    public let id: Int
    public let name: String
    public let actualRPM: Double
    public let minRPM: Double
    public let maxRPM: Double
    /// The controller mode for this fan, when the hardware exposes it.
    public let mode: String
    /// The requested target read back from the controller, when available.
    public let targetRPM: Double?

    public init(
        id: Int,
        name: String,
        actualRPM: Double,
        minRPM: Double,
        maxRPM: Double,
        mode: String = "unknown",
        targetRPM: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.actualRPM = actualRPM
        self.minRPM = minRPM
        self.maxRPM = maxRPM
        self.mode = mode
        self.targetRPM = targetRPM
    }
}

/// Read-only telemetry plus the state observed on the hardware.
///
/// `controlAvailability` deliberately defaults to `readOnly`.  Seeing an
/// automatic SMC mode does not prove that Fanline's privileged helper is
/// installed or authorized, so callers must use the helper reply before
/// presenting controls as active.
public struct HardwareSnapshot: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let fans: [FanReading]
    public let temperature: Double?
    public let temperatureSource: String
    public let thermalState: String

    /// `readOnly`, `available`, or `unsupported`.
    public let controlAvailability: String
    /// A user-facing reason for an unavailable or read-only control path.
    public let controlReason: String?
    /// The mode read back from SMC (`automatic`, `manual`, or `system`).
    public let mode: String

    public init(
        timestamp: Date = Date(),
        fans: [FanReading] = [],
        temperature: Double? = nil,
        temperatureSource: String = "unavailable",
        thermalState: String = "unknown",
        controlAvailability: String = "readOnly",
        controlReason: String? = "Fanline has read-only hardware access until its helper is authorized.",
        mode: String = "automatic"
    ) {
        self.timestamp = timestamp
        self.fans = fans
        self.temperature = temperature
        self.temperatureSource = temperatureSource
        self.thermalState = thermalState
        self.controlAvailability = controlAvailability
        self.controlReason = controlReason
        self.mode = mode
    }
}

public enum HardwareError: Error, LocalizedError, Equatable, Sendable {
    case serviceUnavailable(String)
    case unsupportedHardware(String)
    case invalidReading(String)
    case transportFailure(code: Int32, operation: String)

    public var errorDescription: String? {
        switch self {
        case let .serviceUnavailable(reason):
            return "AppleSMC service is unavailable: \(reason)"
        case let .unsupportedHardware(reason):
            return "Unsupported fan hardware: \(reason)"
        case let .invalidReading(reason):
            return "Invalid hardware reading: \(reason)"
        case let .transportFailure(code, operation):
            return "AppleSMC \(operation) failed (code \(code))."
        }
    }
}
