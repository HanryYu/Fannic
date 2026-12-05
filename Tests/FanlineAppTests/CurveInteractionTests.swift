import XCTest
import FanlineCore
import FanlineHardware
@testable import Fanline

@MainActor final class CurveInteractionTests: XCTestCase {
    private func makeStore() -> (AppStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (AppStore(persistence: ProfilePersistence(directory: directory), persistPreferences: false, monitoringEnabled: false), directory)
    }

    func testPointerPicksTheNearestPointWithinReach() {
        let first = UUID(), second = UUID(), third = UUID()
        let candidates = [
            (id: first, position: CGPoint(x: 100, y: 200)),
            (id: second, position: CGPoint(x: 118, y: 200)),
            (id: third, position: CGPoint(x: 400, y: 80))
        ]
        XCTAssertEqual(CurveHitTest.nearest(candidates, to: CGPoint(x: 100, y: 200)), first)
        XCTAssertEqual(CurveHitTest.nearest(candidates, to: CGPoint(x: 108, y: 201)), first)
        XCTAssertEqual(CurveHitTest.nearest(candidates, to: CGPoint(x: 110, y: 200)), second)
        XCTAssertEqual(CurveHitTest.nearest(candidates, to: CGPoint(x: 404, y: 90)), third)
        XCTAssertEqual(CurveHitTest.nearest(candidates, to: CGPoint(x: 400, y: 80 + CurveHitTest.radius)), third)
        XCTAssertNil(CurveHitTest.nearest(candidates, to: CGPoint(x: 400, y: 81 + CurveHitTest.radius)))
        XCTAssertNil(CurveHitTest.nearest(candidates, to: CGPoint(x: 250, y: 140)))
        XCTAssertNil(CurveHitTest.nearest([], to: .zero))
    }

    func testSelectionFollowsEachChosenPoint() {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        for point in store.profile.points.reversed() {
            store.selectedPointID = point.id
            XCTAssertEqual(store.selectedPoint, point)
        }
        store.selectedPointID = nil
        XCTAssertNil(store.selectedPoint)
    }

    func testRemovingTheSelectedPointSelectsTheOneInItsPlace() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let points = store.profile.points
        store.selectedPointID = points[2].id
        try store.removePoint(id: points[2].id)
        XCTAssertEqual(store.selectedPointID, points[3].id)
        store.selectedPointID = points[4].id
        try store.removePoint(id: points[4].id)
        XCTAssertEqual(store.selectedPointID, points[3].id)
        store.selectedPointID = points[0].id
        store.removePoint()
        XCTAssertEqual(store.selectedPointID, points[1].id)
        XCTAssertEqual(store.profile.points.map(\.id), [points[1].id, points[3].id])
    }

    func testAdjacentPointSelectionStopsAtTheEnds() {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let points = store.profile.points
        store.selectedPointID = points[3].id
        store.selectAdjacentPoint(1)
        XCTAssertEqual(store.selectedPointID, points[4].id)
        store.selectAdjacentPoint(1)
        XCTAssertEqual(store.selectedPointID, points[4].id)
        for _ in 0..<6 { store.selectAdjacentPoint(-1) }
        XCTAssertEqual(store.selectedPointID, points[0].id)
        store.selectedPointID = nil
        store.selectAdjacentPoint(-1)
        XCTAssertEqual(store.selectedPointID, points[0].id)
    }

    func testTelemetryHistoryKeepsARecentWindow() {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(store.history.isEmpty)
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let fans = [
            FanReading(id: 0, name: "Fan 1", actualRPM: 1200, minRPM: 1200, maxRPM: 6000),
            FanReading(id: 1, name: "Fan 2", actualRPM: 2500, minRPM: 1200, maxRPM: 6000)
        ]
        store.recordTelemetry(HardwareSnapshot(fans: fans, temperature: 50), at: start)
        store.recordTelemetry(HardwareSnapshot(temperature: nil), at: start.addingTimeInterval(100))
        XCTAssertEqual(store.history, [
            TelemetrySample(time: start, temperature: 50, rpm: 2500),
            TelemetrySample(time: start.addingTimeInterval(100), temperature: nil, rpm: nil)
        ])
        store.recordTelemetry(HardwareSnapshot(temperature: 60), at: start.addingTimeInterval(AppStore.historyWindow + 1))
        XCTAssertEqual(store.history.map(\.time), [start.addingTimeInterval(100), start.addingTimeInterval(AppStore.historyWindow + 1)])
    }

    func testAssigningANewSnapshotRecordsOneSample() {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let snapshot = HardwareSnapshot(temperature: 42)
        store.snapshot = snapshot
        store.snapshot = snapshot
        XCTAssertEqual(store.history.count, 1)
        XCTAssertEqual(store.history.first?.temperature, 42)
        store.snapshot = nil
        XCTAssertEqual(store.history.count, 1)
    }

    func testSystemAutomaticNeedsReadingsAndNoCustomControl() {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertFalse(store.systemAutomaticActive)
        store.snapshot = HardwareSnapshot(temperature: 40, mode: "automatic")
        XCTAssertTrue(store.systemAutomaticActive)
        store.snapshot = HardwareSnapshot(temperature: 40, mode: "manual")
        XCTAssertFalse(store.systemAutomaticActive)
        store.snapshot = HardwareSnapshot(temperature: 40, mode: "system")
        XCTAssertTrue(store.systemAutomaticActive)
        store.activeProfile = store.profile
        XCTAssertFalse(store.systemAutomaticActive)
        store.activeProfile = nil
        store.overrideRPM = 3000
        XCTAssertFalse(store.systemAutomaticActive)
    }
}
