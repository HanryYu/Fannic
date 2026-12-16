import AppKit
import Foundation
import Observation
import FanlineCore
import FanlineHardware

@MainActor @Observable final class AppStore {
    var profiles: [FanProfile]
    var selectedProfileID: UUID
    var selectedPointID: UUID?
    var settingsSection: SettingsSection = .general
    var preferences: Preferences {
        didSet {
            if preferences.language != oldValue.language { Localization.shared.language = preferences.language }
            if persistPreferences { preferences.save() }
        }
    }
    var message: String?
    var error: String?
    var snapshot: HardwareSnapshot? {
        didSet {
            guard let snapshot, snapshot != oldValue else { return }
            recordTelemetry(snapshot)
        }
    }
    /// Recent readings for trend displays; bounded by `historyWindow`.
    private(set) var history: [TelemetrySample] = []
    static let historyWindow: TimeInterval = 300
    private var rawControlTitle = "Not controlling"
    var controlTitle: String {
        get {
            // Profile names are user data, even when they match a translation key.
            if activeProfile?.name == rawControlTitle { return rawControlTitle }
            return L10n.tr(rawControlTitle)
        }
        set { rawControlTitle = newValue }
    }
    var menuControlTitle: String {
        if let activeProfile, activeProfile.name == rawControlTitle {
            return L10n.tr("Profile: %@", String(activeProfile.name.prefix(21)))
        }
        return controlTitle
    }

    var currentFanSpeed: String {
        guard let fans = snapshot?.fans, !fans.isEmpty,
              fans.allSatisfy({ $0.actualRPM.isFinite && $0.actualRPM >= 0 }),
              let speed = fans.map(\.actualRPM).max() else { return "—" }
        return L10n.tr("%@ RPM", speed.formatted(.number.precision(.fractionLength(0))))
    }
    var activeProfile: FanProfile? { didSet { updateControlActivity() } }
    var overrideUntil: Date?
    var overrideRPM: Double? { didSet { updateControlActivity() } }
    var isBusy = false
    var isPreparingControl = false { didSet { updateControlActivity() } }
    var isRecoveringControl = false
    /// Held while Fanline drives the fans, so App Nap cannot starve the helper's heartbeat lease.
    private var controlActivity: NSObjectProtocol?
    /// Why a running curve last ended without being asked to; the next control action clears it.
    private var fallbackCause: String?
    var fallbackNotice: String? {
        fallbackCause.map { L10n.tr("Returned to System Automatic: %@", L10n.tr($0) as NSString) }
    }
    private var liveSync: Task<Void, Never>?
    private var resumeAttempts = 0
    private var nextResume = Date.distantPast
    private var runningSince: Date?
    private static let resumeAttemptLimit = 8
    private var submittedProfile: FanProfile?
    private var submittedOverrideRPM: Double?
    private var lastServiceMode = "unmanaged"
    var helperConnected = false
    var hardwareError: String?
    var controlConnectionError: String?
    private var readingHardware = false
    private var refreshingControl = false
    private var needsLocalTelemetry = true
    private var telemetryRevision = 0
    private struct ProfileActivation {
        let token = UUID()
        let profile: FanProfile
        /// A curve edit reaching the fans, with none of a switch's status or spinners.
        var quiet = false
        /// Started by Fanline rather than a click, so a failure must not raise an alert.
        var unattended = false
    }
    private var pendingActivation: ProfileActivation?
    private var activationInFlight = false
    private var activationTask: Task<Void, Never>?
    private var shuttingDown = false
    private var restoreAfterActivation = false
    private enum ActivationStatus {
        case switching(String), waitingApproval, connecting
    }
    private var activationStatus: ActivationStatus?
    var profileActivationStatus: String? {
        switch activationStatus {
        case .switching(let name): L10n.tr("Switching to %@…", name)
        case .waitingApproval: L10n.tr("Waiting for macOS approval…")
        case .connecting: L10n.tr("Connecting to fan control…")
        case nil: nil
        }
    }
    var pendingProfileID: UUID? { pendingActivation.flatMap { $0.quiet ? nil : $0.profile.id } }
    /// True when readings exist and nothing but macOS is driving the fans.
    var systemAutomaticActive: Bool {
        guard let snapshot, snapshot.mode != "manual" else { return false }
        return activeProfile == nil && overrideRPM == nil && pendingActivation == nil
            && !isPreparingControl && !isRecoveringControl
    }
    var controlSetupIssue: String? { serviceManager.controlSetupIssue }
    let serviceManager: any AppServiceManaging
    let updater: any AppUpdating
    let persistence: ProfilePersistence
    private let persistPreferences: Bool
    private let monitoringEnabled: Bool
    private var savingBlocked = false
    let connection: any FanControlConnecting
    let monitor: any HardwareMonitoring
    private var polling: Task<Void, Never>?
    private var servicePolling: Task<Void, Never>?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var sleeping = false
    private var lastDisplayRefresh = Date.distantPast
    private var lastServiceStatusRefresh = Date.distantPast
    private static let serviceStatusRefreshInterval: TimeInterval = 60

