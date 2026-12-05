import Foundation

/// The limits and timing constants used by a `CurveController`.
///
/// All RPM values are clamped to the inclusive hardware range before they are
/// returned as a command.  The initializer sanitizes malformed values so a
/// policy loaded from an untrusted settings file cannot create an unbounded
/// command or a zero/negative timer.
public struct ControlPolicy: Codable, Equatable, Sendable {
    public var minimumRPM: Double
    public var maximumRPM: Double
    public var rampUpRPMPerSecond: Double
    public var rampDownRPMPerSecond: Double
    public var temperatureDeadband: Double
    public var staleSampleTimeout: TimeInterval
    public var criticalTemperature: Double
    public var leaseHeartbeatTimeout: TimeInterval

    public init(
        minimumRPM: Double = 0,
        maximumRPM: Double = 10_000,
        rampUpRPMPerSecond: Double = 6_000,
        rampDownRPMPerSecond: Double = 1_500,
        temperatureDeadband: Double = 0.5,
        staleSampleTimeout: TimeInterval = 5,
        criticalTemperature: Double = 100,
        leaseHeartbeatTimeout: TimeInterval = 5
    ) {
        let safeMinimum = Self.clampFinite(minimumRPM, lower: 0, upper: 10_000, fallback: 0)
        let candidateMaximum = Self.clampFinite(maximumRPM, lower: 0, upper: 10_000, fallback: 10_000)
        self.minimumRPM = safeMinimum
        self.maximumRPM = max(safeMinimum, candidateMaximum)
        self.rampUpRPMPerSecond = Self.positiveFinite(rampUpRPMPerSecond, fallback: 6_000)
        self.rampDownRPMPerSecond = Self.positiveFinite(rampDownRPMPerSecond, fallback: 1_500)
        self.temperatureDeadband = Self.nonNegativeFinite(temperatureDeadband, fallback: 0.5)
        self.staleSampleTimeout = Self.positiveFinite(staleSampleTimeout, fallback: 5)
        self.criticalTemperature = Self.finite(criticalTemperature, fallback: 100)
        self.leaseHeartbeatTimeout = Self.positiveFinite(leaseHeartbeatTimeout, fallback: 5)
    }

    /// Convenience spelling for callers that use the short hardware names.
    public init(
        minRPM: Double,
        maxRPM: Double,
        rampUpRPMPerSecond: Double = 6_000,
        rampDownRPMPerSecond: Double = 1_500,
        temperatureDeadband: Double = 0.5,
        staleSampleTimeout: TimeInterval = 5,
        criticalTemperature: Double = 100,
        leaseHeartbeatTimeout: TimeInterval = 5
    ) {
        self.init(
            minimumRPM: minRPM,
            maximumRPM: maxRPM,
            rampUpRPMPerSecond: rampUpRPMPerSecond,
            rampDownRPMPerSecond: rampDownRPMPerSecond,
            temperatureDeadband: temperatureDeadband,
            staleSampleTimeout: staleSampleTimeout,
            criticalTemperature: criticalTemperature,
            leaseHeartbeatTimeout: leaseHeartbeatTimeout
        )
    }

    public var minRPM: Double {
        get { minimumRPM }
        set { minimumRPM = Self.clampFinite(newValue, lower: 0, upper: maximumRPM, fallback: minimumRPM) }
    }

    public var maxRPM: Double {
        get { maximumRPM }
        set { maximumRPM = Self.clampFinite(newValue, lower: minimumRPM, upper: 10_000, fallback: maximumRPM) }
    }

    public func clampRPM(_ rpm: Double) -> Double {
        guard rpm.isFinite else { return minimumRPM }
        return min(max(rpm, minimumRPM), maximumRPM)
    }

    private static func finite(_ value: Double, fallback: Double) -> Double {
        value.isFinite ? value : fallback
    }

