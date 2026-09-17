import Foundation
import Security
import FanlineHardware

@MainActor final class HelperConnection {
    private var connection: NSXPCConnection?
    private var connectionID: UUID?

    func invalidate() { connectionID = nil; connection?.invalidate(); connection = nil }

    func send(_ request: ServiceRequest) async throws -> ServiceReply {
        let data = try JSONEncoder().encode(request)
        if connection == nil {
            guard let team = Self.signingTeam() else {
                throw LibraryError.message("Fan control requires an app signed with an Apple developer identity. Read-only monitoring remains available.")
            }
            let candidate = NSXPCConnection(machServiceName: "io.fanline.helper", options: .privileged)
            let identifier = UUID()
            candidate.remoteObjectInterface = NSXPCInterface(with: FanServiceProtocol.self)
            candidate.setCodeSigningRequirement("anchor apple generic and identifier \"io.fanline.helper\" and certificate leaf[subject.OU] = \"\(team)\"")
            candidate.interruptionHandler = { [weak self] in Task { @MainActor in
                if self?.connectionID == identifier { self?.invalidate() }
            } }
            candidate.invalidationHandler = { [weak self] in Task { @MainActor in
                if self?.connectionID == identifier { self?.connection = nil; self?.connectionID = nil }
            } }
            candidate.resume()
            connection = candidate
            connectionID = identifier
        }
        guard let connection else { throw LibraryError.message("Fan control service is unavailable.") }
        do { return try await withCheckedThrowingContinuation { continuation in
            let gate = ReplyGate(continuation)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                gate.finish(.failure(LibraryError.message("The fan control service did not respond. Its safety lease will return control to the system.")))
            }
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in gate.finish(.failure(error)) }) as? FanServiceProtocol else {
                gate.finish(.failure(LibraryError.message("Could not connect to the fan control service.")))
                return
            }
            proxy.request(data) { reply in
                do {
                    guard reply.count <= 1_048_576 else { throw LibraryError.message("The service response exceeded its size limit.") }
                    gate.finish(.success(try JSONDecoder().decode(ServiceReply.self, from: reply)))
                }
                catch { gate.finish(.failure(error)) }
            }
        } } catch { invalidate(); throw error }
    }

    private static func signingTeam() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let values = information as? [String: Any] else { return nil }
        return values[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

private final class ReplyGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ServiceReply, any Error>?
    init(_ continuation: CheckedContinuation<ServiceReply, any Error>) { self.continuation = continuation }
    func finish(_ result: Result<ServiceReply, any Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}
