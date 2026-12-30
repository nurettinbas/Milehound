import CoreLocation
import SwiftData
import XCTest
@testable import Milehound

@MainActor
final class PlaceMatchingServiceTests: XCTestCase {
    func testMatchPlacesAssignsStartAndEndNames() {
        let trip = PreviewData.sampleTrip
        let office = SavedPlace(
            name: "Office",
            latitude: trip.endCoordinate!.latitude,
            longitude: trip.endCoordinate!.longitude,
            radiusMeters: 300
        )
        let home = SavedPlace(
            name: "Home",
            latitude: trip.startCoordinate!.latitude,
            longitude: trip.startCoordinate!.longitude,
            radiusMeters: 300
        )

        PlaceMatchingService.matchPlaces(for: trip, places: [home, office])

        XCTAssertEqual(trip.startPlaceName, "Home")
        XCTAssertEqual(trip.endPlaceName, "Office")
    }

    func testPrivacyDisplayNameWithinRadius() {
        let home = SavedPlace(
            name: "Home",
            latitude: 41.0,
            longitude: 29.0,
            radiusMeters: 200,
            kind: .home,
            isPrivacyZone: true
        )
        let coordinate = CLLocationCoordinate2D(latitude: 41.0005, longitude: 29.0005)

        let displayName = PlaceMatchingService.privacyDisplayName(
            for: coordinate,
            places: [home],
            privacyRadius: 500
        )

        XCTAssertNotNil(displayName)
    }

    func testPrivacyDisplayNameOutsideRadiusReturnsNil() {
        let home = SavedPlace(
            name: "Home",
            latitude: 41.0,
            longitude: 29.0,
            radiusMeters: 100,
            kind: .home,
            isPrivacyZone: true
        )
        let coordinate = CLLocationCoordinate2D(latitude: 42.0, longitude: 30.0)

        let displayName = PlaceMatchingService.privacyDisplayName(
            for: coordinate,
            places: [home],
            privacyRadius: 100
        )

        XCTAssertNil(displayName)
    }

    func testBlurredCoordinateRoundsToTwoDecimals() {
        let blurred = PlaceMatchingService.blurredCoordinate(
            CLLocationCoordinate2D(latitude: 41.00824, longitude: 28.97841)
        )

        XCTAssertEqual(blurred.latitude, 41.01, accuracy: 0.001)
        XCTAssertEqual(blurred.longitude, 28.98, accuracy: 0.001)
    }

    func testMatchPlacesUpdatesStartWhenEndCoordinateMissing() {
        let trip = Trip(startedAt: Date(), startAddress: "Old Street")
        trip.startLatitude = 41.0
        trip.startLongitude = 29.0
        let home = SavedPlace(
            name: "Home",
            latitude: 41.0,
            longitude: 29.0,
            radiusMeters: 300
        )

        PlaceMatchingService.matchPlaces(for: trip, places: [home])

        XCTAssertEqual(trip.startPlaceName, "Home")
        XCTAssertNil(trip.endPlaceName)
    }

    func testRematchTripsAppliesSavedPlaceNameToMatchingEndpoints() {
        let sharedLatitude = 38.42
        let sharedLongitude = 27.13

        let tripA = Trip(
            startedAt: Date().addingTimeInterval(-3_600),
            startAddress: "Isikkent, Bornova",
            endAddress: "Office Street"
        )
        tripA.startLatitude = sharedLatitude
        tripA.startLongitude = sharedLongitude
        tripA.endLatitude = 38.45
        tripA.endLongitude = 27.15

        let tripB = Trip(
            startedAt: Date(),
            startAddress: "Office Street",
            endAddress: "Isikkent, Bornova"
        )
        tripB.startLatitude = 38.45
        tripB.startLongitude = 27.15
        tripB.endLatitude = sharedLatitude
        tripB.endLongitude = sharedLongitude

        let place = SavedPlace(
            name: "Yeşil Döner",
            latitude: sharedLatitude,
            longitude: sharedLongitude,
            radiusMeters: 300
        )

        PlaceMatchingService.rematchTrips(
            [tripA, tripB],
            places: [place],
            privacyRadius: 500
        )

        XCTAssertEqual(tripA.startPlaceName, "Yeşil Döner")
        XCTAssertEqual(tripB.endPlaceName, "Yeşil Döner")
        XCTAssertTrue(SearchFolding.fold(try XCTUnwrap(tripA.searchIndex)).contains(SearchFolding.fold("yeşil döner")))
        XCTAssertTrue(SearchFolding.fold(try XCTUnwrap(tripB.searchIndex)).contains(SearchFolding.fold("yeşil döner")))
    }