    private static func clampFinite(_ value: Double, lower: Double, upper: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, lower), upper)
    }

    private static func positiveFinite(_ value: Double, fallback: Double) -> Double {
        value.isFinite && value > 0 ? value : fallback
    }

    private static func nonNegativeFinite(_ value: Double, fallback: Double) -> Double {
        value.isFinite && value >= 0 ? value : fallback
    }

    private enum CodingKeys: String, CodingKey {
        case minimumRPM
        case maximumRPM
        case rampUpRPMPerSecond
        case rampDownRPMPerSecond
        case temperatureDeadband
        case staleSampleTimeout
        case criticalTemperature
        case leaseHeartbeatTimeout
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            minimumRPM: try values.decodeIfPresent(Double.self, forKey: .minimumRPM) ?? 0,
            maximumRPM: try values.decodeIfPresent(Double.self, forKey: .maximumRPM) ?? 10_000,
            rampUpRPMPerSecond: try values.decodeIfPresent(Double.self, forKey: .rampUpRPMPerSecond) ?? 6_000,
            rampDownRPMPerSecond: try values.decodeIfPresent(Double.self, forKey: .rampDownRPMPerSecond) ?? 1_500,
            temperatureDeadband: try values.decodeIfPresent(Double.self, forKey: .temperatureDeadband) ?? 0.5,
            staleSampleTimeout: try values.decodeIfPresent(TimeInterval.self, forKey: .staleSampleTimeout) ?? 5,
            criticalTemperature: try values.decodeIfPresent(Double.self, forKey: .criticalTemperature) ?? 100,
            leaseHeartbeatTimeout: try values.decodeIfPresent(TimeInterval.self, forKey: .leaseHeartbeatTimeout) ?? 5
        )
    }
}

/// A thermal reading with an explicit acquisition timestamp.
public struct ThermalSample: Codable, Equatable, Sendable {
    public var temperature: Double
    public var timestamp: Date
    public var isValid: Bool

    public init(temperature: Double, timestamp: Date = Date(), isValid: Bool = true) {
        self.temperature = temperature
        self.timestamp = timestamp
        self.isValid = isValid
    }
}

public enum AutomaticReason: Codable, Equatable, Sendable {
    case requested
    case invalidSample
    case staleSample
    case overheat
    case leaseExpired
    case clientDisconnected
    case sleeping
    case awaitingFreshSample
    case invalidProfile
    case invalidTimestamp
}

/// The only two commands a controller can emit.  `.systemAutomatic` means the
/// hardware service must release custom control and let macOS manage the fan.
public enum ControlDecision: Codable, Equatable, Sendable {
    case systemAutomatic(reason: AutomaticReason)
    case setRPM(Double)

    public static func automatic(reason: AutomaticReason) -> ControlDecision {
        .systemAutomatic(reason: reason)
    }

    public var isSystemAutomatic: Bool {
        if case .systemAutomatic = self { return true }
        return false
    }

    public var targetRPM: Double? {
        if case let .setRPM(rpm) = self { return rpm }
        return nil
    }

    public var automaticReason: AutomaticReason? {
        if case let .systemAutomatic(reason) = self { return reason }
        return nil
    }
}

public enum ControlMode: Codable, Equatable, Sendable {
    case systemAutomatic
    case curve(FanProfile)
    case override(OverrideLease)

    public var isSystemAutomatic: Bool {
        if case .systemAutomatic = self { return true }
        return false
    }
}

/// A temporary fixed-speed authorization.  Even an `.untilStopped` lease is
/// bounded by the heartbeat timeout supplied to `isActive(at:heartbeatTimeout:)`.
public struct OverrideLease: Identifiable, Codable, Equatable, Sendable {
    public enum Duration: Codable, Equatable, Sendable {
        case seconds(TimeInterval)
        case untilStopped

        public static func minutes(_ value: Double) -> Duration {
            .seconds(value * 60)
        }

        public var secondsValue: TimeInterval? {
            if case let .seconds(value) = self { return value }
            return nil
        }
    }

    public var id: UUID
    public var rpm: Double
    public var startedAt: Date
    public var duration: Duration
    public private(set) var lastHeartbeatAt: Date

    public var expiresAt: Date? {
        guard case let .seconds(seconds) = duration, seconds.isFinite, seconds > 0 else { return nil }
        let expiration = startedAt.addingTimeInterval(seconds)
        return expiration.timeIntervalSinceReferenceDate.isFinite ? expiration : nil
    }

    public init(
        id: UUID = UUID(),
        rpm: Double,
        duration: Duration,
        startedAt: Date = Date(),
        lastHeartbeatAt: Date? = nil
    ) {
        self.id = id
        self.rpm = rpm
        self.startedAt = startedAt
        self.duration = duration
        self.lastHeartbeatAt = lastHeartbeatAt ?? startedAt
    }

