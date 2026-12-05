import AppKit
import Foundation
import SwiftUI
import XCTest
@testable import Fanline
import FanlineCore
import FanlineHardware

@MainActor
final class FanlineAppTests: XCTestCase {
    private func makeProfile(
        id: UUID = UUID(),
        name: String = "Office",
        points: [(Double, Double)] = [(20, 1_000), (50, 2_000), (80, 5_000)]
    ) -> FanProfile {
        FanProfile(
            id: id,
            name: name,
            points: points.map { CurvePoint(temperature: $0.0, rpm: $0.1) }
        )
    }

    private func makeHardwareSnapshot(controlAvailability: String = "available") -> HardwareSnapshot {
        HardwareSnapshot(
            fans: [
                FanReading(id: 0, name: "Fan 1", actualRPM: 3_200, minRPM: 2_317, maxRPM: 7_826),
                FanReading(id: 1, name: "Fan 2", actualRPM: 3_300, minRPM: 2_317, maxRPM: 7_826)
            ],
            temperature: 65,
            temperatureSource: "built-in SoC die aggregate (maximum valid die reading)",
            thermalState: "nominal",
            controlAvailability: controlAvailability,
            controlReason: controlAvailability == "available"
                ? nil
                : "Fannic hardware access is read-only; control requires the authorized helper.",
            mode: controlAvailability == "available" ? "manual" : "automatic"
        )
    }

    private func makeStore(
        profiles: [FanProfile] = [],
        preferences: Preferences = Preferences()
    ) throws -> (store: AppStore, persistence: ProfilePersistence, directory: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FanlineAppTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let persistence = ProfilePersistence(directory: directory)
        try persistence.save(profiles.isEmpty ? [makeProfile()] : profiles)
        let store = AppStore(
            persistence: persistence,
            preferences: preferences,
            persistPreferences: false,
            monitoringEnabled: false
        )
        return (store, persistence, directory)
    }

    private func removeTemporaryDirectory(_ directory: URL) {
        try? FileManager.default.removeItem(at: directory)
    }

    func testInjectedPersistenceLoadsProfileAndInitialPointSelection() throws {
        let thirdPointID = UUID()
        let office = FanProfile(id: UUID(), name: "Office", points: [
            CurvePoint(temperature: 20, rpm: 1_000),
            CurvePoint(temperature: 50, rpm: 2_000),
            CurvePoint(id: thirdPointID, temperature: 80, rpm: 5_000)
        ])
        let fixture = try makeStore(profiles: [office])
        defer { removeTemporaryDirectory(fixture.directory) }

        XCTAssertEqual(fixture.store.persistence.url, fixture.directory.appendingPathComponent("profiles.json"))
        XCTAssertEqual(fixture.store.profiles, [office])
        XCTAssertEqual(fixture.store.selectedProfileID, office.id)
        XCTAssertEqual(fixture.store.selectedPointID, thirdPointID)
        XCTAssertEqual(try fixture.persistence.load(), [office])
    }

    func testCreateDuplicateRenameAndDeleteRoundTripThroughPersistence() async throws {
        let office = makeProfile()
        let fixture = try makeStore(profiles: [office])
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store

        store.createProfile(duplicating: true)
        XCTAssertEqual(store.profiles.count, 2)
        let duplicate = store.profile
        XCTAssertEqual(duplicate.name, "Office copy")
        XCTAssertNotEqual(duplicate.id, office.id)
        XCTAssertNotEqual(duplicate.points.map(\.id), office.points.map(\.id))

        store.rename("  Quiet office  ")
        XCTAssertEqual(store.profile.name, "Quiet office")
        XCTAssertEqual(try fixture.persistence.load(), store.profiles)

        await store.deleteProfile()
        XCTAssertEqual(store.profiles, [office])
        XCTAssertEqual(store.selectedProfileID, office.id)
        XCTAssertEqual(try fixture.persistence.load(), [office])
    }

