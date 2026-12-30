import Combine
import CoreLocation
import SwiftData
import SwiftUI
import XCTest
@testable import Milehound

/// A recording saves every 10 GPS points. Views of completed trips must sit those saves out, and
/// must still reload on every save that could change them.
@MainActor
final class RecordingSaveReloadTests: XCTestCase {
    private final class Counter { var filtered = 0; var every = 0 }

    private struct Probe: View {
        let counter: Counter
        var body: some View {
            Color.clear
                .onStoreSave(ignoresRecordingBatches: true) { counter.filtered += 1 }
                .onStoreSave { counter.every += 1 }
        }
    }

    private var container: ModelContainer!
    private var context: ModelContext!
    private var locationService: LocationService!
    private var service: TripRecordingService!
    private var counter: Counter!
    private var window: UIWindow!
    private var fixIndex = 0

    override func setUp() async throws {
        try await super.setUp()
        container = try ModelContainerFactory.makeInMemory()
        context = container.mainContext
        // Only the saves a test asks for; autosave timing would make the counts drift.
        context.autosaveEnabled = false
        locationService = LocationService()
        service = TripRecordingService(
            locationService: locationService,
            settings: AppSettings(
                userDefaults: UserDefaults(suiteName: "test.milehound.savereload.\(UUID().uuidString)")!
            )
        )
        service.configure(modelContext: context)
        counter = Counter()
        fixIndex = 0
    }

    override func tearDown() async throws {
        if service.state.isActiveSession { service.discardActiveRecordingSession() }
        window?.isHidden = true
        window = nil
        service = nil
        locationService = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    func testGPSBatchesDoNotReloadButStillReachTheStore() async throws {
        XCTAssertTrue(service.startManualRecording())
        let tripID = try XCTUnwrap(service.activeTripID)
        await host(injectingService: true)

        await drive(points: 30)

        XCTAssertGreaterThanOrEqual(counter.every, 3, "the batches must have been saved")
        XCTAssertEqual(counter.filtered, 0, "a GPS batch cannot change a list of completed trips")
        // The route is complete, in memory for the live map and in the store for the finished one.
        XCTAssertEqual(service.liveBreadcrumbCoordinates.count, 30)
        let stored = try ModelContext(container).fetch(FetchDescriptor<Trip>()).first { $0.id == tripID }
        XCTAssertEqual(stored?.points.count, 30)
    }

    func testFinishingTheRecordingReloads() async throws {
        XCTAssertTrue(service.startManualRecording())
        await host(injectingService: true)
        await drive(points: 10)
        XCTAssertEqual(counter.filtered, 0)

        service.stopManualRecording()

        XCTAssertGreaterThanOrEqual(counter.filtered, 1, "the new trip has to appear in the list")
        XCTAssertNil(service.liveTripPersistentID)
    }

    func testDiscardingTheRecordingReloads() async throws {
        XCTAssertTrue(service.startManualRecording())
        await host(injectingService: true)
        await drive(points: 10)

        service.discardActiveRecordingSession()

        XCTAssertGreaterThanOrEqual(counter.filtered, 1)
    }

    func testEditSavedTogetherWithABatchReloads() async throws {
        let finished = insertFinishedTrip()
        try context.save()
        XCTAssertTrue(service.startManualRecording())
        await host(injectingService: true)

        await drive(points: 5)
        finished.note = "edited mid-drive"
        await drive(points: 5)

        XCTAssertEqual(counter.every, 1, "the edit must share the batch's save")
        XCTAssertEqual(counter.filtered, 1)
    }

    func testDeletionSavedTogetherWithABatchReloads() async throws {
        let finished = insertFinishedTrip()
        try context.save()
        XCTAssertTrue(service.startManualRecording())
        await host(injectingService: true)

        await drive(points: 5)
        context.delete(finished)
        await drive(points: 5)

        XCTAssertEqual(counter.every, 1, "the deletion must share the batch's save")
        XCTAssertEqual(counter.filtered, 1, "a row for a deleted trip is a crash")
    }

    func testPointsAddedToAnotherTripReload() async throws {
        let finished = insertFinishedTrip()
        try context.save()
        XCTAssertTrue(service.startManualRecording())
        await host(injectingService: true)

        finished.distanceMeters += 1
        context.insert(TripPoint(timestamp: Date(), latitude: 38, longitude: 27, sequence: 0, trip: finished))
        try context.save()

        XCTAssertEqual(counter.filtered, 1)
    }

    func testWithoutARecordingServiceEverySaveReloads() async throws {
        XCTAssertTrue(service.startManualRecording())
        await host(injectingService: false)

        await drive(points: 10)

        XCTAssertGreaterThanOrEqual(counter.every, 1)
        XCTAssertEqual(counter.filtered, counter.every)
    }

    func testUnreadableNotificationIsNotTreatedAsABatch() {
        XCTAssertNil(StoreSaveChanges(Notification(name: ModelContext.didSave)))
        XCTAssertNil(StoreSaveChanges(inserted: [], updated: [], deleted: []).recordingBatchTripID)
    }

    // MARK: Helpers

    private func host(injectingService: Bool) async {
        let root = injectingService
            ? AnyView(Probe(counter: counter).environment(service))
            : AnyView(Probe(counter: counter))
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.rootViewController = UIHostingController(rootView: root)
        window.isHidden = false
        window.layoutIfNeeded()
        // `onReceive` subscribes when the view is installed.
        try? await Task.sleep(for: .milliseconds(100))
    }

    private func insertFinishedTrip() -> Trip {
        let trip = Trip(startedAt: Date().addingTimeInterval(-7200))
        trip.endedAt = Date().addingTimeInterval(-3600)
        trip.distanceMeters = 1000
        context.insert(trip)
        return trip
    }

    /// One fix a second at 15 m/s, due north.
    private func drive(points: Int) async {
        let base = Date()
        for _ in 0..<points {
            let location = CLLocation(
                coordinate: CLLocationCoordinate2D(
                    latitude: 38.4237 + Double(fixIndex) * 15 / 111_320,
                    longitude: 27.1428
                ),
                altitude: 0,
                horizontalAccuracy: 5,
                verticalAccuracy: 10,
                course: 0,
                courseAccuracy: 5,
                speed: 15,
                speedAccuracy: 0.5,
                timestamp: base.addingTimeInterval(Double(fixIndex))
            )
            fixIndex += 1
            locationService.onLocationUpdate?(location)
            for _ in 0..<5 { await Task.yield() }
        }
    }
}