    /// A nil duration represents a lease that runs until explicitly stopped,
    /// subject to the heartbeat deadline.
    public init(
        id: UUID = UUID(),
        rpm: Double,
        duration: TimeInterval?,
        startedAt: Date = Date(),
        lastHeartbeatAt: Date? = nil
    ) {
        self.init(
            id: id,
            rpm: rpm,
            duration: duration.map(Duration.seconds) ?? .untilStopped,
            startedAt: startedAt,
            lastHeartbeatAt: lastHeartbeatAt
        )
    }

    public var isUntilStopped: Bool {
        if case .untilStopped = duration { return true }
        return false
    }

    public func isActive(at now: Date, heartbeatTimeout: TimeInterval) -> Bool {
        guard now.timeIntervalSinceReferenceDate.isFinite,
              startedAt.timeIntervalSinceReferenceDate.isFinite,
              lastHeartbeatAt.timeIntervalSinceReferenceDate.isFinite,
              heartbeatTimeout.isFinite,
              heartbeatTimeout > 0,
              now >= startedAt,
              now >= lastHeartbeatAt else {
            return false
        }
        switch duration {
        case .untilStopped:
            break
        case let .seconds(seconds):
            guard seconds.isFinite, seconds > 0 else { return false }
            let expiration = startedAt.addingTimeInterval(seconds)
            guard expiration.timeIntervalSinceReferenceDate.isFinite, now < expiration else { return false }
        }
        return now.timeIntervalSince(lastHeartbeatAt) <= heartbeatTimeout
    }

    public func isExpired(at now: Date, heartbeatTimeout: TimeInterval) -> Bool {
        !isActive(at: now, heartbeatTimeout: heartbeatTimeout)
    }

    /// Renews the lease timestamp when the duration has not already elapsed.
    /// Heartbeat age is checked by the controller using its policy timeout.
    @discardableResult
    public mutating func heartbeat(at now: Date) -> Bool {
        guard now.timeIntervalSinceReferenceDate.isFinite,
              startedAt.timeIntervalSinceReferenceDate.isFinite,
              lastHeartbeatAt.timeIntervalSinceReferenceDate.isFinite,
              now >= lastHeartbeatAt,
              now >= startedAt else {
            return false
        }
        switch duration {
        case .untilStopped:
            break
        case let .seconds(seconds):
            guard seconds.isFinite, seconds > 0 else { return false }
            let expiration = startedAt.addingTimeInterval(seconds)
            guard expiration.timeIntervalSinceReferenceDate.isFinite, now < expiration else { return false }
        }
        lastHeartbeatAt = now
        return true
    }

    @discardableResult
    public mutating func renew(at now: Date) -> Bool {
        heartbeat(at: now)
    }
}

public enum ControlError: Error, Equatable, Sendable, LocalizedError {
    case invalidOverrideRPM
    case invalidOverrideDuration
    case invalidTimestamp

    public var errorDescription: String? {
        switch self {
        case .invalidOverrideRPM:
            return "Override RPM must be finite."
        case .invalidOverrideDuration:
            return "Override duration must be positive and finite."
        case .invalidTimestamp:
            return "Controller timestamp must be finite."
        }
    }
}

/// Pure fan-control state machine.  It never performs IOKit or other hardware
/// writes: callers apply the returned `ControlDecision` through their own
/// hardware service.  Every operation that changes time accepts an explicit
/// `Date`, making all deadline and ramp behavior deterministic in tests.
public struct CurveController: Sendable {
    public let policy: ControlPolicy
    public private(set) var mode: ControlMode
    public private(set) var currentRPM: Double
    public private(set) var lastDecision: ControlDecision
    public private(set) var isSleeping: Bool

    private var lastOutputAt: Date?
    private var lastSampleTimestamp: Date?
    private var lastCurveTemperature: Double?
    private var lastCurveTargetRPM: Double?
    private var freshSampleBarrier: Date?

    public init(policy: ControlPolicy = ControlPolicy(), initialRPM: Double? = nil) {
        self.policy = policy
        self.mode = .systemAutomatic
        self.currentRPM = policy.clampRPM(initialRPM ?? policy.minimumRPM)
        self.lastDecision = .systemAutomatic(reason: .requested)
        self.isSleeping = false
    }

    public var selectedProfile: FanProfile? {
        if case let .curve(profile) = mode { return profile }
        return nil
    }

    public var overrideLease: OverrideLease? {
        if case let .override(lease) = mode { return lease }
        return nil
    }

    public mutating func setProfile(_ profile: FanProfile) throws {
        let safeProfile = try profile.validated()
        mode = .curve(safeProfile)
        resetCurveHysteresis()
        resetOutputRamp()
    }

