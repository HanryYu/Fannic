import Foundation
import FanlineCore
import FanlineHardware
#if canImport(Darwin)
import Darwin
#endif

/// Hardware operations consumed by the helper state machine.  Keeping these
/// operations as injected closures makes lease and failure behavior testable
/// without opening AppleSMC or writing a fan during tests.
public struct FanlineHelperOperations: @unchecked Sendable {
    public let snapshot: @Sendable () throws -> HardwareSnapshot
    public let setAutomatic: @Sendable () throws -> Void
    public let setSpeed: @Sendable (Int, Double) throws -> Void
    /// Apple Silicon may require a short firmware handoff before accepting
    /// manual fan writes. Intel operations leave this nil and use their
    /// normal direct SMC path.
    public let setFirmwareHandoff: (@Sendable (Bool) throws -> Void)?

    public init(
        snapshot: @escaping @Sendable () throws -> HardwareSnapshot,
        setAutomatic: @escaping @Sendable () throws -> Void,
        setSpeed: @escaping @Sendable (Int, Double) throws -> Void,
        setFirmwareHandoff: (@Sendable (Bool) throws -> Void)? = nil
    ) {
        self.snapshot = snapshot
        self.setAutomatic = setAutomatic
        self.setSpeed = setSpeed
        self.setFirmwareHandoff = setFirmwareHandoff
    }
}

/// Injectable wall and monotonic clocks used by the helper lease.  Expiry is
/// evaluated with monotonic time; `Date` is used only to report an absolute
/// value to the UI.
public struct FanlineHelperClock: @unchecked Sendable {
    public let now: @Sendable () -> Date
    public let uptimeNanoseconds: @Sendable () -> UInt64

    public init(
        now: @escaping @Sendable () -> Date = Date.init,
        uptimeNanoseconds: @escaping @Sendable () -> UInt64 = {
            DispatchTime.now().uptimeNanoseconds
        }
    ) {
        self.now = now
        self.uptimeNanoseconds = uptimeNanoseconds
    }
}

/// Serial helper state machine.  It owns the managed marker, temporary
/// override deadline, heartbeat lease, and fail-safe automatic transition.
public final class FanlineHelperEngine: @unchecked Sendable {
    private struct PersistedState: Codable {
        var managed: Bool
        var dirty: Bool
        var mode: String
        var activeProfileID: UUID?
        var expiresAt: Date?
    }

    private static let nanosecondsPerSecond: UInt64 = 1_000_000_000
    private static let defaultHeartbeatTimeout: TimeInterval = 12
    private static let maximumOverrideDuration: TimeInterval = 7 * 24 * 60 * 60
    private static let minimumCurveIntervalNanoseconds: UInt64 = 1_000_000_000
    private static let firmwareHandoffTimeout: TimeInterval = 9

    private enum PendingControl {
        case profile(profile: FanProfile,
                    controllers: [Int: CurveController],
                    targets: [Int: Double],
                    fanIDs: [Int])
        case override(rpm: Double,
                      duration: TimeInterval?,
                      targets: [Int: Double],
                      fanIDs: [Int])
    }

    private let operations: FanlineHelperOperations
    private let stateURL: URL?
    private let clock: FanlineHelperClock
    private let heartbeatTimeout: TimeInterval
    private let queue = DispatchQueue(label: "io.fanline.helper.engine",
                                      qos: .userInitiated)

    private var mode = "unmanaged"
    private var activeProfile: FanProfile?
    private var expiresAt: Date?
    private var expiryDeadline: UInt64?
    private var heartbeatDeadline: UInt64?
    private var lastAppliedTargets: [Int: Double] = [:]
    /// One pure controller per physical fan keeps each fan's hardware limits
    /// and ramp clock independent while sharing the same built-in thermal
    /// sample. The helper owns the resulting writes; CurveController remains
    /// free of IOKit side effects.
    private var curveControllers: [Int: CurveController] = [:]
    private var lastCurveTickUptime: UInt64?
    private var managed = false
    private var dirty = false
    private var pendingRestore = false
    private var pendingControl: PendingControl?
    private var firmwareHandoffDeadline: UInt64?
    private var firmwareHandoffActive = false
    private var lastPreparationAttemptUptime: UInt64?
    private var lastError: String?
    private var watchdog: DispatchSourceTimer?

    public init(
        operations: FanlineHelperOperations,
        stateURL: URL? = FanlineHelperEngine.defaultStateURL,
        heartbeatTimeout: TimeInterval = 12,
        clock: FanlineHelperClock = FanlineHelperClock()
    ) {
        self.operations = operations
        self.stateURL = stateURL
        self.heartbeatTimeout = max(2, heartbeatTimeout.isFinite ? heartbeatTimeout : Self.defaultHeartbeatTimeout)
        self.clock = clock
        loadPersistedState()
    }

    deinit {
        watchdog?.setEventHandler {}
        watchdog?.cancel()
    }

    public static var defaultStateURL: URL {
        URL(fileURLWithPath: "/Library/Application Support/Fanline/managed-state.json")
    }

