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
    var preferences: Preferences { didSet { if persistPreferences { preferences.save() } } }
    var message: String?
    var error: String?
    var snapshot: HardwareSnapshot?
    var controlTitle = "Not controlling"
    var activeProfile: FanProfile?
    var overrideUntil: Date?
    var overrideRPM: Double?
    var isBusy = false
    var isPreparingControl = false
    var isRecoveringControl = false
    private var submittedProfile: FanProfile?
    private var submittedOverrideRPM: Double?
    private var lastServiceMode = "unmanaged"
    var helperConnected = false
    var hardwareError: String?
    let serviceManager = ServiceManager()
    let persistence: ProfilePersistence
    private let persistPreferences: Bool
    private let monitoringEnabled: Bool
    private var savingBlocked = false
    let connection = HelperConnection()
    let monitor = HardwareMonitor()
    private var polling: Task<Void, Never>?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var sleeping = false
    private var lastDisplayRefresh = Date.distantPast

    init(persistence: ProfilePersistence = ProfilePersistence(), preferences: Preferences = Preferences.load(), persistPreferences: Bool = true, monitoringEnabled: Bool = true) {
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
            loadError = "Could not load your profiles. The original file is preserved. \(error.localizedDescription)"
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
        guard helperConnected, let snapshot, snapshot.controlAvailability == "available",
              let temperature = snapshot.temperature, temperature > 0, temperature < 100,
              ["nominal", "fair"].contains(snapshot.thermalState), !snapshot.fans.isEmpty else { return false }
        return !isBusy && !isPreparingControl && !isRecoveringControl && ["automatic", "unmanaged", "profile", "override"].contains(lastServiceMode)
    }
    var speedLimit: Double { max(6500, profile.points.map(\.rpm).max() ?? 0, snapshot?.fans.map(\.maxRPM).max() ?? 0) }
    var currentTemperature: String {
        guard let value = snapshot?.temperature else { return "—" }
        return String(format: "%.0f%@", preferences.temperatureUnit.display(value), preferences.temperatureUnit.symbol)
    }
    var menuBarText: String {
        switch preferences.menuBarDisplay {
        case .icon: return ""
        case .temperature: return currentTemperature
        case .speed:
            guard let speed = snapshot?.fans.map(\.actualRPM).max() else { return "—" }
            return "\(Int(speed)) rpm"
        }
    }

    func select(_ id: UUID) {
        persist()
        selectedProfileID = id
        selectedPointID = profile.points.dropFirst(2).first?.id ?? profile.points.first?.id
        message = nil
    }

    func persist() {
        guard !savingBlocked else { return }
        do { try persistence.save(profiles) }
        catch { self.error = "Could not save profiles: \(error.localizedDescription)" }
    }

    func replaceProfile(_ value: FanProfile, save: Bool = true) {
        do {
            let checked = try value.validated()
            guard let index = profiles.firstIndex(where: { $0.id == checked.id }) else { return }
            profiles[index] = checked
            if save { persist() }
        } catch { self.error = error.localizedDescription }
    }

    func movePoint(_ id: UUID, temperature: Double, rpm: Double, save: Bool = false) {
        guard temperature.isFinite, rpm.isFinite else { return }
        var value = profile
        guard let index = value.points.firstIndex(where: { $0.id == id }) else { return }
        let previous = index > 0 ? value.points[index - 1] : nil
        let next = index + 1 < value.points.count ? value.points[index + 1] : nil
        value.points[index].temperature = min(next.map { $0.temperature - 1 } ?? 110, max(previous.map { $0.temperature + 1 } ?? 20, temperature.rounded()))
        value.points[index].rpm = min(next?.rpm ?? 10_000, max(previous?.rpm ?? 0, (rpm / 50).rounded() * 50))
        selectedPointID = id
        replaceProfile(value, save: save)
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
        guard profile.points.count > 2, let id = selectedPointID else { return }
        var value = profile
        value.points.removeAll { $0.id == id }
        replaceProfile(value)
        selectedPointID = value.points.first?.id
    }

    func createProfile(duplicating: Bool = false) {
        guard profiles.count < 64 else { error = "You can save up to 64 profiles."; return }
        let points = duplicating ? profile.points : FanProfile.presets[0].points
        let baseName = duplicating ? String(profile.name.prefix(30)) + " copy" : "Untitled"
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

    func deleteProfile() {
        guard profiles.count > 1 else { return }
        guard activeProfile?.id != selectedProfileID, submittedProfile?.id != selectedProfileID else { error = "Restore system automatic before deleting the running profile."; return }
        profiles.removeAll { $0.id == selectedProfileID }
        select(profiles[0].id)
        persist()
    }

    func exportProfiles() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Fanline Profiles.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try persistence.encoded(profiles).write(to: url, options: .atomic); message = "Profiles exported." }
        catch { self.error = error.localizedDescription }
    }

    func importProfiles() {
        guard !savingBlocked else {
            error = "The existing profile file could not be backed up. Export your edits and recover the profile folder before importing."
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let attributes = try url.resourceValues(forKeys: [.fileSizeKey])
            guard (attributes.fileSize ?? 0) <= 1_048_576 else { throw LibraryError.message("Profile files must be smaller than 1 MB.") }
            let imported = try persistence.decode(Data(contentsOf: url))
            guard profiles.count + imported.count <= 64 else { throw LibraryError.message("Import would exceed the limit of 64 profiles.") }
            let copies = imported.map { FanProfile(name: $0.name, points: $0.points.map { CurvePoint(temperature: $0.temperature, rpm: $0.rpm) }) }
            let combined = profiles + copies
            try persistence.save(combined)
            profiles = combined
            if let first = copies.first { select(first.id) }
            message = "Imported \(copies.count) profiles."
        } catch { self.error = error.localizedDescription }
    }

    func startMonitoring() {
        guard monitoringEnabled, polling == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        sleepObserver = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.sleeping = true
                if self.activeProfile != nil || self.overrideRPM != nil || self.isPreparingControl || self.isRecoveringControl {
                    _ = await self.restoreAutomatic(showError: false)
                }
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
                await self.refreshTelemetry()
            }
        }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.sleeping && !self.isBusy { await self.refreshTelemetry() }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func refreshTelemetry() async {
        serviceManager.refresh()
        let updateDisplay = Date().timeIntervalSince(lastDisplayRefresh) >= preferences.monitoringInterval
        if serviceManager.status == .enabled {
            do {
                // Every active session renews its independent lease every two seconds.
                let reply = try await connection.send(activeProfile != nil || overrideRPM != nil || isPreparingControl ? .heartbeat : .status)
                helperConnected = true
                consume(reply, updateSnapshot: updateDisplay)
                if updateDisplay { lastDisplayRefresh = Date() }
                hardwareError = reply.error ?? reply.snapshot?.controlReason
                return
            } catch {
                helperConnected = false
                hardwareError = "Control service unavailable. \(error.localizedDescription)"
                connection.invalidate()
                activeProfile = nil
                overrideRPM = nil
                overrideUntil = nil
                isPreparingControl = false
                isRecoveringControl = false
                submittedProfile = nil
                submittedOverrideRPM = nil
                controlTitle = "Connection lost"
            }
        } else {
            helperConnected = false
        }
        guard updateDisplay else { return }
        do {
            let value = try await monitor.snapshot()
            snapshot = value
            lastDisplayRefresh = Date()
            if serviceManager.status != .enabled {
                controlTitle = value.mode == "automatic" ? "System Automatic" : value.mode == "manual" ? "External control" : "Not controlling"
                hardwareError = value.temperature == nil ? value.controlReason : nil
            }
        } catch {
            snapshot = nil
            hardwareError = error.localizedDescription
            if serviceManager.status != .enabled { controlTitle = "Hardware unavailable" }
        }
    }

    func consume(_ reply: ServiceReply, updateSnapshot: Bool = true) {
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
    }

    func applyProfile() async {
        guard canApply else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let value = try profile.validated()
            guard !savingBlocked else { throw LibraryError.message("Profile storage needs recovery before changes can be saved. Export your edits first.") }
            try persistence.save(profiles)
            let reply = try await connection.send(.apply(value))
            consume(reply)
            if let failure = reply.error { throw LibraryError.message(failure) }
            if reply.mode == "preparing" {
                submittedProfile = value
                message = "Preparing fan control. System Automatic cancels the handoff."
                return
            }
            guard reply.mode == "profile" else { throw LibraryError.message("The service did not confirm curve control.") }
            activeProfile = value
            controlTitle = value.name
            message = "\(value.name) is now running."
        } catch { self.error = error.localizedDescription }
    }

    func setOverride(rpm: Double, duration: TimeInterval?) async {
        guard canApply else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let reply = try await connection.send(.override(rpm: rpm, duration: duration))
            consume(reply)
            if let failure = reply.error { throw LibraryError.message(failure) }
            if reply.mode == "preparing" {
                submittedOverrideRPM = rpm
                message = "Preparing fan control. The duration starts when control is confirmed."
                return
            }
            guard reply.mode == "override" else { throw LibraryError.message("The service did not confirm the requested speed.") }
            overrideRPM = rpm
            overrideUntil = reply.expiresAt
            controlTitle = "\(Int(rpm).formatted()) RPM"
            message = duration == nil ? "Temporary speed runs until stopped; safety recovery remains active." : "Temporary speed returns to System Automatic when its timer ends."
        } catch { self.error = error.localizedDescription }
    }

    @discardableResult func restoreAutomatic(showError: Bool = true) async -> Bool {
        guard helperConnected else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            let reply = try await connection.send(.automatic)
            consume(reply)
            if let failure = reply.error { throw LibraryError.message(failure) }
            guard reply.mode == "automatic" else { throw LibraryError.message("The service could not verify automatic mode.") }
            message = "Fan control returned to the system."
            return true
        } catch {
            if showError { self.error = error.localizedDescription }
            return false
        }
    }

    func shutdown() async {
        polling?.cancel()
        polling = nil
        persist()
        if activeProfile != nil || overrideRPM != nil || isPreparingControl || isRecoveringControl {
            _ = await restoreAutomatic(showError: false)
        }
        connection.invalidate()
    }
}