    public mutating func apply(profile: FanProfile) throws {
        try setProfile(profile)
    }

    public mutating func useSystemAutomatic() {
        mode = .systemAutomatic
        isSleeping = false
        freshSampleBarrier = nil
        currentRPM = policy.minimumRPM
        lastDecision = .systemAutomatic(reason: .requested)
        resetCurveHysteresis()
        resetOutputRamp()
    }

    public mutating func setAutomatic() {
        useSystemAutomatic()
    }

    @discardableResult
    public mutating func beginOverride(
        rpm: Double,
        duration: OverrideLease.Duration,
        at now: Date = Date()
    ) throws -> OverrideLease {
        guard rpm.isFinite else { throw ControlError.invalidOverrideRPM }
        guard now.timeIntervalSinceReferenceDate.isFinite else { throw ControlError.invalidTimestamp }
        if case let .seconds(seconds) = duration, (!seconds.isFinite || seconds <= 0) {
            throw ControlError.invalidOverrideDuration
        }

        let lease = OverrideLease(rpm: rpm, duration: duration, startedAt: now)
        mode = .override(lease)
        resetCurveHysteresis()
        resetOutputRamp()
        return lease
    }

    @discardableResult
    public mutating func beginOverride(
        rpm: Double,
        duration: TimeInterval?,
        at now: Date = Date()
    ) throws -> OverrideLease {
        try beginOverride(
            rpm: rpm,
            duration: duration.map(OverrideLease.Duration.seconds) ?? .untilStopped,
            at: now
        )
    }

    @discardableResult
    public mutating func startOverride(
        rpm: Double,
        duration: TimeInterval?,
        at now: Date = Date()
    ) throws -> OverrideLease {
        try beginOverride(rpm: rpm, duration: duration, at: now)
    }

    @discardableResult
    public mutating func heartbeatOverride(at now: Date = Date()) -> Bool {
        guard case let .override(existingLease) = mode else { return false }
        var lease = existingLease
        guard lease.isActive(at: now, heartbeatTimeout: policy.leaseHeartbeatTimeout) else {
            _ = handBackToSystem(reason: .leaseExpired)
            return false
        }
        guard lease.heartbeat(at: now) else {
            _ = handBackToSystem(reason: .leaseExpired)
            return false
        }
        mode = .override(lease)
        return true
    }

    @discardableResult
    public mutating func heartbeat(at now: Date = Date()) -> Bool {
        heartbeatOverride(at: now)
    }

    /// Evaluates lease deadlines without requiring a new telemetry packet.
    @discardableResult
    public mutating func advance(to now: Date = Date()) -> ControlDecision {
        guard now.timeIntervalSinceReferenceDate.isFinite else {
            return handBackToSystem(reason: .invalidTimestamp)
        }
        guard !isSleeping else {
            lastDecision = .systemAutomatic(reason: .sleeping)
            return lastDecision
        }
        guard case let .override(lease) = mode else {
            return lastDecision
        }
        guard lease.isActive(at: now, heartbeatTimeout: policy.leaseHeartbeatTimeout) else {
            return handBackToSystem(reason: .leaseExpired)
        }
        return lastDecision
    }

    @discardableResult
    public mutating func tick(at now: Date = Date()) -> ControlDecision {
        advance(to: now)
    }