    init(persistence: ProfilePersistence = ProfilePersistence(), preferences: Preferences = Preferences.load(), persistPreferences: Bool = true, monitoringEnabled: Bool = true, monitor: any HardwareMonitoring = HardwareMonitor(), connection: any FanControlConnecting = HelperConnection(), serviceManager: any AppServiceManaging = ServiceManager(), updater: any AppUpdating = AppUpdater()) {
        self.connection = connection
        self.serviceManager = serviceManager
        self.updater = updater
        self.monitor = monitor
        self.persistence = persistence
        self.preferences = preferences
        self.persistPreferences = persistPreferences
        self.monitoringEnabled = monitoringEnabled
        var loadError: String?
        var preservationFailed = false
        let loaded: [FanProfile]
        do { loaded = try persistence.load() }
        catch {
            loaded = FanProfile.presets
            loadError = L10n.tr("Could not load your profiles. The original file is preserved. %@", error.localizedDescription)
            if case LibraryError.preservationFailure = error { preservationFailed = true }
        }
        profiles = loaded
        selectedProfileID = loaded[0].id
        selectedPointID = loaded[0].points.dropFirst(2).first?.id ?? loaded[0].points.first?.id
        error = loadError
        savingBlocked = preservationFailed
    }

    var profile: FanProfile { profiles.first { $0.id == selectedProfileID } ?? profiles[0] }
    var selectedPoint: CurvePoint? { profile.points.first { $0.id == selectedPointID } }
    var draftDiffers: Bool { activeProfile?.id == profile.id && activeProfile != profile }
    var canApply: Bool {
        guard !sleeping, !shuttingDown, helperConnected, let snapshot, snapshot.controlAvailability == "available",
              let temperature = snapshot.temperature, temperature > 0, temperature < 100,
              ["nominal", "fair"].contains(snapshot.thermalState), !snapshot.fans.isEmpty else { return false }
        return !isBusy && !isPreparingControl && !isRecoveringControl && ["automatic", "unmanaged", "profile", "override"].contains(lastServiceMode)
    }
    var speedLimit: Double { max(6500, profile.points.map(\.rpm).max() ?? 0, snapshot?.fans.map(\.maxRPM).max() ?? 0) }
    var currentTemperature: String {
        guard let value = snapshot?.temperature else { return "—" }
        return String(format: "%.0f%@", preferences.temperatureUnit.display(value), preferences.temperatureUnit.symbol)
    }
    /// What is running, as one glyph beside the menu bar icon: A for macOS, a curve's place in the list.
    var menuBarBadge: String? {
        if let activeProfile, let index = profiles.firstIndex(where: { $0.id == activeProfile.id }) {
            return index < 9 ? String(index + 1) : "+"
        }
        if overrideRPM != nil { return "M" }
        return systemAutomaticActive ? "A" : nil
    }
    var menuBarText: String {
        switch preferences.menuBarDisplay {
        case .icon: return ""
        case .temperature: return currentTemperature
        case .speed:
            return currentFanSpeed
        }
    }

    func recordTelemetry(_ snapshot: HardwareSnapshot, at time: Date = Date()) {
        let speeds = snapshot.fans.map(\.actualRPM).filter { $0.isFinite && $0 >= 0 }
        history.append(TelemetrySample(time: time, temperature: snapshot.temperature, rpm: speeds.max()))
        history.removeAll { time.timeIntervalSince($0.time) > Self.historyWindow }
    }

    func select(_ id: UUID) {
        persist()
        selectedProfileID = id
        selectedPointID = profile.points.dropFirst(2).first?.id ?? profile.points.first?.id
        message = nil
    }

    /// Explicit user selection activates a profile; library edits still use select(_:).
    func requestProfileActivation(_ id: UUID) {
        guard !sleeping, !shuttingDown, let value = profiles.first(where: { $0.id == id }) else { return }
        let wasWaitingForActivation = pendingProfileID != nil
        select(id)
        error = nil
        fallbackCause = nil
        rememberIntent(id)
        if let controlSetupIssue {
            pendingActivation = nil
            activationStatus = nil
            message = controlSetupIssue
            return
        }
        if canApply && !activationInFlight && activeProfile == value {
            pendingActivation = nil
            activationStatus = nil
            return
        }
        pendingActivation = ProfileActivation(profile: value)
        activationStatus = .switching(value.name)
        serviceManager.refresh()
        switch serviceManager.status {
        case .notRegistered, .notFound:
            serviceManager.authorize()
            if let failure = serviceManager.controlError {
                pendingActivation = nil
                activationStatus = nil
                error = failure
                return
            }
        case .requiresApproval:
            if !wasWaitingForActivation { serviceManager.openApprovalSettings() }
        default: break
        }
        if serviceManager.status == .requiresApproval {
            activationStatus = .waitingApproval
        } else if !helperConnected {
            activationStatus = .connecting
        }
        scheduleProfileActivation()
    }