    /// Starts the in-process watchdog.  `launchd` should supervise the helper
    /// process; this timer handles a live process whose control loop stops
    /// receiving heartbeats or whose temporary override reaches its deadline.
    public func startWatchdog() {
        queue.sync {
            guard watchdog == nil else { return }
            if pendingRestore {
                restorePersistedControlIfNeededLocked()
            }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1), leeway: .milliseconds(250))
            timer.setEventHandler { [weak self] in
                self?.tickLocked()
            }
            timer.resume()
            watchdog = timer
        }
    }

    /// Called by the listener after its last authorized client disconnects.
    /// The lease remains as a second line of defense, while this path restores
    /// automatic promptly when possible.
    public func clientDisconnected() {
        queue.sync {
            restoreAutomaticLocked(reason: "authorized client disconnected")
        }
    }

    public func handle(_ data: Data) -> Data {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        guard data.count <= 1_048_576 else {
            return encode(ServiceReply(mode: "unavailable",
                                       error: FanlineIPCError.invalidRequest("request exceeds the 1 MB limit").localizedDescription),
                          with: encoder)
        }
        guard let request = try? decoder.decode(ServiceRequest.self, from: data) else {
            return encode(ServiceReply(mode: "unavailable", error: FanlineIPCError.malformedRequest.localizedDescription), with: encoder)
        }
        return encode(process(request), with: encoder)
    }

    public func process(_ request: ServiceRequest) -> ServiceReply {
        queue.sync {
            processLocked(request)
        }
    }

    private func processLocked(_ request: ServiceRequest) -> ServiceReply {
        let hadPendingRestore = pendingRestore
        // An explicit cancel/automatic request must not cause one more custom
        // write before it reaches the release path. Status and heartbeat may
        // advance a preparing handoff, while new control requests are simply
        // rejected below.
        switch request {
        case .automatic, .cancel, .apply, .override:
            tickLocked(advancePreparation: false)
        case .status, .heartbeat:
            tickLocked()
        }
        switch request {
        case .status:
            return statusLocked()
        case .heartbeat:
            guard !hadPendingRestore, !pendingRestore else {
                // A failed automatic restore is a hard boundary: a heartbeat
                // must not renew the lease while recovery is still pending.
        // The next tick/command may retry recovery, while status can
        // still report the observed hardware state.
                return statusLockedWithError("automatic restore is pending; heartbeat lease was not renewed")
            }
            return heartbeatLocked()
        case .automatic:
            return automaticLocked()
        case .cancel:
            return cancelLocked()
        case let .apply(profile):
            guard !hadPendingRestore, !pendingRestore else {
                return statusLockedWithError("automatic restore is pending; custom control is unavailable")
            }
            guard mode != "preparing" else {
                return statusLockedWithError("firmware handoff is already preparing")
            }
            return applyLocked(profile)
        case let .override(rpm, duration):
            guard !hadPendingRestore, !pendingRestore else {
                return statusLockedWithError("automatic restore is pending; custom control is unavailable")
            }
            guard mode != "preparing" else {
                return statusLockedWithError("firmware handoff is already preparing")
            }
            return overrideLocked(rpm: rpm, duration: duration)
        }
    }

    private func statusLocked() -> ServiceReply {
        do {
            let snapshot = try operations.snapshot()
            return reply(snapshot: snapshot)
        } catch {
            return reply(snapshot: nil, error: error.localizedDescription)
        }
    }

    private func heartbeatLocked() -> ServiceReply {
        guard managed || dirty else {
            return statusLocked()
        }
        heartbeatDeadline = deadline(after: heartbeatTimeout)
        do {
            let snapshot = try operations.snapshot()
            // A heartbeat is an explicit lease renewal, but it is also a
            // fresh safety observation. Never keep custom control alive when
            // the only sample available to the helper is unsafe.
            try validateControlSnapshot(snapshot)
            return reply(snapshot: snapshot)
        } catch {
            restoreAutomaticLocked(reason: "hardware snapshot failed: \(error.localizedDescription)")
            return reply(snapshot: nil, error: lastError ?? error.localizedDescription)
        }
    }

    private func automaticLocked() -> ServiceReply {
        if managed || dirty {
            restoreAutomaticLocked(reason: nil)
            return statusLocked()
        }

        // An explicit user request is allowed to relinquish control obtained
        // by another tool. Background disconnect/lease paths use
        // restoreAutomaticLocked(), which remains guarded by our marker.
        do {
            try releaseHardwareControlLocked()
            let snapshot = try verifyAutomaticLocked()
            mode = "automatic"
            lastError = nil
            _ = persistLocked()
            return reply(snapshot: snapshot)
        } catch {
            let message = error.localizedDescription
            return statusLockedWithError(message)
        }
    }

    private func cancelLocked() -> ServiceReply {
        guard managed || dirty || mode == "preparing" else {
            return statusLocked()
        }
        restoreAutomaticLocked(reason: "firmware handoff cancelled")
        return statusLocked()
    }

    private func applyLocked(_ profile: FanProfile) -> ServiceReply {
        do {
            let validated = try profile.validated()
            let snapshot = try operations.snapshot()
            guard let temperature = snapshot.temperature, temperature.isFinite else {
                throw FanlineIPCError.unsupportedHardware("built-in CPU/GPU temperature is unavailable")
            }
            guard !snapshot.fans.isEmpty else {
                throw FanlineIPCError.unsupportedHardware("no readable fan entries")
            }
            try validateControlSnapshot(snapshot)
            let controllers = try makeCurveControllersLocked(profile: validated,
                                                              fans: snapshot.fans,
                                                              sampleTemperature: temperature,
                                                              sampleTimestamp: snapshot.timestamp)
            let initialTargets = controllers.reduce(into: [Int: Double]()) { targets, item in
                if let target = item.value.lastDecision.targetRPM {
                    targets[item.key] = target
                }
            }
            guard initialTargets.count == snapshot.fans.count else {
                throw FanlineIPCError.invalidRequest("profile produced no safe target for every fan")
            }

            // An edit to the curve that is already running keeps the confirmed
            // manual mode: only its controllers and targets change, through
            // the same write and read-back as a regular curve refresh.
            if managed, mode == "profile", pendingControl == nil, activeProfile?.id == validated.id {
                let targets = try setFansLocked(targets: initialTargets, fans: snapshot.fans)
                let verified = try verifyManualLocked(expectedTargets: targets)
                activeProfile = validated
                lastAppliedTargets = targets
                curveControllers = controllers
                lastCurveTickUptime = clock.uptimeNanoseconds()
                heartbeatDeadline = deadline(after: heartbeatTimeout)
                lastError = nil
                guard persistLocked() else {
                    throw FanlineIPCError.hardwareFailure("managed marker could not be persisted")
                }
                return reply(snapshot: verified)
            }

            if operations.setFirmwareHandoff != nil {
                let pending = PendingControl.profile(profile: validated,
                                                     controllers: controllers,
                                                     targets: initialTargets,
                                                     fanIDs: snapshot.fans.map(\.id))
                return try beginPreparingLocked(pending: pending,
                                                profile: validated,
                                                snapshot: snapshot)
            }

            try beginManagedLocked(mode: "profile", profile: validated, expiresAt: nil)
            let targets = try setFansLocked(targets: initialTargets, fans: snapshot.fans)
            let verified = try verifyManualLocked(expectedTargets: targets)
            mode = "profile"
            activeProfile = validated
            lastAppliedTargets = targets
            curveControllers = controllers
            lastCurveTickUptime = clock.uptimeNanoseconds()
            lastError = nil
            guard persistLocked() else {
                throw FanlineIPCError.hardwareFailure("managed marker could not be persisted")
            }
            return reply(snapshot: verified)
        } catch {
            let message = error.localizedDescription
            restoreAutomaticLocked(reason: message)
            return statusLockedWithError(message)
        }
    }

    private func overrideLocked(rpm: Double, duration: TimeInterval?) -> ServiceReply {
        do {
            guard rpm.isFinite, rpm >= 0 else {
                throw FanlineIPCError.invalidRequest("override RPM must be finite and non-negative")
            }
            if let duration {
                guard duration.isFinite, duration > 0, duration <= Self.maximumOverrideDuration else {
                    throw FanlineIPCError.invalidRequest("override duration must be between 0 and 7 days")
                }
            }
            let snapshot = try operations.snapshot()
            guard !snapshot.fans.isEmpty else {
                throw FanlineIPCError.unsupportedHardware("no readable fan entries")
            }
            try validateControlSnapshot(snapshot)

            let initialTargets = try clampedTargetsLocked(targetRPM: rpm, fans: snapshot.fans)
            if operations.setFirmwareHandoff != nil {
                let pending = PendingControl.override(rpm: rpm,
                                                      duration: duration,
                                                      targets: initialTargets,
                                                      fanIDs: snapshot.fans.map(\.id))
                return try beginPreparingLocked(pending: pending,
                                                profile: nil,
                                                snapshot: snapshot)
            }

            let expiration = duration.map { clock.now().addingTimeInterval($0) }
            try beginManagedLocked(mode: "override", profile: nil, expiresAt: expiration)
            let targets = try setAllFansLocked(targetRPM: rpm, fans: snapshot.fans)
            let verified = try verifyManualLocked(expectedTargets: targets)
            mode = "override"
            activeProfile = nil
            lastAppliedTargets = targets
            curveControllers = [:]
            lastCurveTickUptime = nil
            lastError = nil
            guard persistLocked() else {
                throw FanlineIPCError.hardwareFailure("managed marker could not be persisted")
            }
            return reply(snapshot: verified)
        } catch {
            let message = error.localizedDescription
            restoreAutomaticLocked(reason: message)
            return statusLockedWithError(message)
        }
    }

    private func beginManagedLocked(mode newMode: String,
                                    profile: FanProfile?,
                                    expiresAt newExpiresAt: Date?) throws {
        // Check the recovery marker before changing helper state or issuing a
        // hardware write. A privileged process must fail closed if its marker
        // directory/file is unavailable, unsafe, or a symlink.
        if let stateURL,
           !Self.prepareSecureStatePath(stateURL) {
            throw FanlineIPCError.hardwareFailure("managed marker path is unavailable or unsafe")
        }
        managed = true
        dirty = true
        pendingRestore = false
        mode = newMode
        activeProfile = profile
        expiresAt = newExpiresAt
        expiryDeadline = newExpiresAt.map { expiration in
            deadline(after: max(0, expiration.timeIntervalSince(clock.now())))
        }
        heartbeatDeadline = deadline(after: heartbeatTimeout)
        guard persistLocked() else {
            throw FanlineIPCError.hardwareFailure("managed marker could not be persisted")
        }
    }

    /// Starts the Apple Silicon firmware handoff without holding an XPC call
    /// open for the several seconds that `thermalmonitord` may need. The
    /// managed marker is durable before Ftst is touched; the watchdog then
    /// advances one fan-write group at a time until every target has read back.
    private func beginPreparingLocked(pending: PendingControl,
                                      profile: FanProfile?,
                                      snapshot: HardwareSnapshot) throws -> ServiceReply {
        try beginManagedLocked(mode: "preparing", profile: profile, expiresAt: nil)
        pendingControl = pending
        firmwareHandoffDeadline = deadline(after: Self.firmwareHandoffTimeout)
        firmwareHandoffActive = false
        lastPreparationAttemptUptime = clock.uptimeNanoseconds()
        lastError = nil

        if let setFirmwareHandoff = operations.setFirmwareHandoff {
            do {
                try setFirmwareHandoff(true)
                firmwareHandoffActive = true
            } catch {
                // Keep the request in preparing state. A transient firmware
                // rejection is retried by the watchdog and bounded by the
                // independent handoff deadline.
                lastError = "firmware handoff is still pending: \(error.localizedDescription)"
            }
        } else {
            throw FanlineIPCError.unsupportedHardware("firmware handoff is unavailable")
        }

        guard persistLocked() else {
            throw FanlineIPCError.hardwareFailure("managed marker could not be persisted")
        }
        return reply(snapshot: snapshot)
    }

    private func setAllFansLocked(targetRPM: Double, fans: [FanReading]) throws -> [Int: Double] {
        let targets = try clampedTargetsLocked(targetRPM: targetRPM, fans: fans)
        return try setFansLocked(targets: targets, fans: fans)
    }

    private func clampedTargetsLocked(targetRPM: Double,
                                      fans: [FanReading]) throws -> [Int: Double] {
        var targets: [Int: Double] = [:]
        for fan in fans {
            guard fan.minRPM.isFinite,
                  fan.maxRPM.isFinite,
                  fan.minRPM >= 0,
                  fan.maxRPM >= fan.minRPM else {
                throw FanlineIPCError.invalidRequest("fan \(fan.id) has invalid controller limits")
            }
            let clamped = min(max(targetRPM, fan.minRPM), fan.maxRPM)
            guard clamped.isFinite, clamped >= 0 else {
                throw FanlineIPCError.invalidRequest("fan \(fan.id) has invalid controller limits")
            }
            targets[fan.id] = clamped
        }
        return targets
    }

    private func setFansLocked(targets: [Int: Double], fans: [FanReading]) throws -> [Int: Double] {
        var applied: [Int: Double] = [:]
        for fan in fans {
            guard let requested = targets[fan.id], requested.isFinite else {
                throw FanlineIPCError.invalidRequest("no finite target was produced for fan \(fan.id)")
            }
            let clamped = min(max(requested, fan.minRPM), fan.maxRPM)
            guard clamped.isFinite, clamped >= 0 else {
                throw FanlineIPCError.invalidRequest("fan \(fan.id) has invalid controller limits")
            }
            try operations.setSpeed(fan.id, clamped)
            applied[fan.id] = clamped
        }
        return applied
    }

    private func verifyManualLocked(expectedTargets: [Int: Double]) throws -> HardwareSnapshot {
        for _ in 0..<4 {
            let snapshot = try operations.snapshot()
            let byID = Dictionary(uniqueKeysWithValues: snapshot.fans.map { ($0.id, $0) })
            let verified = snapshot.mode == "manual" && expectedTargets.allSatisfy { id, target in
                guard let fan = byID[id], fan.mode == "manual", let actualTarget = fan.targetRPM else {
                    return false
                }
                let tolerance = max(100, fan.maxRPM * 0.05)
                return abs(actualTarget - target) <= tolerance
            }
            if verified {
                return snapshot
            }
            usleep(100_000)
        }
        throw FanlineIPCError.hardwareFailure("per-fan manual mode and target RPM read-back did not verify")
    }

    private func verifyAutomaticLocked() throws -> HardwareSnapshot {
        for _ in 0..<4 {
            let snapshot = try operations.snapshot()
            let fanModesAreAutomatic = snapshot.fans.allSatisfy {
                $0.mode == "automatic" || $0.mode == "system"
            }
            if !snapshot.fans.isEmpty,
               (snapshot.mode == "automatic" || snapshot.mode == "system"),
               fanModesAreAutomatic {
                return snapshot
            }
            usleep(100_000)
        }
        throw FanlineIPCError.hardwareFailure("SMC did not confirm automatic mode after restore")
    }

    /// Attempts both halves of the release sequence even when the first half
    /// fails. This is deliberately best-effort per operation: one fan or the
    /// firmware handoff must not prevent the remaining fans from receiving an
    /// automatic command. Recovery is considered complete only after the
    /// final automatic read-back and Ftst release succeed.
    private func releaseHardwareControlLocked() throws {
        var failures: [String] = []
        do {
            try operations.setAutomatic()
        } catch {
            failures.append("automatic write failed: \(error.localizedDescription)")
        }

        var firmwareReleased = operations.setFirmwareHandoff == nil
        if let setFirmwareHandoff = operations.setFirmwareHandoff {
            do {
                try setFirmwareHandoff(false)
                firmwareHandoffActive = false
                firmwareReleased = true
            } catch {
                failures.append("firmware handoff release failed: \(error.localizedDescription)")
            }
        }

        // Verify only after both the per-fan automatic writes and Ftst=0 have
        // been attempted. A transient write error is recoverable if the final
        // read-back proves every fan automatic and the firmware handoff was
        // confirmed released.
        var automaticVerified = false
        do {
            _ = try verifyAutomaticLocked()
            automaticVerified = true
        } catch {
            failures.append("automatic read-back failed: \(error.localizedDescription)")
        }

        guard automaticVerified, firmwareReleased else {
            throw FanlineIPCError.hardwareFailure(failures.joined(separator: "; "))
        }
        if !failures.isEmpty {
            NSLog("Fanline automatic recovery verified after transient errors: \(failures.joined(separator: "; "))")
        }
        return
    }

    private func restoreAutomaticLocked(reason: String?) {
        guard managed || dirty else { return }
        // Once recovery starts, custom writes are no longer permitted. Clear
        // the in-memory pending request and lease before attempting the
        // best-effort hardware release. A failed release remains pending and
        // is retried by tickLocked before any new command is accepted.
        pendingControl = nil
        firmwareHandoffDeadline = nil
        heartbeatDeadline = nil
        lastPreparationAttemptUptime = nil
        do {
            try releaseHardwareControlLocked()
            managed = false
            dirty = false
            pendingRestore = false
            mode = "automatic"
            activeProfile = nil
            expiresAt = nil
            expiryDeadline = nil
            heartbeatDeadline = nil
            lastAppliedTargets = [:]
            curveControllers = [:]
            lastCurveTickUptime = nil
            lastError = reason
            if !persistLocked() {
                // Hardware is automatic, but the recovery marker is still
                // uncertain. Keep the state dirty so a restart cannot reopen
                // control without first attempting another safe release.
                managed = true
                dirty = true
                pendingRestore = true
                lastError = [reason, "managed marker could not be persisted"].compactMap { $0 }.joined(separator: "; ")
                _ = persistLocked()
            }
        } catch {
            // Keep the dirty marker so a later heartbeat/tick can retry.  The
            // helper never reports automatic as confirmed in this branch.
            managed = true
            dirty = true
            pendingRestore = true
            lastError = reason.map { "\($0); restore failed: \(error.localizedDescription)" } ?? error.localizedDescription
            _ = persistLocked()
        }
    }

    private func statusLockedWithError(_ message: String) -> ServiceReply {
        do {
            return reply(snapshot: try operations.snapshot(), error: message)
        } catch {
            return reply(snapshot: nil, error: message)
        }
    }

    private func reply(snapshot: HardwareSnapshot?, error: String? = nil) -> ServiceReply {
        // A preparing reply is an accepted asynchronous request. Transient
        // Ftst/mode rejections are retained internally for diagnostics but
        // must not be surfaced as a failed user command while the watchdog
        // still has time to complete the handoff.
        let reportedError = error ?? (mode == "preparing" && !pendingRestore ? nil : lastError)
        let reportedMode: String
        if pendingRestore {
            // Recovery is a distinct UI state. The helper may still have the
            // previous profile/preparing mode in memory, but it must never
            // advertise that custom control remains active while a failed
            // automatic restore is pending.
            reportedMode = "recovering"
        } else {
            reportedMode = snapshot == nil ? "unavailable" : mode
        }
        return ServiceReply(snapshot: snapshot,
                            mode: reportedMode,
                            error: reportedError,
                            expiresAt: expiresAt,
                            activeProfileID: activeProfile?.id)
    }

    private func tickLocked(advancePreparation: Bool = true) {
        guard managed || dirty || pendingRestore else { return }
        if pendingRestore {
            // A failed restore leaves a dirty marker. Retry it before any
            // other work; resuming a curve after a failed restore could
            // re-enter custom control while recovery is still uncertain.
            restoreAutomaticLocked(reason: "retrying pending automatic restore")
            return
        }
        let now = clock.uptimeNanoseconds()
        if let firmwareHandoffDeadline, now >= firmwareHandoffDeadline {
            restoreAutomaticLocked(reason: "firmware handoff timed out")
            return
        }
        if let expiryDeadline, now >= expiryDeadline {
            restoreAutomaticLocked(reason: "temporary override expired")
            return
        }
        if let heartbeatDeadline, now >= heartbeatDeadline {
            restoreAutomaticLocked(reason: "helper heartbeat lease expired")
            return
        }
        if mode == "preparing" {
            if advancePreparation {
                advancePreparingLocked()
            }
        } else if mode == "profile" {
            refreshProfileLocked()
        } else if mode == "override" {
            // A fixed RPM override still requires a valid, recent thermal
            // sample. This runs on the watchdog independently of UI polling
            // and returns control to the system on stale/unsafe telemetry.
            do {
                let snapshot = try operations.snapshot()
                try validateControlSnapshot(snapshot)
            } catch {
                restoreAutomaticLocked(reason: "override safety check failed: \(error.localizedDescription)")
            }
        }
    }

    /// Advances at most one fan-write group per invocation. The watchdog
    /// invokes this once per second, so a slow Ftst handoff cannot block XPC;
    /// every fan in a group uses the same fresh target sample and a failed
    /// group is retried together until the independent deadline expires.
    private func advancePreparingLocked() {
        guard let pendingControl else {
            restoreAutomaticLocked(reason: "pending firmware request is unavailable")
            return
        }

        let nowUptime = clock.uptimeNanoseconds()
        if let last = lastPreparationAttemptUptime,
           nowUptime >= last,
           nowUptime - last < Self.minimumCurveIntervalNanoseconds {
            return
        }
        lastPreparationAttemptUptime = nowUptime

        let snapshot: HardwareSnapshot
        do {
            snapshot = try operations.snapshot()
            try validateControlSnapshot(snapshot)
        } catch {
            restoreAutomaticLocked(reason: "firmware handoff safety check failed: \(error.localizedDescription)")
            return
        }

        let refreshedPending: PendingControl
        do {
            // Re-evaluate a curve against the current safe sample before each
            // handoff write. The initial request may have spent several
            // seconds waiting for thermalmonitord; its first target must not
            // become an obsolete low-speed command.
            refreshedPending = try refreshPreparingTargetsLocked(pendingControl: pendingControl,
                                                                  snapshot: snapshot)
        } catch {
            restoreAutomaticLocked(reason: "firmware handoff target computation failed: \(error.localizedDescription)")
            return
        }
        self.pendingControl = refreshedPending

        let fanIDs: [Int]
        let targets: [Int: Double]
        switch refreshedPending {
        case let .profile(_, _, pendingTargets, pendingFanIDs):
            fanIDs = pendingFanIDs
            targets = pendingTargets
        case let .override(_, _, pendingTargets, pendingFanIDs):
            fanIDs = pendingFanIDs
            targets = pendingTargets
        }
        guard !fanIDs.isEmpty,
              snapshot.fans.count == fanIDs.count,
              Set(snapshot.fans.map(\.id)) == Set(fanIDs) else {
            restoreAutomaticLocked(reason: "fan inventory changed during firmware handoff")
            return
        }

        if let setFirmwareHandoff = operations.setFirmwareHandoff, !firmwareHandoffActive {
            do {
                try setFirmwareHandoff(true)
                firmwareHandoffActive = true
                lastError = nil
            } catch {
                lastError = "firmware handoff is still pending: \(error.localizedDescription)"
                return
            }
        }

        guard firmwareHandoffActive || operations.setFirmwareHandoff == nil else {
            lastError = "firmware handoff is unavailable"
            return
        }

        do {
            for fanID in fanIDs {
                guard let target = targets[fanID], target.isFinite, target >= 0 else {
                    throw FanlineIPCError.invalidRequest("pending firmware request has no finite target for fan \(fanID)")
                }
                try operations.setSpeed(fanID, target)
            }
            let readBack = try operations.snapshot()
            try validateControlSnapshot(readBack)
            guard verifyAllManualLocked(snapshot: readBack, expectedTargets: targets) else {
                lastError = "fan group manual target read-back is pending"
                return
            }
            lastError = nil
            finishPreparingLocked(pendingControl: refreshedPending)
        } catch {
            // A rejected mode/target group is retried on the next tick. The
            // deadline path above eventually restores automatic control.
            lastError = "fan group handoff write is pending: \(error.localizedDescription)"
        }
    }

    private func refreshPreparingTargetsLocked(pendingControl: PendingControl,
                                               snapshot: HardwareSnapshot) throws -> PendingControl {
        guard let temperature = snapshot.temperature, temperature.isFinite, temperature > 0 else {
            throw FanlineIPCError.unsupportedHardware("temperature is unavailable during firmware handoff")
        }
        let sample = ThermalSample(temperature: temperature,
                                   timestamp: snapshot.timestamp,
                                   isValid: true)
        switch pendingControl {
        case let .profile(profile, existingControllers, _, fanIDs):
            var controllers = existingControllers
            var targets: [Int: Double] = [:]
            for fan in snapshot.fans {
                var controller: CurveController
                if let existing = controllers[fan.id],
                   existing.policy.minimumRPM == fan.minRPM,
                   existing.policy.maximumRPM == fan.maxRPM {
                    controller = existing
                } else {
                    controller = try makeCurveControllerLocked(profile: profile,
                                                                fan: fan,
                                                                initialTemperature: temperature,
                                                                sampleTimestamp: snapshot.timestamp)
                }
                let decision = controller.update(sample: sample, at: clock.now())
                guard let target = decision.targetRPM, target.isFinite, target >= 0 else {
                    throw FanlineIPCError.hardwareFailure("curve controller returned automatic control")
                }
                controllers[fan.id] = controller
                targets[fan.id] = min(max(target, fan.minRPM), fan.maxRPM)
            }
            guard targets.count == fanIDs.count else {
                throw FanlineIPCError.invalidRequest("profile produced no target for every fan during handoff")
            }
            return .profile(profile: profile,
                            controllers: controllers,
                            targets: targets,
                            fanIDs: fanIDs)
        case let .override(rpm, duration, _, fanIDs):
            let targets = try clampedTargetsLocked(targetRPM: rpm, fans: snapshot.fans)
            guard targets.count == fanIDs.count else {
                throw FanlineIPCError.invalidRequest("override produced no target for every fan during handoff")
            }
            return .override(rpm: rpm,
                             duration: duration,
                             targets: targets,
                             fanIDs: fanIDs)
        }
    }

    private func verifyAllManualLocked(snapshot: HardwareSnapshot,
                                       expectedTargets: [Int: Double]) -> Bool {
        guard !snapshot.fans.isEmpty, snapshot.mode == "manual" else { return false }
        let byID = Dictionary(uniqueKeysWithValues: snapshot.fans.map { ($0.id, $0) })
        guard byID.count == expectedTargets.count else { return false }
        return expectedTargets.allSatisfy { id, target in
            guard let fan = byID[id], fan.mode == "manual", let readBackTarget = fan.targetRPM else {
                return false
            }
            return abs(readBackTarget - target) <= max(100, fan.maxRPM * 0.05)
        }
    }

    private func finishPreparingLocked(pendingControl: PendingControl) {
        firmwareHandoffDeadline = nil
        lastPreparationAttemptUptime = nil
        self.pendingControl = nil

        switch pendingControl {
        case let .profile(profile, controllers, targets, _):
            mode = "profile"
            activeProfile = profile
            lastAppliedTargets = targets
            curveControllers = controllers
            lastCurveTickUptime = clock.uptimeNanoseconds()
        case let .override(_, duration, targets, _):
            mode = "override"
            activeProfile = nil
            lastAppliedTargets = targets
            curveControllers = [:]
            lastCurveTickUptime = nil
            expiresAt = duration.map { clock.now().addingTimeInterval($0) }
            expiryDeadline = duration.map { deadline(after: $0) }
        }
        lastError = nil
        guard persistLocked() else {
            restoreAutomaticLocked(reason: "managed marker could not be persisted after handoff")
            return
        }
    }

    private func refreshProfileLocked() {
        guard managed, activeProfile != nil else {
            restoreAutomaticLocked(reason: "active profile is unavailable")
            return
        }

        let nowUptime = clock.uptimeNanoseconds()
        if let previous = lastCurveTickUptime,
           nowUptime >= previous,
           nowUptime - previous < Self.minimumCurveIntervalNanoseconds {
            return
        }

        do {
            guard let profile = activeProfile else {
                throw FanlineIPCError.invalidRequest("active profile is unavailable")
            }
            let snapshot = try operations.snapshot()
            try validateControlSnapshot(snapshot)
            guard let currentTemperature = snapshot.temperature else {
                throw FanlineIPCError.unsupportedHardware("built-in CPU/GPU temperature is unavailable")
            }
            let sample = ThermalSample(temperature: currentTemperature,
                                       timestamp: snapshot.timestamp,
                                       isValid: true)
            var nextControllers = curveControllers
            var requestedTargets: [Int: Double] = [:]
            for fan in snapshot.fans {
                var controller: CurveController
                if let existing = nextControllers[fan.id],
                   existing.policy.minimumRPM == fan.minRPM,
                   existing.policy.maximumRPM == fan.maxRPM {
                    controller = existing
                } else {
                    controller = try makeCurveControllerLocked(profile: profile,
                                                                fan: fan,
                                                                initialTemperature: currentTemperature,
                                                                sampleTimestamp: snapshot.timestamp)
                }
                let decision = controller.update(sample: sample, at: clock.now())
                guard let target = decision.targetRPM, target.isFinite, target >= 0 else {
                    throw FanlineIPCError.hardwareFailure("curve controller returned automatic control")
                }
                nextControllers[fan.id] = controller
                requestedTargets[fan.id] = target
            }

            var changed = false
            for fan in snapshot.fans {
                guard let target = requestedTargets[fan.id] else {
                    throw FanlineIPCError.invalidRequest("curve produced no target for fan \(fan.id)")
                }
                if abs((lastAppliedTargets[fan.id] ?? -.infinity) - target) >= 50 {
                    changed = true
                }
            }
            if changed {
                let targets = try setFansLocked(targets: requestedTargets, fans: snapshot.fans)
                _ = try verifyManualLocked(expectedTargets: targets)
                lastAppliedTargets = targets
            }
            curveControllers = nextControllers
            lastCurveTickUptime = nowUptime
        } catch {
            restoreAutomaticLocked(reason: "profile refresh failed: \(error.localizedDescription)")
        }
    }

    private func makeCurveControllersLocked(profile: FanProfile,
                                            fans: [FanReading],
                                            sampleTemperature: Double,
                                            sampleTimestamp: Date) throws -> [Int: CurveController] {
        var controllers: [Int: CurveController] = [:]
        for fan in fans {
            controllers[fan.id] = try makeCurveControllerLocked(profile: profile,
                                                                  fan: fan,
                                                                  initialTemperature: sampleTemperature,
                                                                  sampleTimestamp: sampleTimestamp)
        }
        return controllers
    }

    private func makeCurveControllerLocked(profile: FanProfile,
                                           fan: FanReading,
                                           initialTemperature: Double,
                                           sampleTimestamp: Date) throws -> CurveController {
        guard fan.minRPM.isFinite, fan.maxRPM.isFinite,
              fan.minRPM >= 0, fan.maxRPM >= fan.minRPM,
              initialTemperature.isFinite else {
            throw FanlineIPCError.invalidRequest("fan \(fan.id) has invalid limits or temperature")
        }
        let policy = ControlPolicy(minRPM: fan.minRPM,
                                   maxRPM: fan.maxRPM,
                                   staleSampleTimeout: 5,
                                   criticalTemperature: 100,
                                   leaseHeartbeatTimeout: heartbeatTimeout)
        var controller = CurveController(policy: policy, initialRPM: fan.actualRPM)
        try controller.setProfile(profile)
        let sample = ThermalSample(temperature: initialTemperature,
                                   timestamp: sampleTimestamp,
                                   isValid: true)
        let decision = controller.update(sample: sample, at: clock.now())
        guard let target = decision.targetRPM, target.isFinite, target >= 0 else {
            throw FanlineIPCError.hardwareFailure("curve controller could not produce a safe initial target")
        }
        return controller
    }

    private func validateControlSnapshot(_ snapshot: HardwareSnapshot) throws {
        let age = clock.now().timeIntervalSince(snapshot.timestamp)
        guard age >= -1, age <= 5 else {
            throw FanlineIPCError.hardwareFailure("hardware snapshot is stale")
        }
        guard let temperature = snapshot.temperature,
              temperature.isFinite,
              temperature > 0,
              temperature < 100 else {
            throw FanlineIPCError.unsupportedHardware("temperature is unavailable or at least 100°C")
        }
        guard snapshot.thermalState == "nominal" || snapshot.thermalState == "fair" else {
            throw FanlineIPCError.unsupportedHardware("system thermal state is \(snapshot.thermalState)")
        }
        guard !snapshot.fans.isEmpty else {
            throw FanlineIPCError.unsupportedHardware("no readable fan entries")
        }
        guard snapshot.fans.allSatisfy({ fan in
            fan.actualRPM.isFinite &&
            fan.minRPM.isFinite &&
            fan.maxRPM.isFinite &&
            fan.actualRPM >= 0 &&
            fan.minRPM >= 0 &&
            fan.maxRPM >= fan.minRPM
        }) else {
            throw FanlineIPCError.invalidRequest("one or more fan readings are invalid")
        }
    }

    private func deadline(after interval: TimeInterval) -> UInt64 {
        let seconds = max(0, interval.isFinite ? interval : Self.defaultHeartbeatTimeout)
        let nanos = UInt64(min(seconds * Double(Self.nanosecondsPerSecond),
                               Double(UInt64.max - 1)))
        return clock.uptimeNanoseconds() &+ nanos
    }

    @discardableResult
    private func persistLocked() -> Bool {
        guard let stateURL else { return true }
        guard Self.prepareSecureStatePath(stateURL) else { return false }
        let state = PersistedState(managed: managed,
                                   dirty: dirty,
                                   mode: mode,
                                   activeProfileID: activeProfile?.id,
                                   expiresAt: expiresAt)
        do {
            let directory = stateURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory,
                                                     withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: NSNumber(value: 0o700)])
            let data = try JSONEncoder().encode(state)
            try data.write(to: stateURL, options: [.atomic])
            return true
        } catch {
            NSLog("Fanline helper could not persist managed marker: \(error.localizedDescription)")
            return false
        }
    }

    private func loadPersistedState() {
        guard let stateURL,
              Self.isSafeStateFile(stateURL),
              let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            return
        }
        managed = state.managed
        dirty = state.dirty
        pendingRestore = state.managed || state.dirty
        mode = state.managed ? state.mode : "unmanaged"
        expiresAt = state.expiresAt
        activeProfile = nil
        if pendingRestore {
            heartbeatDeadline = deadline(after: heartbeatTimeout)
        }
        if state.managed, let expiration = state.expiresAt {
            expiryDeadline = deadline(after: max(0, expiration.timeIntervalSince(clock.now())))
        }
    }

    private func restorePersistedControlIfNeededLocked() {
        guard pendingRestore else { return }
        restoreAutomaticLocked(reason: "recovering persisted Fanline control marker")
    }

    private func encode(_ reply: ServiceReply, with encoder: JSONEncoder) -> Data {
        (try? encoder.encode(reply)) ?? Data("{\"mode\":\"unavailable\",\"error\":\"encoding failed\"}".utf8)
    }

    private static func isProductionStateURL(_ url: URL) -> Bool {
        url.standardizedFileURL.path == defaultStateURL.standardizedFileURL.path
    }

    /// Creates and validates the root-owned marker directory. A privileged
    /// helper must never follow a user-created symlink while replacing the
    /// marker it relies on for recovery. Tests can inject a temporary path;
    /// production's fixed path receives the owner and mode checks below.
    private static func prepareSecureStatePath(_ url: URL) -> Bool {
        let fileManager = FileManager.default
        let parent = url.deletingLastPathComponent()
        do {
            if !fileManager.fileExists(atPath: parent.path) {
                try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            }
        } catch {
            return false
        }
        guard isSafeDirectory(parent, production: isProductionStateURL(url)) else {
            return false
        }
        if fileManager.fileExists(atPath: url.path) {
            return isSafeRegularFile(url, production: isProductionStateURL(url))
        }
        return true
    }

    private static func isSafeStateFile(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return isSafeRegularFile(url, production: isProductionStateURL(url))
    }

    private static func isSafeDirectory(_ url: URL, production: Bool) -> Bool {
        #if canImport(Darwin)
        var info = Darwin.stat()
        guard lstat(url.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR else { return false }
        if production {
            guard info.st_uid == 0,
                  (info.st_mode & (S_IWGRP | S_IWOTH)) == 0 else { return false }
        }
        return true
        #else
        return !production
        #endif
    }

    private static func isSafeRegularFile(_ url: URL, production: Bool) -> Bool {
        #if canImport(Darwin)
        var info = Darwin.stat()
        guard lstat(url.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG else { return false }
        if production {
            guard info.st_uid == 0,
                  (info.st_mode & (S_IWGRP | S_IWOTH)) == 0 else { return false }
        }
        return true
        #else
        return !production
        #endif
    }
}