    func testMatchPlacesUsesPrivacyRadiusForHome() {
        let home = SavedPlace(
            name: "Ev",
            latitude: 41.0,
            longitude: 29.0,
            radiusMeters: 300,
            kind: .home,
            isPrivacyZone: true
        )
        let start = CLLocation(latitude: 41.0036, longitude: 29.0)
        let homeCenter = CLLocation(latitude: 41.0, longitude: 29.0)
        let distance = homeCenter.distance(from: start)
        XCTAssertGreaterThan(distance, 300)
        XCTAssertLessThan(distance, 500)

        let trip = Trip(startedAt: Date(), endedAt: Date())
        trip.startLatitude = start.coordinate.latitude
        trip.startLongitude = start.coordinate.longitude

        PlaceMatchingService.matchPlaces(for: trip, places: [home], privacyRadius: 500)

        XCTAssertEqual(trip.startPlaceName, "Ev")
    }

    func testRematchTripsIndexesCanonicalHomeName() throws {
        let home = SavedPlace(
            name: "Ev",
            latitude: 41.0,
            longitude: 29.0,
            radiusMeters: 300,
            kind: .home,
            isPrivacyZone: true
        )
        let trip = Trip(
            startedAt: Date().addingTimeInterval(-3_600),
            endedAt: Date(),
            startAddress: "Old Street"
        )
        trip.startLatitude = 41.0
        trip.startLongitude = 29.0

        PlaceMatchingService.rematchTrips([trip], places: [home], privacyRadius: 500)

        XCTAssertEqual(trip.startPlaceName, "Ev")
        let index = SearchFolding.fold(try XCTUnwrap(trip.searchIndex))
        XCTAssertTrue(index.contains(SearchFolding.fold("Ev")))
        XCTAssertTrue(TripListViewModel.matchesSearch(trip, searchText: "ev", places: [home]))
    }

    // MARK: - Whole library

    private let options = SavedPlaceRematchOptions(
        privacyRadius: 500, suggestionsEnabled: true, workHours: .default
    )