    /// Computes one hardware decision from a sensor sample.
    @discardableResult
    public mutating func update(sample: ThermalSample, at now: Date = Date()) -> ControlDecision {
        guard now.timeIntervalSinceReferenceDate.isFinite,
              sample.timestamp.timeIntervalSinceReferenceDate.isFinite else {
            return handBackToSystem(reason: .invalidTimestamp)
        }
        guard !mode.isSystemAutomatic else {
            lastDecision = .systemAutomatic(reason: .requested)
            return lastDecision
        }
        guard !isSleeping else {
            lastDecision = .systemAutomatic(reason: .sleeping)
            return lastDecision
        }
        guard sample.isValid, sample.temperature.isFinite else {
            return handBackToSystem(reason: .invalidSample)
        }

        let age = now.timeIntervalSince(sample.timestamp)
        guard age >= 0, age <= policy.staleSampleTimeout else {
            return handBackToSystem(reason: .staleSample)
        }
        if let barrier = freshSampleBarrier, sample.timestamp < barrier {
            lastDecision = .systemAutomatic(reason: .awaitingFreshSample)
            return lastDecision
        }
        if let previous = lastSampleTimestamp, sample.timestamp < previous {
            return handBackToSystem(reason: .staleSample)
        }
        guard sample.temperature < policy.criticalTemperature else {
            return handBackToSystem(reason: .overheat)
        }

        if case let .override(lease) = mode,
           !lease.isActive(at: now, heartbeatTimeout: policy.leaseHeartbeatTimeout) {
            return handBackToSystem(reason: .leaseExpired)
        }

        let rawTarget: Double
        switch mode {
        case .systemAutomatic:
            lastDecision = .systemAutomatic(reason: .requested)
            return lastDecision
        case let .curve(profile):
            guard (try? profile.validated()) != nil else {
                return handBackToSystem(reason: .invalidProfile)
            }
            if let lastTemperature = lastCurveTemperature,
               let lastTarget = lastCurveTargetRPM,
               abs(sample.temperature - lastTemperature) < policy.temperatureDeadband {
                rawTarget = lastTarget
            } else {
                rawTarget = profile.rpm(at: sample.temperature)
                lastCurveTemperature = sample.temperature
                lastCurveTargetRPM = rawTarget
            }
        case let .override(lease):
            rawTarget = lease.rpm
        }

        let target = policy.clampRPM(rawTarget)
        let output = rampedRPM(toward: target, at: now)
        currentRPM = output
        lastOutputAt = now
        lastSampleTimestamp = sample.timestamp
        freshSampleBarrier = nil
        lastDecision = .setRPM(output)
        return lastDecision
    }

    @discardableResult
    public mutating func update(
        temperature: Double,
        timestamp: Date = Date(),
        at now: Date = Date(),
        isValid: Bool = true
    ) -> ControlDecision {
        update(sample: ThermalSample(temperature: temperature, timestamp: timestamp, isValid: isValid), at: now)
    }

    public mutating func sleep(at now: Date = Date()) {
        guard now.timeIntervalSinceReferenceDate.isFinite else {
            _ = handBackToSystem(reason: .invalidTimestamp)
            return
        }
        isSleeping = true
        currentRPM = policy.minimumRPM
        lastOutputAt = nil
        lastSampleTimestamp = nil
        resetCurveHysteresis()
        lastDecision = .systemAutomatic(reason: .sleeping)
    }

    public mutating func wake(at now: Date = Date()) {
        guard now.timeIntervalSinceReferenceDate.isFinite else {
            _ = handBackToSystem(reason: .invalidTimestamp)
            return
        }
        isSleeping = false
        currentRPM = policy.minimumRPM
        lastOutputAt = nil
        lastSampleTimestamp = nil
        resetCurveHysteresis()
        freshSampleBarrier = now
        lastDecision = .systemAutomatic(reason: .awaitingFreshSample)
    }

    public mutating func clientDisconnected(at _: Date = Date()) {
        _ = handBackToSystem(reason: .clientDisconnected)
    }

    public mutating func disconnect(at now: Date = Date()) {
        clientDisconnected(at: now)
    }

    private func rampedRPM(toward target: Double, at now: Date) -> Double {
        guard target.isFinite else { return policy.minimumRPM }
        guard let previousTime = lastOutputAt,
              previousTime.timeIntervalSinceReferenceDate.isFinite else {
            return target
        }
        let elapsed = now.timeIntervalSince(previousTime)
        guard elapsed.isFinite, elapsed > 0 else { return currentRPM }
        if target > currentRPM {
            return min(target, currentRPM + policy.rampUpRPMPerSecond * elapsed)
        }
        if target < currentRPM {
            return max(target, currentRPM - policy.rampDownRPMPerSecond * elapsed)
        }
        return currentRPM
    }

    private mutating func handBackToSystem(reason: AutomaticReason) -> ControlDecision {
        mode = .systemAutomatic
        isSleeping = false
        freshSampleBarrier = nil
        currentRPM = policy.minimumRPM
        lastOutputAt = nil
        lastSampleTimestamp = nil
        resetCurveHysteresis()
        lastDecision = .systemAutomatic(reason: reason)
        return lastDecision
    }

    private mutating func resetCurveHysteresis() {
        lastCurveTemperature = nil
        lastCurveTargetRPM = nil
    }

    private mutating func resetOutputRamp() {
        lastOutputAt = nil
        lastSampleTimestamp = nil
        freshSampleBarrier = nil
    }
}
