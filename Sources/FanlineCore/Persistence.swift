import Foundation

/// The on-disk envelope for user profiles.  Keeping the schema version next
/// to the profile array lets a future app migrate old documents explicitly
/// instead of accepting an incompatible shape as if it were current.
public struct ProfileDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maximumProfileCount = 64
    public static let maximumEncodedSize = 1_048_576

    public var version: Int
    public var profiles: [FanProfile]

    public init(version: Int = ProfileDocument.currentVersion, profiles: [FanProfile]) throws {
        self = try ProfileDocument(uncheckedVersion: version, profiles: profiles).validated()
    }

    public func validated() throws -> ProfileDocument {
        guard version == Self.currentVersion else {
            throw ValidationError.unsupportedVersion(version)
        }
        guard (1...Self.maximumProfileCount).contains(profiles.count) else {
            throw ValidationError.profileCountOutOfRange(actual: profiles.count)
        }

        var seenIDs = Set<UUID>()
        var normalizedProfiles: [FanProfile] = []
        normalizedProfiles.reserveCapacity(profiles.count)
        for profile in profiles {
            let validatedProfile = try profile.validated()
            guard seenIDs.insert(validatedProfile.id).inserted else {
                throw ValidationError.duplicateProfileID(validatedProfile.id)
            }
            normalizedProfiles.append(validatedProfile)
        }
        return ProfileDocument(uncheckedVersion: version, profiles: normalizedProfiles)
    }

    public func encoded(using encoder: JSONEncoder = JSONEncoder()) throws -> Data {
        let valid = try validated()
        return try encoder.encode(valid)
    }

    public static func decode(_ data: Data, using decoder: JSONDecoder = JSONDecoder()) throws -> ProfileDocument {
        guard data.count <= Self.maximumEncodedSize else {
            throw ValidationError.fileTooLarge(actual: data.count, maximum: Self.maximumEncodedSize)
        }
        return try decoder.decode(ProfileDocument.self, from: data).validated()
    }

    public enum ValidationError: Error, Equatable, Sendable, LocalizedError {
        case unsupportedVersion(Int)
        case profileCountOutOfRange(actual: Int)
        case duplicateProfileID(UUID)
        case fileTooLarge(actual: Int, maximum: Int)

        public var errorDescription: String? {
            switch self {
            case let .unsupportedVersion(version):
                return L10n.tr("Unsupported profile document version %@.", String(version))
            case let .profileCountOutOfRange(actual):
                return L10n.tr("Profile documents require 1...%@ profiles; received %@.", String(ProfileDocument.maximumProfileCount), String(actual))
            case let .duplicateProfileID(id):
                return L10n.tr("Profile identifier %@ appears more than once.", id.uuidString)
            case let .fileTooLarge(actual, maximum):
                return L10n.tr("Profile document is %@ bytes; the maximum is %@ bytes.", String(actual), String(maximum))
            }
        }
    }

    private init(uncheckedVersion version: Int, profiles: [FanProfile]) {
        self.version = version
        self.profiles = profiles
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case profiles
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard values.contains(.version) else {
            throw ValidationError.unsupportedVersion(0)
        }
        let version = try values.decode(Int.self, forKey: .version)
        let profiles = try values.decode([FanProfile].self, forKey: .profiles)
        self = try ProfileDocument(uncheckedVersion: version, profiles: profiles).validated()
    }

    public func encode(to encoder: Encoder) throws {
        let valid = try validated()
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(valid.version, forKey: .version)
        try container.encode(valid.profiles, forKey: .profiles)
    }
}
