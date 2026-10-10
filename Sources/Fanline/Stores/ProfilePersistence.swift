import Foundation
import FanlineCore

enum LibraryError: LocalizedError {
    case message(String)
    case preservationFailure(String)
    var errorDescription: String? {
        switch self { case .message(let text), .preservationFailure(let text): return text }
    }
}

struct ProfilePersistence {
    let url: URL

    init(directory: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        url = (directory ?? base.appendingPathComponent("Fanline", isDirectory: true)).appendingPathComponent("profiles.json")
    }

    func load() throws -> [FanProfile] {
        guard FileManager.default.fileExists(atPath: url.path) else { return FanProfile.presets }
        do { return try decode(Data(contentsOf: url)) }
        catch {
            let backup = url.deletingLastPathComponent().appendingPathComponent("profiles-recovery-\(UUID().uuidString).json")
            do { try FileManager.default.copyItem(at: url, to: backup) }
            catch { throw LibraryError.preservationFailure(L10n.tr("Profile loading and recovery backup both failed. %@", error.localizedDescription)) }
            throw LibraryError.message(L10n.tr("Your original file was copied to %@. %@", backup.lastPathComponent, error.localizedDescription))
        }
    }

    func decode(_ data: Data) throws -> [FanProfile] {
        guard data.count <= 1_048_576 else { throw LibraryError.message(L10n.tr("Profile files must be smaller than 1 MB.")) }
        return try ProfileDocument.decode(data).profiles
    }

    func encoded(_ profiles: [FanProfile]) throws -> Data {
        let library = try ProfileDocument(profiles: profiles).validated()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(library)
    }

    func save(_ profiles: [FanProfile]) throws {
        let data = try encoded(profiles)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