    func testCreateProfileUsesBalancedTemplateAndCapsLibraryAt64() throws {
        let office = makeProfile()
        let fixture = try makeStore(profiles: [office])
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store

        store.createProfile()
        XCTAssertEqual(store.profile.name, "Untitled")
        XCTAssertEqual(store.profile.points.map(\.temperature), FanProfile.presets[0].points.map(\.temperature))
        XCTAssertEqual(store.profile.points.map(\.rpm), FanProfile.presets[0].points.map(\.rpm))

        let cappedProfiles = (0..<64).map { index in
            makeProfile(id: UUID(), name: "Profile \(index)")
        }
        let cappedFixture = try makeStore(profiles: cappedProfiles)
        defer { removeTemporaryDirectory(cappedFixture.directory) }
        cappedFixture.store.createProfile()
        XCTAssertEqual(cappedFixture.store.profiles.count, 64)
        XCTAssertEqual(cappedFixture.store.error, "You can save up to 64 profiles.")
    }

    func testDeleteNonSelectedProfileByIDKeepsSelectionAndActiveProfileIntact() async throws {
        let office = makeProfile(name: "Office")
        let travel = makeProfile(name: "Travel")
        let quiet = makeProfile(name: "Quiet")
        let fixture = try makeStore(profiles: [office, travel, quiet])
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store
        store.select(office.id)
        store.activeProfile = office

        await store.deleteProfile(id: travel.id)

        XCTAssertEqual(store.profiles.map(\.id), [office.id, quiet.id])
        XCTAssertEqual(store.selectedProfileID, office.id)
        XCTAssertEqual(store.activeProfile?.id, office.id)
        XCTAssertEqual(try fixture.persistence.load().map(\.id), [office.id, quiet.id])
    }

    func testMovePointClampsToNeighborsAndPersistsWhenRequested() throws {
        let firstID = UUID()
        let middleID = UUID()
        let lastID = UUID()
        let profile = FanProfile(id: UUID(), name: "Office", points: [
            CurvePoint(id: firstID, temperature: 20, rpm: 1_000),
            CurvePoint(id: middleID, temperature: 50, rpm: 2_000),
            CurvePoint(id: lastID, temperature: 80, rpm: 5_000)
        ])
        let fixture = try makeStore(profiles: [profile])
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store

        store.movePoint(middleID, temperature: -50, rpm: -100, save: true)
        XCTAssertEqual(store.profile.points[1].temperature, 21)
        XCTAssertEqual(store.profile.points[1].rpm, 1_000)
        XCTAssertEqual(try fixture.persistence.load(), store.profiles)

        store.movePoint(middleID, temperature: 999, rpm: 99_999)
        XCTAssertEqual(store.profile.points[1].temperature, 79)
        XCTAssertEqual(store.profile.points[1].rpm, 5_000)

        store.movePoint(firstID, temperature: -999, rpm: -999, save: false)
        XCTAssertEqual(store.profile.points[0].temperature, 20)
        XCTAssertEqual(store.profile.points[0].rpm, 0)
        store.movePoint(lastID, temperature: 999, rpm: 99_999, save: false)
        XCTAssertEqual(store.profile.points[2].temperature, 110)
        XCTAssertEqual(store.profile.points[2].rpm, 10_000)

        let beforeInvalidMove = store.profile
        store.movePoint(middleID, temperature: .nan, rpm: 3_000)
        XCTAssertEqual(store.profile, beforeInvalidMove)
    }

    func testAddAndRemovePointKeepsProfileValidAndSelectionCoherent() throws {
        let profile = makeProfile(points: [(20, 0), (30, 1_000), (90, 5_000)])
        let fixture = try makeStore(profiles: [profile])
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store

        store.addPoint()
        XCTAssertEqual(store.profile.points.count, 4)
        XCTAssertNotNil(store.selectedPointID)
        XCTAssertEqual(store.profile.points.map(\.temperature), [20, 30, 60, 90])
        XCTAssertEqual(store.profile.rpm(at: 60), 3_000, accuracy: 0.000_001)
        XCTAssertNoThrow(try store.profile.validated())

        store.removePoint()
        XCTAssertEqual(store.profile.points.count, 3)
        XCTAssertEqual(store.selectedPointID, store.profile.points[2].id)
        XCTAssertNoThrow(try store.profile.validated())

        store.select(store.profile.points.last!.id)
        store.removePoint()
        XCTAssertEqual(store.profile.points.count, 2)
        store.removePoint()
        XCTAssertEqual(store.profile.points.count, 2)
    }

