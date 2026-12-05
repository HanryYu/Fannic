import Foundation
import FanlineCore

public enum FanlineServiceConstants {
    public static let serviceName = "io.fanline.helper"
    public static let appIdentifier = "io.fanline.app"
    public static let helperBinaryName = "FanlineHelper"
}

/// The only object exposed over the helper's XPC connection.  The payload is
/// Codable data so the Objective-C interface never exposes model objects or a
/// dynamically dispatched operation surface.
@objc public protocol FanServiceProtocol {
    func request(_ data: Data, reply: @escaping (Data) -> Void)
}

public enum ServiceRequest: Codable, Sendable, Equatable {
    case status
    case automatic
    /// Cancels a pending Apple Silicon firmware handoff and returns control
    /// to macOS automatic mode. It is intentionally separate from status so
    /// a UI can offer an explicit cancellation action.
    case cancel
    case heartbeat
    case apply(FanProfile)
    case override(rpm: Double, duration: TimeInterval?)

    private enum CodingKeys: String, CodingKey {
        case type
        case profile
        case rpm
        case duration
    }

    private enum RequestType: String, Codable {
        case status
        case automatic
        case cancel
        case heartbeat
        case apply
        case override
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .status:
            try container.encode(RequestType.status, forKey: .type)
        case .automatic:
            try container.encode(RequestType.automatic, forKey: .type)
        case .cancel:
            try container.encode(RequestType.cancel, forKey: .type)
        case .heartbeat:
            try container.encode(RequestType.heartbeat, forKey: .type)
        case let .apply(profile):
            try container.encode(RequestType.apply, forKey: .type)
            try container.encode(profile, forKey: .profile)
        case let .override(rpm, duration):
            try container.encode(RequestType.override, forKey: .type)
            try container.encode(rpm, forKey: .rpm)
            try container.encodeIfPresent(duration, forKey: .duration)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(RequestType.self, forKey: .type)
        switch type {
        case .status:
            self = .status
        case .automatic:
            self = .automatic
        case .cancel:
            self = .cancel
        case .heartbeat:
            self = .heartbeat
        case .apply:
            self = .apply(try container.decode(FanProfile.self, forKey: .profile))
        case .override:
            self = .override(
                rpm: try container.decode(Double.self, forKey: .rpm),
                duration: try container.decodeIfPresent(TimeInterval.self, forKey: .duration)
            )
        }
    }
}

public struct ServiceReply: Codable, Sendable, Equatable {
    public let snapshot: HardwareSnapshot?
    /// `unavailable`, `unmanaged`, `automatic`, `profile`, or `override`.
    /// This is the helper's observed/control state, not merely the SMC mode.
    public let mode: String
    public let error: String?
    public let expiresAt: Date?
    public let activeProfileID: UUID?

    public init(
        snapshot: HardwareSnapshot? = nil,
        mode: String = "unavailable",
        error: String? = nil,
        expiresAt: Date? = nil,
        activeProfileID: UUID? = nil
    ) {
        self.snapshot = snapshot
        self.mode = mode
        self.error = error
        self.expiresAt = expiresAt
        self.activeProfileID = activeProfileID
    }
}

public enum FanlineIPCError: Error, LocalizedError, Equatable, Sendable {
    case malformedRequest
    case invalidRequest(String)
    case helperUnavailable(String)
    case unauthorizedClient
    case unsupportedHardware(String)
    case hardwareFailure(String)

    public var errorDescription: String? {
        switch self {
        case .malformedRequest:
            return L10n.tr("The helper request could not be decoded.")
        case let .invalidRequest(reason):
            return L10n.tr("Invalid helper request: %@", L10n.tr(reason))
        case let .helperUnavailable(reason):
            return L10n.tr("Fanline helper is unavailable: %@", L10n.tr(reason))
        case .unauthorizedClient:
            return L10n.tr("The client is not authorized to use Fanline helper.")
        case let .unsupportedHardware(reason):
            return L10n.tr("Unsupported fan hardware: %@", L10n.tr(reason))
        case let .hardwareFailure(reason):
            return L10n.tr("Fan hardware operation failed: %@", L10n.tr(reason))
        }
    }
}