    func cancelProfileActivation() {
        pendingActivation = nil
        activationStatus = nil
        rememberIntent(nil)
        if activationInFlight {
            restoreAfterActivation = true
        } else if isPreparingControl {
            Task { await restoreAutomatic() }
        }
    }

    private func scheduleProfileActivation() {
        guard activationTask == nil, pendingActivation != nil, !sleeping, !shuttingDown else { return }
        activationTask = Task { [weak self] in
            guard let self else { return }
            await self.continueProfileActivation()
            self.activationTask = nil
        }
    }

    private func stopProfileActivationForLifecycle() async {
        pendingActivation = nil
        activationStatus = nil
        let task = activationTask
        task?.cancel()
        if activationInFlight {
            // Disconnecting ends the helper lease even if an apply reply is still in flight.
            connection.invalidate()
            helperConnected = false
        }
        await task?.value
        restoreAfterActivation = false
    }

    private func continueProfileActivation() async {
        guard !shuttingDown, !Task.isCancelled, !sleeping, !refreshingControl, !activationInFlight, let request = pendingActivation else { return }
        guard !isBusy, !isPreparingControl, !isRecoveringControl, helperConnected, snapshot != nil else { return }
        guard canApply else {
            pendingActivation = nil
            activationStatus = nil
            message = (snapshot?.controlReason).map { L10n.tr($0) } ?? L10n.tr("Fan control is not ready. Check the temperature and control status before switching.")
            return
        }
        activationInFlight = true
        if !request.quiet { activationStatus = .switching(request.profile.name) }
        await applyProfile(request.profile, announce: !request.quiet, alertsOnFailure: !request.unattended)
        guard !sleeping, !shuttingDown, !Task.isCancelled else {
            activationInFlight = false
            return
        }
        if pendingActivation?.token == request.token {
            pendingActivation = nil
            activationStatus = nil
        }
        if restoreAfterActivation {
            restoreAfterActivation = false
            _ = await restoreAutomatic(cancelPending: false)
        }
        activationInFlight = false
        // A newer click replaces the queued choice, but never starts a parallel write.
        if pendingActivation != nil { await continueProfileActivation() }
    }