    func testExplicitPointEditsRejectInvalidValuesWithoutClampingAndUsePointID() throws {
        let firstID = UUID()
        let insertedID: UUID
        let profile = FanProfile(name: "Office", points: [
            CurvePoint(id: firstID, temperature: 20, rpm: 1_000),
            CurvePoint(temperature: 50, rpm: 2_000),
            CurvePoint(temperature: 80, rpm: 5_000)
        ])
        let fixture = try makeStore(profiles: [profile])
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store

        insertedID = try store.insertPoint(temperature: 60, rpm: 2_500)
        XCTAssertEqual(store.profile.points.first(where: { $0.id == insertedID })?.temperature, 60)
        let beforeInvalidUpdate = store.profile
        XCTAssertThrowsError(try store.updatePoint(id: insertedID, temperature: 120, rpm: 3_000))
        XCTAssertEqual(store.profile, beforeInvalidUpdate)
        XCTAssertNil(store.error, "Inline table validation must not set the global alert.")

        try store.updatePoint(id: insertedID, temperature: 65, rpm: 3_000)
        store.selectedPointID = firstID
        try store.removePoint(id: insertedID)
        XCTAssertNil(store.profile.points.first(where: { $0.id == insertedID }))
        XCTAssertEqual(store.selectedPointID, firstID)
        XCTAssertEqual(try fixture.persistence.load(), store.profiles)
    }

    func testMovePointPreservesSubDegreeTemperatureForRPMStepsAndNarrowIntervals() throws {
        let middleID = UUID()
        let middleTemperature = 50.4
        let profile = FanProfile(name: "Fine curve", points: [
            CurvePoint(temperature: 50, rpm: 1_000),
            CurvePoint(id: middleID, temperature: middleTemperature, rpm: 2_000),
            CurvePoint(temperature: 50.8, rpm: 3_000)
        ])
        let fixture = try makeStore(profiles: [profile])
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store

        store.movePoint(middleID, temperature: middleTemperature, rpm: 2_600)
        XCTAssertEqual(store.profile.points[1].temperature, middleTemperature)
        XCTAssertEqual(store.profile.points[1].rpm, 2_600)

        store.movePoint(middleID, temperature: 60, rpm: 2_800)
        XCTAssertEqual(store.profile.points[1].temperature, middleTemperature)
        XCTAssertEqual(store.profile.points[1].rpm, 2_800)
        XCTAssertNoThrow(try store.profile.validated())
    }

    func testCurveTableDraftUsesFahrenheitAndRetainsInvalidInputUntilCorrected() throws {
        let middleID = UUID()
        let profile = FanProfile(name: "Office", points: [
            CurvePoint(temperature: 20, rpm: 1_000),
            CurvePoint(id: middleID, temperature: 50.5, rpm: 2_000),
            CurvePoint(temperature: 80, rpm: 5_000)
        ])
        var preferences = Preferences()
        preferences.temperatureUnit = .fahrenheit
        let fixture = try makeStore(profiles: [profile], preferences: preferences)
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store
        let draft = CurveTableDraft()
        draft.synchronize(with: store)
        XCTAssertEqual(draft.row(id: middleID)?.temperatureText, "122.9")

        draft.setTemperature("250", for: middleID)
        XCTAssertFalse(draft.commit(in: store))
        XCTAssertEqual(store.profile, profile)
        XCTAssertEqual(draft.row(id: middleID)?.temperatureText, "250")
        XCTAssertNotNil(draft.row(id: middleID)?.temperatureError)
        XCTAssertNil(store.error)

        draft.setTemperature("149", for: middleID)
        draft.setRPM("2,500", for: middleID)
        XCTAssertFalse(draft.commit(in: store), "The parser must reject trailing or grouping text instead of accepting a numeric prefix.")
        XCTAssertEqual(store.profile, profile)
        draft.setRPM("2500", for: middleID)
        XCTAssertTrue(draft.commit(in: store))
        XCTAssertEqual(store.profile.points[1].temperature, 65, accuracy: 0.000_001)
        XCTAssertEqual(store.profile.points[1].rpm, 2_500)
    }