    /// Saturday trips A→B: the first `learned` are user-set Business, the rest have no category yet.
    private func makeLibrary(count: Int, learned: Int) throws -> ModelContainer {
        let container = try InMemoryStoreFixtures.empty()
        let context = container.mainContext
        let saturday = Date(timeIntervalSince1970: 1_788_609_600) // 5 Sep 2026, 12:00 UTC
        for index in 0..<count {
            let start = saturday.addingTimeInterval(-Double(index) * 7 * 86_400)
            let trip = Trip(startedAt: start, endedAt: start.addingTimeInterval(600),
                            startAddress: "Street \(index)", endAddress: "Avenue \(index)")
            trip.startLatitude = 41.0
            trip.startLongitude = 29.0
            trip.endLatitude = 41.1
            trip.endLongitude = 29.1
            if index < learned {
                trip.categoryID = BuiltInCategory.businessID.uuidString
                trip.categoryOrigin = .user
            }
            context.insert(trip)
        }
        context.insert(SavedPlace(name: "Alpha", latitude: 41.0, longitude: 29.0))
        context.insert(SavedPlace(name: "Beta", latitude: 41.1, longitude: 29.1))
        try context.save()
        return container
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let name = "PlaceRematch-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    /// Every trip has its own address, so the route is learnable only through the new names,
    /// and only if all batches share one table.
    func testWorkerLabelsEveryBatchAndLearnsFromTheNewNames() async throws {
        let count = SavedPlaceRematchWorker.batchSize * 2 + 5
        let container = try makeLibrary(count: count, learned: 3)
        let completed = await SavedPlaceRematchWorker.run(container: container, options: options)
        XCTAssertTrue(completed)

        let trips = try ModelContext(container).fetch(FetchDescriptor<Trip>())
        XCTAssertEqual(trips.count, count)
        XCTAssertTrue(trips.allSatisfy { $0.startPlaceName == "Alpha" && $0.endPlaceName == "Beta" })
        XCTAssertTrue(trips.allSatisfy { $0.searchIndex?.contains(SearchFolding.fold("Alpha")) == true })
        let open = trips.filter { $0.categoryOrigin == .default }
        XCTAssertEqual(open.count, count - 3)
        XCTAssertTrue(open.allSatisfy { $0.pendingSuggestionReason == .route })
        XCTAssertTrue(trips.filter { $0.categoryOrigin == .user }.allSatisfy { $0.pendingSuggestedCategoryID == nil })
    }

    func testWorkerLeavesTheTripBeingRecordedAlone() async throws {
        let container = try makeLibrary(count: 1, learned: 0)
        let live = Trip(startedAt: Date())
        live.startLatitude = 41.0
        live.startLongitude = 29.0
        container.mainContext.insert(live)
        try container.mainContext.save()
        let liveID = live.id

        _ = await SavedPlaceRematchWorker.run(container: container, options: options)

        let stored = try ModelContext(container).fetch(FetchDescriptor<Trip>()).first { $0.id == liveID }
        XCTAssertNil(try XCTUnwrap(stored).startPlaceName)
    }

    func testSecondRunSavesNothing() async throws {
        let container = try makeLibrary(count: 5, learned: 0)
        _ = await SavedPlaceRematchWorker.run(container: container, options: options)
        let saved = expectation(forNotification: ModelContext.didSave, object: nil) { note in
            (note.object as? ModelContext)?.container === container
        }
        saved.isInverted = true
        _ = await SavedPlaceRematchWorker.run(container: container, options: options)
        await fulfillment(of: [saved], timeout: 0.5)
    }

    /// The test holds the main thread the whole time, so the work can only finish off it.
    /// The old per-trip rescan needed 9 million trip visits for this library.
    func testScheduledRematchFinishesWhileMainThreadIsBusy() throws {
        let container = try makeLibrary(count: 3_000, learned: 3)
        let scheduler = SavedPlaceRematchScheduler(container: { container }, defaults: try isolatedDefaults())
        let started = Date()
        scheduler.schedule(options: options)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)

        let pending = FetchDescriptor<Trip>(predicate: #Predicate { $0.startPlaceName == nil })
        let deadline = started.addingTimeInterval(60)
        var left = 3_000
        while left > 0, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
            left = try ModelContext(container).fetchCount(pending)
        }
        print("placeRematch 3000 trips: \(Date().timeIntervalSince(started)) s")
        XCTAssertEqual(left, 0, "The rematch waited for the main thread or was too slow")
    }

    func testRequestDuringARunSchedulesOneMoreAndClearsTheFlag() async throws {
        let container = try makeLibrary(count: 5, learned: 0)
        let defaults = try isolatedDefaults()
        let scheduler = SavedPlaceRematchScheduler(container: { container }, defaults: defaults)
        let finished = expectation(description: "two runs")
        finished.expectedFulfillmentCount = 2
        scheduler.schedule(options: options) { finished.fulfill() }
        scheduler.schedule(options: options)
        scheduler.schedule(options: options)
        XCTAssertTrue(defaults.bool(forKey: SavedPlaceRematchScheduler.pendingKey))
        await fulfillment(of: [finished], timeout: 20)
        XCTAssertFalse(defaults.bool(forKey: SavedPlaceRematchScheduler.pendingKey))
    }

    func testInterruptedRunResumes() async throws {
        let container = try makeLibrary(count: 5, learned: 0)
        let defaults = try isolatedDefaults()
        let scheduler = SavedPlaceRematchScheduler(container: { container }, defaults: defaults)
        let unlabelled = FetchDescriptor<Trip>(predicate: #Predicate { $0.startPlaceName == nil })

        scheduler.resumeIfNeeded()
        XCTAssertFalse(defaults.bool(forKey: SavedPlaceRematchScheduler.pendingKey), "Nothing was pending")

        defaults.set(true, forKey: SavedPlaceRematchScheduler.pendingKey)
        scheduler.resumeIfNeeded()
        let deadline = Date().addingTimeInterval(20)
        while defaults.bool(forKey: SavedPlaceRematchScheduler.pendingKey), Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(try ModelContext(container).fetchCount(unlabelled), 0)
    }
}
