import Foundation
import Security
import FanlineCore
import FanlineHardware

@MainActor protocol FanControlConnecting: AnyObject {
    func send(_ request: ServiceRequest) async throws -> ServiceReply
    func invalidate()
}

@MainActor final class HelperConnection: FanControlConnecting {
    private var connection: NSXPCConnection?
    private var connectionID: UUID?

    func invalidate() { connectionID = nil; connection?.invalidate(); connection = nil }

    func send(_ request: ServiceRequest) async throws -> ServiceReply {
        let data = try JSONEncoder().encode(request)
        if connection == nil {
            guard let team = Self.signingTeam() else {
                throw LibraryError.message(L10n.tr("Fan control requires an app signed with an Apple developer identity. Read-only monitoring remains available."))
            }
            let candidate = NSXPCConnection(machServiceName: "io.fanline.helper", options: .privileged)
            let identifier = UUID()
            candidate.remoteObjectInterface = NSXPCInterface(with: FanServiceProtocol.self)
            candidate.setCodeSigningRequirement("anchor apple generic and identifier \"io.fanline.helper\" and certificate leaf[subject.OU] = \"\(team)\"")
            let interruptionHandler: @Sendable () -> Void = { [weak self] in
                Task { @MainActor [weak self] in
                    if self?.connectionID == identifier { self?.invalidate() }
                }
            }
            candidate.interruptionHandler = interruptionHandler
            let invalidationHandler: @Sendable () -> Void = { [weak self] in
                Task { @MainActor [weak self] in
                    if self?.connectionID == identifier { self?.connection = nil; self?.connectionID = nil }
                }
            }
            candidate.invalidationHandler = invalidationHandler
            candidate.resume()
            connection = candidate
            connectionID = identifier
        }
        guard let connection else { throw LibraryError.message(L10n.tr("Fan control service is unavailable.")) }
        do { return try await withCheckedThrowingContinuation { continuation in
            let gate = ReplyGate(continuation)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                gate.finish(.failure(LibraryError.message(L10n.tr("The fan control service did not respond. Its safety lease will return control to the system."))))
            }
            let errorHandler: @Sendable (any Error) -> Void = { error in
                gate.finish(.failure(error))
            }
            guard let proxy = connection.remoteObjectProxyWithErrorHandler(errorHandler) as? FanServiceProtocol else {
                gate.finish(.failure(LibraryError.message(L10n.tr("Could not connect to the fan control service."))))
                return
            }
            let replyHandler: @Sendable (Data) -> Void = { reply in
                do {
                    guard reply.count <= 1_048_576 else { throw LibraryError.message(L10n.tr("The service response exceeded its size limit.")) }
                    gate.finish(.success(try JSONDecoder().decode(ServiceReply.self, from: reply)))
                }
                catch { gate.finish(.failure(error)) }
            }
            proxy.request(data, reply: replyHandler)
        } } catch { invalidate(); throw error }
    }

    private static let cachedSigningTeam: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let values = information as? [String: Any] else { return nil }
        return values[kSecCodeInfoTeamIdentifier as String] as? String
    }()

    static func signingTeam() -> String? { cachedSigningTeam }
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