    func testCurveTableDraftPreservesFractionalTemperatureOnRPMOnlyEdit() throws {
        let middleID = UUID()
        let profile = FanProfile(name: "Office", points: [
            CurvePoint(temperature: 20, rpm: 1_000),
            CurvePoint(id: middleID, temperature: 50.5, rpm: 2_000),
            CurvePoint(temperature: 80, rpm: 5_000)
        ])
        let fixture = try makeStore(profiles: [profile])
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store
        let draft = CurveTableDraft()
        draft.synchronize(with: store)
        draft.setRPM("2250", for: middleID)

        XCTAssertTrue(draft.commit(in: store))
        XCTAssertEqual(store.profile.points[1].temperature, 50.5)
        XCTAssertEqual(store.profile.points[1].rpm, 2_250)
    }

    func testCurveTableNewPointValidationStaysOnThePendingRow() throws {
        let profile = FanProfile(name: "Office", points: [
            CurvePoint(temperature: 20, rpm: 1_000),
            CurvePoint(temperature: 50, rpm: 2_000),
            CurvePoint(temperature: 80, rpm: 5_000)
        ])
        let fixture = try makeStore(profiles: [profile])
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store
        let draft = CurveTableDraft()
        draft.synchronize(with: store)
        draft.beginAdding()
        draft.setNewTemperature("60")
        draft.setNewRPM("6000")

        XCTAssertFalse(draft.commit(in: store))
        XCTAssertNil(draft.row(id: profile.points[2].id)?.rpmError)
        XCTAssertNotNil(draft.newPoint?.rpmError)
        XCTAssertEqual(store.profile, profile)

        draft.setNewRPM("2500")
        XCTAssertTrue(draft.commit(in: store))
        XCTAssertEqual(store.profile.points.map(\.temperature), [20, 50, 60, 80])
        XCTAssertEqual(store.profile.points[2].rpm, 2_500)
    }

    func testCurveTableBlankConfirmationAndPartialRowKeepInputSafe() throws {
        let fixture = try makeStore()
        defer { removeTemporaryDirectory(fixture.directory) }
        let draft = CurveTableDraft()
        draft.synchronize(with: fixture.store)
        draft.beginAdding()
        XCTAssertFalse(draft.commit(in: fixture.store, discardEmptyNewPoint: false))
        XCTAssertNotNil(draft.newPoint?.temperatureError)
        XCTAssertTrue(draft.commit(in: fixture.store))
        XCTAssertNil(draft.newPoint)
        draft.beginAdding()
        draft.setNewTemperature("60")
        XCTAssertFalse(draft.commit(in: fixture.store))
        XCTAssertEqual(draft.newPoint?.temperatureText, "60")
        XCTAssertNotNil(draft.newPoint?.rpmError)
        XCTAssertEqual(fixture.store.profile.points.count, 3)
    }

    func testCurveTableReloadsGraphEditsAndRejectsTrailingText() throws {
        let fixture = try makeStore()
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store
        let id = store.profile.points[1].id
        let draft = CurveTableDraft()
        draft.synchronize(with: store)
        draft.setRPM("2500abc", for: id)
        XCTAssertFalse(draft.commit(in: store))
        XCTAssertEqual(store.profile.points[1].rpm, 2000)
        draft.setRPM("2500", for: id)
        XCTAssertTrue(draft.commit(in: store))
        store.movePoint(id, temperature: 55, rpm: 2600, save: true)
        draft.synchronize(with: store)
        XCTAssertEqual(draft.row(id: id)?.temperatureText, "55")
        XCTAssertEqual(draft.row(id: id)?.rpmText, "2600")
    }

