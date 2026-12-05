import Foundation
import Security
import FanlineHardware

private enum FanlineCodeSigningPolicy {
    /// `NSXPCListener` asks the XPC subsystem to evaluate this requirement for
    /// each peer using its audit identity. This avoids PID lookup/TOCTOU and
    /// keeps the code-signing check active for the lifetime of the connection.
    static func requirementForSelf() -> String? {
        var selfCode: SecCode?
        var staticCode: SecStaticCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess,
              let selfCode,
              SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess,
              let staticCode,
              let team = teamIdentifier(for: staticCode),
              !team.isEmpty else {
            return nil
        }
        let appIdentifier = FanlineServiceConstants.appIdentifier
        // The identifier is fixed by the product contract; the Team ID is
        // derived from the helper's own signature rather than shipped input.
        return "anchor apple generic and identifier \"\(appIdentifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }

    private static func teamIdentifier(for code: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code,
                                            SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &info) == errSecSuccess,
              let info,
              let dictionary = info as NSDictionary? else {
            return nil
        }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

final class FanlineHelperEndpoint: NSObject, FanServiceProtocol {
    private let engine: FanlineHelperEngine
    var onClientDisconnected: (() -> Void)?

    init(engine: FanlineHelperEngine) {
        self.engine = engine
        super.init()
    }

    func request(_ data: Data, reply: @escaping (Data) -> Void) {
        reply(engine.handle(data))
    }

    func notifyClientDisconnected() {
        onClientDisconnected?()
    }
}

/// The NSXPC listener is deliberately limited to one Codable request method.
/// The helper process itself is expected to be launched by SMAppService as a
/// LaunchDaemon; this type never installs or registers that service.
final class FanlineHelperServer: NSObject, NSXPCListenerDelegate {
    private let listener: NSXPCListener
    private let endpoint: FanlineHelperEndpoint
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]
    private let connectionsLock = NSLock()

    init(engine: FanlineHelperEngine) throws {
        listener = NSXPCListener(machServiceName: FanlineServiceConstants.serviceName)
        endpoint = FanlineHelperEndpoint(engine: engine)
        super.init()
        listener.delegate = self
        // A missing self-signature must stop the listener before it can be
        // resumed. Accepting a connection and merely logging this condition
        // would turn an unavailable authorization policy into fail-open IPC.
        guard let requirement = FanlineCodeSigningPolicy.requirementForSelf() else {
            throw FanlineIPCError.unauthorizedClient
        }
        // Must be configured before resume/activate. The XPC subsystem
        // evaluates this against the peer audit identity, not a mutable PID.
        listener.setConnectionCodeSigningRequirement(requirement)
        endpoint.onClientDisconnected = { [weak engine] in
            engine?.clientDisconnected()
        }
    }

    func run() -> Never {
        listener.resume()
        RunLoop.current.run()
        fatalError("Fanline helper run loop unexpectedly exited")
    }

    func listener(_ listener: NSXPCListener,
                  shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: FanServiceProtocol.self)
        newConnection.exportedObject = endpoint
        let connectionID = ObjectIdentifier(newConnection)
        connectionsLock.lock()
        connections[connectionID] = newConnection
        connectionsLock.unlock()

        newConnection.invalidationHandler = { [weak self] in
            self?.removeConnection(id: connectionID)
        }
        // Do not restore on a transient interruption. The helper heartbeat
        // lease is the authoritative timeout and allows quick reconnects.
        newConnection.resume()
        return true
    }

    private func removeConnection(id: ObjectIdentifier) {
        connectionsLock.lock()
        connections.removeValue(forKey: id)
        let noConnectionsRemain = connections.isEmpty
        connectionsLock.unlock()
        if noConnectionsRemain {
            endpoint.notifyClientDisconnected()
        }
    }
}