    /// Edits to the running curve reach the fans on their own, once the pointer rests.
    private func scheduleLiveSync() {
        guard runningProfileEdit != nil else { return }
        liveSync?.cancel()
        liveSync = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled else { return }
            self.liveSync = nil
            self.syncRunningProfile()
        }
    }

    /// The stored curve of the running profile, when it no longer matches what the fans follow.
    private var runningProfileEdit: FanProfile? {
        guard !sleeping, !shuttingDown, let activeProfile,
              let edited = profiles.first(where: { $0.id == activeProfile.id }), edited != activeProfile else { return nil }
        return edited
    }

    private func syncRunningProfile() {
        // A later edit replaces a queued one; an explicit switch always wins.
        guard pendingActivation?.quiet != false, let edited = runningProfileEdit else { return }
        pendingActivation = ProfileActivation(profile: edited, quiet: true)
        scheduleProfileActivation()
    }

    private func rememberIntent(_ id: UUID?) {
        resumeAttempts = 0
        nextResume = .distantPast
        if preferences.resumeProfileID != id { preferences.resumeProfileID = id }
    }

    /// Brings the chosen curve back once control is possible again, backing off after each try.
    private func resumeIntendedProfile() {
        if let runningSince, Date().timeIntervalSince(runningSince) > 60 { resumeAttempts = 0 }
        guard preferences.resumesControl, let id = preferences.resumeProfileID,
              pendingActivation == nil, !activationInFlight, activeProfile == nil, overrideRPM == nil,
              !isPreparingControl, !isRecoveringControl, canApply,
              resumeAttempts < Self.resumeAttemptLimit, Date() >= nextResume else { return }
        guard let value = profiles.first(where: { $0.id == id }) else {
            rememberIntent(nil)
            return
        }
        resumeAttempts += 1
        nextResume = Date().addingTimeInterval(min(300, 5 * pow(2, Double(resumeAttempts))))
        pendingActivation = ProfileActivation(profile: value, unattended: true)
        scheduleProfileActivation()
    }

    private func updateControlActivity() {
        let controlling = activeProfile != nil || overrideRPM != nil || isPreparingControl
        if controlling, controlActivity == nil {
            controlActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                                    reason: "Fan control heartbeat")
        } else if !controlling, let controlActivity {
            ProcessInfo.processInfo.endActivity(controlActivity)
            self.controlActivity = nil
        }
    }

    private func noteFallback(_ cause: String?) {
        let cause = cause ?? "the control service ended custom control"
        fallbackCause = cause
        NSLog("Fannic returned to System Automatic: %@", cause)
    }

    func persist() {
        guard !savingBlocked else { return }
        do { try persistence.save(profiles) }
        catch { self.error = L10n.tr("Could not save profiles: %@", error.localizedDescription) }
    }

    func replaceProfile(_ value: FanProfile, save: Bool = true) {
        do {
            let checked = try value.validated()
            guard let index = profiles.firstIndex(where: { $0.id == checked.id }) else { return }
            profiles[index] = checked
            if save { persist() }
            scheduleLiveSync()
        } catch { self.error = error.localizedDescription }
    }

    func movePoint(_ id: UUID, temperature: Double, rpm: Double, save: Bool = false) {
        guard temperature.isFinite, rpm.isFinite else { return }
        var value = profile
        guard let index = value.points.firstIndex(where: { $0.id == id }) else { return }
        let current = value.points[index]
        let previous = index > 0 ? value.points[index - 1] : nil
        let next = index + 1 < value.points.count ? value.points[index + 1] : nil
        if temperature != current.temperature {
            let lowerBound = previous.map { $0.temperature + 1 } ?? 20
            let upperBound = next.map { $0.temperature - 1 } ?? 110
            // A table edit may create a valid sub-degree interval with no
            // temperature that the chart's whole-degree drag can reach. Keep
            // that point stable until the requested interval is feasible.
            if lowerBound <= upperBound {
                value.points[index].temperature = min(upperBound, max(lowerBound, temperature.rounded()))
            }
        }
        value.points[index].rpm = min(next?.rpm ?? 10_000, max(previous?.rpm ?? 0, (rpm / 50).rounded() * 50))
        selectedPointID = id
        replaceProfile(value, save: save)
    }

    /// Inserts a point exactly as requested. Invalid values are rejected by
    /// profile validation and are never rounded or clamped.
    @discardableResult
    func insertPoint(temperature: Double, rpm: Double) throws -> UUID {
        let point = CurvePoint(temperature: temperature, rpm: rpm)
        var points = profile.points
        points.append(point)
        points.sort { $0.temperature < $1.temperature }
        try replacePoints(points)
        selectedPointID = point.id
        return point.id
    }

    /// Updates a point by its stable identifier, independent of selection.
    func updatePoint(id: UUID, temperature: Double, rpm: Double) throws {
        var points = profile.points
        guard let index = points.firstIndex(where: { $0.id == id }) else {
            throw CurvePointEditError.pointNotFound
        }
        points[index].temperature = temperature
        points[index].rpm = rpm
        try replacePoints(points)
    }

    /// Removes a point by its stable identifier, independent of selection.
    func removePoint(id: UUID) throws {
        guard profile.points.count > 2 else {
            throw FanProfile.ValidationError.pointCountOutOfRange(actual: profile.points.count - 1)
        }
        var points = profile.points
        guard points.contains(where: { $0.id == id }) else {
            throw CurvePointEditError.pointNotFound
        }
        points.removeAll { $0.id == id }
        try replacePoints(points)
    }

    /// Atomically replaces the points of the selected profile, or the supplied
    /// profile when committing an edit draft captured before a profile change.
    func replacePoints(_ points: [CurvePoint], forProfileID id: UUID? = nil) throws {
        let targetID = id ?? selectedProfileID
        guard let index = profiles.firstIndex(where: { $0.id == targetID }) else {
            throw CurvePointEditError.profileNotFound
        }
        var value = profiles[index]
        let previousIndex = value.points.firstIndex { $0.id == selectedPointID }
        value.points = points
        profiles[index] = try value.validated()
        if selectedProfileID == targetID,
           let selectedPointID,
           !profiles[index].points.contains(where: { $0.id == selectedPointID }) {
            self.selectedPointID = neighbour(of: previousIndex, in: profiles[index].points)
        }
        persist()
        scheduleLiveSync()
    }

    /// The point that takes a removed point's place, so selection stays where the user was working.
    private func neighbour(of index: Int?, in points: [CurvePoint]) -> UUID? {
        guard let index, !points.isEmpty else { return points.first?.id }
        return points[min(index, points.count - 1)].id
    }

    func selectAdjacentPoint(_ offset: Int) {
        let points = profile.points
        guard let index = points.firstIndex(where: { $0.id == selectedPointID }) else {
            selectedPointID = points.first?.id
            return
        }
        selectedPointID = points[min(points.count - 1, max(0, index + offset))].id
    }

    func addPoint() {
        guard profile.points.count < 12 else { return }
        var value = profile
        let pairs = Array(zip(value.points, value.points.dropFirst()))
        guard let pair = pairs.max(by: { $0.1.temperature - $0.0.temperature < $1.1.temperature - $1.0.temperature }),
              pair.1.temperature - pair.0.temperature >= 2 else { return }
        let temperature = ((pair.0.temperature + pair.1.temperature) / 2).rounded()
        let point = CurvePoint(temperature: temperature, rpm: (value.rpm(at: temperature) / 50).rounded() * 50)
        value.points.append(point)
        value.points.sort { $0.temperature < $1.temperature }
        replaceProfile(value)
        selectedPointID = point.id
    }

    func removePoint() {
        guard profile.points.count > 2, let id = selectedPointID,
              let index = profile.points.firstIndex(where: { $0.id == id }) else { return }
        var value = profile
        value.points.remove(at: index)
        replaceProfile(value)
        selectedPointID = neighbour(of: index, in: value.points)
    }

    func createProfile(duplicating: Bool = false) {
        guard profiles.count < 64 else { error = L10n.tr("You can save up to 64 profiles."); return }
        let points = duplicating ? profile.points : FanProfile.presets[0].points
        let baseName = duplicating ? L10n.tr("%@ copy", String(profile.name.prefix(30))) : L10n.tr("Untitled")
        var name = baseName
        var suffix = 2
        while profiles.contains(where: { $0.name == name }) { name = "\(baseName) \(suffix)"; suffix += 1 }
        let value = FanProfile(name: name, points: points.map { CurvePoint(temperature: $0.temperature, rpm: $0.rpm) })
        profiles.append(value)
        select(value.id)
        persist()
    }

    func rename(_ name: String) {
        var value = profile
        value.name = name
        replaceProfile(value)
    }

    func deleteProfile(id: UUID? = nil) async {
        let targetID = id ?? selectedProfileID
        guard profiles.count > 1,
              profiles.contains(where: { $0.id == targetID }) else { return }
        guard !activationInFlight else {
            error = L10n.tr("Wait for the current profile switch before deleting a profile.")
            return
        }
        if pendingActivation?.profile.id == targetID {
            pendingActivation = nil
            activationStatus = nil
        }
        if activeProfile?.id == targetID || submittedProfile?.id == targetID {
            if helperConnected {
                let restored = await restoreAutomatic(showError: true)
                guard restored else { return }
            } else {
                activeProfile = nil
                submittedProfile = nil
                controlTitle = snapshot?.mode == "automatic" ? "System Automatic" : snapshot?.mode == "manual" ? "External control" : "Not controlling"
            }
        }
        guard profiles.count > 1,
              let currentIndex = profiles.firstIndex(where: { $0.id == targetID }) else { return }
        if preferences.resumeProfileID == targetID { rememberIntent(nil) }
        profiles.remove(at: currentIndex)
        if selectedProfileID == targetID {
            let nextIndex = min(currentIndex, profiles.count - 1)
            select(profiles[nextIndex].id)
        } else {
            persist()
        }
    }

    func exportProfiles() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Fannic Profiles.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try persistence.encoded(profiles).write(to: url, options: .atomic); message = L10n.tr("Profiles exported.") }
        catch { self.error = error.localizedDescription }
    }

    func importProfiles() {
        guard !savingBlocked else {
            error = L10n.tr("The existing profile file could not be backed up. Export your edits and recover the profile folder before importing.")
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let attributes = try url.resourceValues(forKeys: [.fileSizeKey])
            guard (attributes.fileSize ?? 0) <= 1_048_576 else { throw LibraryError.message(L10n.tr("Profile files must be smaller than 1 MB.")) }
            let imported = try persistence.decode(Data(contentsOf: url))
            guard profiles.count + imported.count <= 64 else { throw LibraryError.message(L10n.tr("Import would exceed the limit of 64 profiles.")) }
            let copies = imported.map { FanProfile(name: $0.name, points: $0.points.map { CurvePoint(temperature: $0.temperature, rpm: $0.rpm) }) }
            let combined = profiles + copies
            try persistence.save(combined)
            profiles = combined
            if let first = copies.first { select(first.id) }
            message = L10n.tr("Imported %d profiles.", copies.count)
        } catch { self.error = error.localizedDescription }
    }

    func startMonitoring() {
        guard monitoringEnabled, polling == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        sleepObserver = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.pendingActivation = nil
                self.activationStatus = nil
                self.sleeping = true
                self.telemetryRevision += 1
                await self.stopProfileActivationForLifecycle()
                let curveWasRunning = self.activeProfile != nil
                if self.activeProfile != nil || self.overrideRPM != nil || self.isPreparingControl || self.isRecoveringControl {
                    _ = await self.restoreAutomatic(showError: false, keepsIntent: true)
                }
                if curveWasRunning { self.noteFallback("the Mac went to sleep") }
                self.connection.invalidate()
            }
        }
        wakeObserver = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.sleeping = false
                self.activeProfile = nil
                self.overrideRPM = nil
                self.overrideUntil = nil
                self.isPreparingControl = false
                self.isRecoveringControl = false
                self.submittedProfile = nil
                self.submittedOverrideRPM = nil
                self.lastDisplayRefresh = .distantPast
                // The service hands the fans back once more as it wakes; resume after that.
                self.resumeAttempts = 0
                self.nextResume = Date().addingTimeInterval(5)
                await self.refreshTelemetry()
            }
        }
        // Read-only sampling must not wait for authorization, XPC timeouts or a control action.
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.sleeping && (!self.helperConnected || self.needsLocalTelemetry) { await self.refreshReadOnlyTelemetry() }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        servicePolling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.sleeping && !self.isBusy { await self.refreshTelemetry() }
                let needsHeartbeat = self.activeProfile != nil
                    || self.overrideRPM != nil
                    || self.isPreparingControl
                    || self.isRecoveringControl
                    || self.pendingActivation != nil
                    || !self.helperConnected
                    || self.serviceManager.status != .enabled
                let interval = needsHeartbeat ? 2.0 : max(2.0, self.preferences.monitoringInterval)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func refreshServiceStatusNow() {
        serviceManager.refresh()
        lastServiceStatusRefresh = Date()
    }

    func refreshTelemetry() async {
        guard !sleeping, !shuttingDown, !refreshingControl, !isBusy else { return }
        refreshingControl = true
        defer { refreshingControl = false }
        let now = Date()
        let needsServiceRefresh = serviceManager.status != .enabled
            || !helperConnected
            || pendingActivation != nil
            || now.timeIntervalSince(lastServiceStatusRefresh) >= Self.serviceStatusRefreshInterval
        if needsServiceRefresh {
            serviceManager.refresh()
            lastServiceStatusRefresh = now
        }
        let updateDisplay = now.timeIntervalSince(lastDisplayRefresh) >= preferences.monitoringInterval
        if serviceManager.status == .enabled {
            do {
                // Every active session renews its independent lease every two seconds.
                let reply = try await connection.send(activeProfile != nil || overrideRPM != nil || isPreparingControl ? .heartbeat : .status)
                guard !sleeping, !shuttingDown, !Task.isCancelled else { return }
                helperConnected = true
                let localSnapshot = snapshot?.controlAvailability == "readOnly" ? snapshot : nil
                let curveWasRunning = activeProfile != nil
                consume(reply, updateSnapshot: updateDisplay || snapshot?.controlAvailability != "available")
                if curveWasRunning, activeProfile == nil, !isPreparingControl { noteFallback(reply.error) }
                controlConnectionError = (reply.error ?? reply.snapshot?.controlReason).map { L10n.tr($0) }
                if let sample = reply.snapshot, !sample.fans.isEmpty {
                    needsLocalTelemetry = false
                    if updateDisplay { lastDisplayRefresh = Date() }
                    hardwareError = sample.temperature == nil ? L10n.tr("Temperature is unavailable; fan speed monitoring is active.") : nil
                    syncRunningProfile()
                    resumeIntendedProfile()
                    scheduleProfileActivation()
                    return
                }
                // Retain valid local readings when the service has no telemetry.
                snapshot = localSnapshot
                // The separate sampling loop handles fallback without delaying control heartbeats.
                needsLocalTelemetry = true
                return
            } catch {
                guard !sleeping, !shuttingDown, !Task.isCancelled else { return }
                serviceManager.refresh()
                lastServiceStatusRefresh = Date()
                helperConnected = false
                needsLocalTelemetry = true
                controlConnectionError = L10n.tr("Control service unavailable. %@", L10n.tr(error.localizedDescription))
                connection.invalidate()
                if activeProfile != nil { noteFallback("the control service stopped responding") }
                activeProfile = nil
                overrideRPM = nil
                overrideUntil = nil
                isPreparingControl = false
                isRecoveringControl = false
                submittedProfile = nil
                submittedOverrideRPM = nil
                controlTitle = snapshot?.mode == "automatic" ? "System Automatic" : snapshot?.mode == "manual" ? "External control" : "Not controlling"
            }
        } else {
            helperConnected = false
            needsLocalTelemetry = true
            controlConnectionError = nil
        }
    }

    /// Retries automatically after failures; local readings never require the privileged service.
    func refreshReadOnlyTelemetry() async {
        guard !sleeping, !readingHardware,
              snapshot == nil || Date().timeIntervalSince(lastDisplayRefresh) >= preferences.monitoringInterval else { return }
        readingHardware = true
        let revision = telemetryRevision
        defer { readingHardware = false }
        do {
            let value = try await monitor.snapshot()
            guard !sleeping, !shuttingDown, !Task.isCancelled, revision == telemetryRevision else { return }
            snapshot = value
            lastDisplayRefresh = Date()
            if !helperConnected {
                controlTitle = value.mode == "automatic" ? "System Automatic" : value.mode == "manual" ? "External control" : "Not controlling"
            }
            hardwareError = value.temperature == nil ? L10n.tr("Temperature is unavailable; fan speed monitoring is active.") : nil
        } catch {
            guard !sleeping, !shuttingDown, !Task.isCancelled, revision == telemetryRevision else { return }
            snapshot = nil
            hardwareError = L10n.tr("Readings unavailable. Retrying automatically. %@", L10n.tr(error.localizedDescription))
            if !helperConnected { controlTitle = "Monitoring unavailable" }
        }
    }

    func consume(_ reply: ServiceReply, updateSnapshot: Bool = true) {
        if reply.snapshot?.fans.isEmpty == false && updateSnapshot { telemetryRevision += 1 }
        lastServiceMode = reply.mode
        if reply.snapshot == nil { snapshot = nil }
        else if updateSnapshot { snapshot = reply.snapshot }
        isPreparingControl = reply.mode == "preparing"
        isRecoveringControl = reply.mode == "recovering"
        switch reply.mode {
        case "recovering":
            controlTitle = "Restoring automatic…"
            activeProfile = nil; overrideRPM = nil; overrideUntil = nil
        case "preparing":
            controlTitle = "Preparing control…"
            activeProfile = nil; overrideRPM = nil; overrideUntil = nil
        case "automatic":
            controlTitle = "System Automatic"
            activeProfile = nil; overrideRPM = nil; overrideUntil = nil
        case "profile":
            if submittedProfile?.id == reply.activeProfileID, let submittedProfile {
                activeProfile = submittedProfile
            } else if activeProfile?.id != reply.activeProfileID {
                activeProfile = profiles.first { $0.id == reply.activeProfileID }
            }
            controlTitle = activeProfile?.name ?? "Curve active"
            overrideRPM = nil; overrideUntil = nil
            fallbackCause = nil
            if runningSince == nil { runningSince = Date() }
        case "override":
            activeProfile = nil
            overrideRPM = submittedOverrideRPM ?? overrideRPM
            overrideUntil = reply.expiresAt
            controlTitle = overrideRPM.map { "\(Int($0).formatted()) RPM" } ?? "Temporary speed"
        case "unmanaged":
            controlTitle = "Not controlling"
            activeProfile = nil; overrideRPM = nil; overrideUntil = nil
        default:
            controlTitle = "Control unavailable"
            activeProfile = nil; overrideRPM = nil; overrideUntil = nil
        }
        if !isPreparingControl { submittedProfile = nil; submittedOverrideRPM = nil }
        if reply.mode != "profile" { runningSince = nil }
    }

    func applyProfile(_ requestedProfile: FanProfile? = nil, announce: Bool = true, alertsOnFailure: Bool = true) async {
        guard canApply else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let value = try (requestedProfile ?? profile).validated()
            guard !savingBlocked else { throw LibraryError.message(L10n.tr("Profile storage needs recovery before changes can be saved. Export your edits first.")) }
            try persistence.save(profiles)
            let reply = try await connection.send(.apply(value))
            guard !sleeping, !shuttingDown, !Task.isCancelled else { return }
            consume(reply)
            if let failure = reply.error { throw LibraryError.message(L10n.tr(failure)) }
            if reply.mode == "preparing" {
                submittedProfile = value
                if announce { message = L10n.tr("Preparing fan control. System Automatic cancels the handoff.") }
                return
            }
            guard reply.mode == "profile" else { throw LibraryError.message(L10n.tr("The service did not confirm curve control.")) }
            activeProfile = value
            controlTitle = value.name
            if announce { message = L10n.tr("%@ is now running.", value.name) }
        } catch {
            guard !sleeping, !shuttingDown, !Task.isCancelled else { return }
            if alertsOnFailure { self.error = error.localizedDescription }
            else { noteFallback(error.localizedDescription) }
        }
    }

    func setOverride(rpm: Double, duration: TimeInterval?) async {
        guard canApply else { return }
        pendingActivation = nil
        activationStatus = nil
        fallbackCause = nil
        rememberIntent(nil)
        isBusy = true
        defer { isBusy = false }
        do {
            let reply = try await connection.send(.override(rpm: rpm, duration: duration))
            consume(reply)
            if let failure = reply.error { throw LibraryError.message(L10n.tr(failure)) }
            if reply.mode == "preparing" {
                submittedOverrideRPM = rpm
                message = L10n.tr("Preparing fan control. The duration starts when control is confirmed.")
                return
            }
            guard reply.mode == "override" else { throw LibraryError.message(L10n.tr("The service did not confirm the requested speed.")) }
            overrideRPM = rpm
            overrideUntil = reply.expiresAt
            controlTitle = "\(Int(rpm).formatted()) RPM"
            message = duration == nil ? L10n.tr("Temporary speed runs until stopped; safety recovery remains active.") : L10n.tr("Temporary speed returns to System Automatic when its timer ends.")
        } catch { self.error = error.localizedDescription }
    }

    /// `keepsIntent` marks a hand-back Fanline makes on its own, such as for sleep or quitting.
    @discardableResult func restoreAutomatic(showError: Bool = true, cancelPending: Bool = true, keepsIntent: Bool = false) async -> Bool {
        if cancelPending {
            pendingActivation = nil
            activationStatus = nil
        }
        if !keepsIntent {
            fallbackCause = nil
            rememberIntent(nil)
        }
        if activationInFlight && isBusy {
            restoreAfterActivation = true
            return false
        }
        guard helperConnected else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            let reply = try await connection.send(.automatic)
            consume(reply)
            if let failure = reply.error { throw LibraryError.message(L10n.tr(failure)) }
            guard reply.mode == "automatic" else { throw LibraryError.message(L10n.tr("The service could not verify automatic mode.")) }
            message = L10n.tr("Fan control returned to the system.")
            return true
        } catch {
            if showError { self.error = error.localizedDescription }
            return false
        }
    }

    func shutdown() async {
        shuttingDown = true
        await stopProfileActivationForLifecycle()
        liveSync?.cancel()
        polling?.cancel()
        polling = nil
        servicePolling?.cancel()
        servicePolling = nil
        let center = NSWorkspace.shared.notificationCenter
        if let sleepObserver { center.removeObserver(sleepObserver) }
        if let wakeObserver { center.removeObserver(wakeObserver) }
        sleepObserver = nil
        wakeObserver = nil
        persist()
        if activeProfile != nil || overrideRPM != nil || isPreparingControl || isRecoveringControl {
            _ = await restoreAutomatic(showError: false, keepsIntent: true)
        }
        connection.invalidate()
    }

    var visibleAvailableUpdate: AppReleaseUpdate? {
        guard let update = updater.state.availableUpdate else { return nil }
        if preferences.skippedUpdateVersion == update.version.description {
            // Still show if actively downloading/verifying/installing.
            switch updater.state {
            case .downloading, .verifying, .installing: return update
            default: return nil
            }
        }
        return update
    }

    func applyInitialLoginDefaultIfNeeded() {
        guard !preferences.didApplyInitialLoginDefault else { return }
        guard serviceManager.loginSetupIssue == nil else { return }
        Task { [weak self] in
            guard let self else { return }
            let applied = await self.serviceManager.enableDefaultLoginIfNeeded()
            if applied {
                self.preferences.didApplyInitialLoginDefault = true
            }
        }
    }

    func checkForUpdatesIfDue(now: Date = Date()) {
        guard preferences.automaticallyChecksForUpdates else { return }
        if let last = preferences.lastUpdateCheckAt,
           now.timeIntervalSince(last) < AppUpdater.automaticCheckInterval {
            return
        }
        Task { [weak self] in
            // Delay slightly so launch stays immediate.
            try? await Task.sleep(for: .seconds(4))
            guard let self, !self.shuttingDown, self.preferences.automaticallyChecksForUpdates else { return }
            await self.updater.checkForUpdates(userInitiated: false)
            self.preferences.lastUpdateCheckAt = Date()
        }
    }

    func checkForUpdatesNow() {
        preferences.skippedUpdateVersion = nil
        Task { [weak self] in
            guard let self else { return }
            await self.updater.checkForUpdates(userInitiated: true)
            self.preferences.lastUpdateCheckAt = Date()
        }
    }

    func dismissUpdateBanner() {
        if let update = updater.state.availableUpdate {
            preferences.skippedUpdateVersion = update.version.description
        }
    }
}

struct TelemetrySample: Equatable {
    let time: Date
    let temperature: Double?
    let rpm: Double?
}

enum CurvePointEditError: LocalizedError {
    case pointNotFound
    case profileNotFound

    var errorDescription: String? {
        switch self {
        case .pointNotFound: L10n.tr("This point no longer exists.")
        case .profileNotFound: L10n.tr("This profile no longer exists.")
        }
    }
}