    func testCurveTableCapturedDraftCannotWriteIntoAnotherProfile() throws {
        let old = makeProfile(name: "First")
        let next = makeProfile(name: "Second")
        let fixture = try makeStore(profiles: [old, next])
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store
        let draft = CurveTableDraft()
        draft.synchronize(with: store)
        draft.setRPM("2500", for: old.points[1].id)
        store.select(next.id)
        XCTAssertTrue(draft.commit(in: store))
        XCTAssertEqual(store.profile, next)
        XCTAssertEqual(store.profiles[0].points[1].rpm, 2500)
        draft.synchronize(with: store)
        XCTAssertEqual(draft.profileID, next.id)
        XCTAssertEqual(draft.rows.map(\.id), next.points.map(\.id))
    }

    func testProfilePersistenceEncodesAndDecodesVersionedImportData() throws {
        let profiles = [makeProfile(), makeProfile(name: "Travel")]
        let fixture = try makeStore(profiles: profiles)
        defer { removeTemporaryDirectory(fixture.directory) }

        let encoded = try fixture.persistence.encoded(profiles)
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertTrue(text.contains("\"version\""))
        XCTAssertTrue(text.contains("\"profiles\""))
        XCTAssertEqual(try fixture.persistence.decode(encoded), profiles)

        let wrongVersion = Data(#"{"version":2,"profiles":[]}"#.utf8)
        XCTAssertThrowsError(try fixture.persistence.decode(wrongVersion)) { error in
            XCTAssertTrue(error.localizedDescription.contains("unsupported") || error.localizedDescription.contains("version"))
        }

        let oversized = Data(repeating: 0, count: ProfileDocument.maximumEncodedSize + 1)
        XCTAssertThrowsError(try fixture.persistence.decode(oversized)) { error in
            XCTAssertTrue(error.localizedDescription.contains("1 MB"))
        }
    }

    func testInvalidProfileLoadCreatesRecoveryCopyAndLeavesOriginalUntouched() throws {
        let fixture = try makeStore()
        defer { removeTemporaryDirectory(fixture.directory) }
        let invalidData = Data(#"{"version":2,"profiles":[]}"#.utf8)
        try invalidData.write(to: fixture.persistence.url, options: .atomic)

        XCTAssertThrowsError(try fixture.persistence.load())
        XCTAssertEqual(try Data(contentsOf: fixture.persistence.url), invalidData)
        let siblings = try FileManager.default.contentsOfDirectory(
            at: fixture.directory,
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(siblings.filter { $0.lastPathComponent.hasPrefix("profiles-recovery-") }.count, 1)
    }

    func testPreparingControlDisablesApplyUntilProfileConfirmation() throws {
        let fixture = try makeStore()
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store
        let snapshot = makeHardwareSnapshot()
        store.snapshot = snapshot
        store.helperConnected = true

        XCTAssertTrue(store.canApply)
        store.consume(ServiceReply(snapshot: snapshot, mode: "preparing"))
        XCTAssertTrue(store.isPreparingControl)
        XCTAssertFalse(store.canApply)
        XCTAssertEqual(store.controlTitle, "Preparing control…")

        store.consume(ServiceReply(snapshot: snapshot, mode: "profile", activeProfileID: store.profile.id))
        XCTAssertFalse(store.isPreparingControl)
        XCTAssertEqual(store.activeProfile?.id, store.profile.id)
        XCTAssertTrue(store.canApply)
    }

    func testPreparingControlExitsForAutomaticAndFailureReplies() throws {
        let fixture = try makeStore()
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store
        let snapshot = makeHardwareSnapshot()
        store.snapshot = snapshot
        store.helperConnected = true

        store.consume(ServiceReply(snapshot: snapshot, mode: "preparing"))
        store.consume(ServiceReply(snapshot: snapshot, mode: "automatic"))
        XCTAssertFalse(store.isPreparingControl)
        XCTAssertNil(store.activeProfile)
        XCTAssertEqual(store.controlTitle, "System Automatic")

        store.consume(ServiceReply(snapshot: snapshot, mode: "preparing"))
        store.consume(ServiceReply(snapshot: snapshot, mode: "unavailable", error: "handoff failed"))
        XCTAssertFalse(store.isPreparingControl)
        XCTAssertNil(store.activeProfile)
        XCTAssertEqual(store.controlTitle, "Control unavailable")
        XCTAssertFalse(store.canApply)
    }

    func testRecoveryAndMissingTelemetryCannotOfferNewControl() throws {
        let fixture = try makeStore()
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store
        let snapshot = makeHardwareSnapshot()
        store.helperConnected = true
        store.consume(ServiceReply(snapshot: snapshot, mode: "recovering", error: "retrying automatic restore"))
        XCTAssertTrue(store.isRecoveringControl)
        XCTAssertFalse(store.canApply)
        XCTAssertEqual(store.controlTitle, "Restoring automatic…")
        store.consume(ServiceReply(snapshot: snapshot, mode: "automatic"))
        XCTAssertFalse(store.isRecoveringControl)
        XCTAssertTrue(store.canApply)
        store.consume(ServiceReply(mode: "unavailable", error: "no sample"), updateSnapshot: false)
        XCTAssertNil(store.snapshot)
        XCTAssertFalse(store.canApply)
    }

    func testReadOnlySnapshotCannotApplyEvenWithHealthyTelemetry() throws {
        let fixture = try makeStore()
        defer { removeTemporaryDirectory(fixture.directory) }
        let store = fixture.store
        store.snapshot = makeHardwareSnapshot(controlAvailability: "readOnly")
        store.helperConnected = true

        XCTAssertFalse(store.canApply)
    }

    func testPreferencesDecodeAppliesAllowedValuesAndSafeFallbacks() throws {
        let suiteName = "FanlineAppTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let key = "preferences.v1"

        var valid = Preferences()
        valid.temperatureUnit = .fahrenheit
        valid.menuBarDisplay = .speed
        valid.monitoringInterval = 10
        valid.defaultDuration = 3_600
        defaults.set(try JSONEncoder().encode(valid), forKey: key)
        XCTAssertEqual(Preferences.load(from: defaults), valid)

        var invalid = valid
        invalid.monitoringInterval = 99
        invalid.defaultDuration = 99
        defaults.set(try JSONEncoder().encode(invalid), forKey: key)
        let recovered = Preferences.load(from: defaults)
        XCTAssertEqual(recovered.temperatureUnit, .fahrenheit)
        XCTAssertEqual(recovered.menuBarDisplay, .speed)
        XCTAssertEqual(recovered.monitoringInterval, 2)
        XCTAssertEqual(recovered.defaultDuration, 900)

        defaults.set(Data([0x00, 0x01]), forKey: key)
        XCTAssertEqual(Preferences.load(from: defaults), Preferences())
    }

    func testLegacyPreferencesKeepExistingValuesWhenAddingVisibility() throws {
        let legacy = Data(#"{"temperatureUnit":"Fahrenheit","menuBarDisplay":"Fan speed","monitoringInterval":10,"defaultDuration":3600}"#.utf8)
        let preferences = try JSONDecoder().decode(Preferences.self, from: legacy)
        XCTAssertEqual(preferences.appVisibility, .menuBarAndDock)
        XCTAssertEqual(preferences.temperatureUnit, .fahrenheit)
        XCTAssertEqual(preferences.menuBarDisplay, .speed)
        XCTAssertEqual(preferences.monitoringInterval, 10)
        XCTAssertEqual(preferences.defaultDuration, 3600)
    }

    func testVisibilityModesPersistAndExposeExpectedSurfaces() throws {
        let suiteName = "FanlineVisibilityTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        for mode in AppVisibility.allCases {
            var preferences = Preferences()
            preferences.appVisibility = mode
            preferences.temperatureUnit = .fahrenheit
            preferences.save(to: defaults)
            XCTAssertEqual(Preferences.load(from: defaults), preferences)
        }
        XCTAssertTrue(AppVisibility.menuBarAndDock.showsDock)
        XCTAssertTrue(AppVisibility.menuBarAndDock.showsMenuBar)
        XCTAssertFalse(AppVisibility.menuBarOnly.showsDock)
        XCTAssertTrue(AppVisibility.menuBarOnly.showsMenuBar)
        XCTAssertFalse(AppVisibility.hidden.showsDock)
        XCTAssertFalse(AppVisibility.hidden.showsMenuBar)
    }

    func testReopenRestoresMainWindowWithoutChangingHiddenPreference() throws {
        let fixture = try makeStore()
        defer { removeTemporaryDirectory(fixture.directory); AppDelegate.store = nil }
        fixture.store.preferences.appVisibility = .hidden
        AppDelegate.store = fixture.store
        let delegate = AppDelegate()
        var openCount = 0
        delegate.openMainWindow = { openCount += 1 }
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false))
        XCTAssertEqual(openCount, 1)
        XCTAssertEqual(fixture.store.preferences.appVisibility, .hidden)
    }

    func testMainAndSettingsViewsRenderOffscreen() throws {
        // Keep this fixture aligned with the shipped visual profile.  Other
        // tests intentionally use small custom curves to exercise editing.
        let fixture = try makeStore(profiles: FanProfile.presets)
        defer { removeTemporaryDirectory(fixture.directory) }
        fixture.store.snapshot = makeHardwareSnapshot(controlAvailability: "readOnly")
        fixture.store.helperConnected = false
        fixture.store.controlTitle = "System Automatic"
        let application = NSApplication.shared
        application.appearance = NSAppearance(named: .aqua)

        let renderDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: renderDirectory, withIntermediateDirectories: true)

        let mainData = try renderPNG(
            rootView: ZStack {
                Color(nsColor: .windowBackgroundColor)
                ContentView(store: fixture.store)
            }.frame(width: MainWindowLayout.width, height: MainWindowLayout.height),
            size: NSSize(width: MainWindowLayout.width, height: MainWindowLayout.height),
            to: renderDirectory.appendingPathComponent("render-main.png")
        )
        application.appearance = NSAppearance(named: .darkAqua)
        let darkMainData = try renderPNG(
            rootView: ZStack {
                Color(nsColor: .windowBackgroundColor)
                ContentView(store: fixture.store)
            }.frame(width: MainWindowLayout.width, height: MainWindowLayout.height),
            size: NSSize(width: MainWindowLayout.width, height: MainWindowLayout.height),
            to: renderDirectory.appendingPathComponent("render-main-dark.png")
        )
        application.appearance = NSAppearance(named: .aqua)
        let settingsData = try renderPNG(
            rootView: ZStack {
                Color(nsColor: .windowBackgroundColor)
                SettingsView(store: fixture.store)
            }.frame(width: SettingsWindowLayout.width, height: SettingsWindowLayout.height),
            size: NSSize(width: SettingsWindowLayout.width, height: SettingsWindowLayout.height),
            styleMask: [.titled, .closable],
            to: renderDirectory.appendingPathComponent("render-settings.png")
        )
        fixture.store.settingsSection = .control
        let controlSettingsData = try renderPNG(
            rootView: ZStack {
                Color(nsColor: .windowBackgroundColor)
                SettingsView(store: fixture.store)
            }.frame(width: SettingsWindowLayout.width, height: SettingsWindowLayout.height),
            size: NSSize(width: SettingsWindowLayout.width, height: SettingsWindowLayout.height),
            styleMask: [.titled, .closable],
            to: renderDirectory.appendingPathComponent("render-settings-control.png")
        )
        XCTAssertGreaterThan(mainData, 0)
        XCTAssertGreaterThan(darkMainData, 0)
        XCTAssertGreaterThan(settingsData, 0)
        XCTAssertGreaterThan(controlSettingsData, 0)
    }

    private func renderPNG<Content: SwiftUI.View>(
        rootView: Content,
        size: NSSize,
        styleMask: NSWindow.StyleMask = .borderless,
        to url: URL
    ) throws -> Int {
        let hostingView = NSHostingView(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: styleMask,
            backing: .buffered,
            defer: true
        )
        window.contentView = hostingView
        hostingView.frame = NSRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        hostingView.layoutSubtreeIfNeeded()
        // SwiftUI resolves GeometryReader dimensions in a second pass during
        // an offscreen host layout.
        hostingView.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        hostingView.layoutSubtreeIfNeeded()
        guard let bitmap = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else {
            throw RenderError.cannotCreateBitmap
        }
        hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw RenderError.cannotEncodePNG
        }
        try data.write(to: url, options: .atomic)
        return data.count
    }

    private enum RenderError: Error {
        case cannotCreateBitmap
        case cannotEncodePNG
    }
}
