import CoreLocation
import XCTest
@testable import Milehound

@MainActor
final class SavedPlaceDestinationOrderingTests: XCTestCase {
    private let older = Date(timeIntervalSince1970: 1_700_000_000)
    private let newer = Date(timeIntervalSince1970: 1_700_086_400)

    func testFrequentPlaceLeadsEvenWhenItWasAddedEarlier() {
        let home = place("Home", latitude: 41, createdAt: older)
        let cafe = place("Cafe", latitude: 42, createdAt: newer)
        let visits = [
            SavedPlaceVisit(
                startLatitude: 41,
                startLongitude: 29,
                endLatitude: 43,
                endLongitude: 29,
                count: 3
            )
        ]
        let names = SavedPlaceDestinationOrdering.sorted(places: [cafe, home], visits: visits).map(\.name)
        XCTAssertEqual(names, ["Home", "Cafe"])
        XCTAssertEqual(
            SavedPlaceDestinationOrdering.visitCounts(places: [home, cafe], visits: visits)[home.id],
            3
        )
    }

    func testEndCoordinateCountsAndAPairIsNotCountedTwice() {
        let home = place("Home", latitude: 41, createdAt: newer)
        let visits = [
            SavedPlaceVisit(
                startLatitude: 41,
                startLongitude: 29,
                endLatitude: 41.0001,
                endLongitude: 29,
                count: 4
            )
        ]
        XCTAssertEqual(
            SavedPlaceDestinationOrdering.visitCounts(places: [home], visits: visits)[home.id],
            4
        )
    }

    func testZeroCoordinateDoesNotMatch() {
        let ocean = place("Ocean", latitude: 0, longitude: 0, createdAt: newer)
        let visits = [
            SavedPlaceVisit(
                startLatitude: 0,
                startLongitude: 0,
                endLatitude: 0,
                endLongitude: 0,
                count: 9
            )
        ]
        XCTAssertNil(SavedPlaceDestinationOrdering.visitCounts(places: [ocean], visits: visits)[ocean.id])
    }

    func testNewestDatedPlaceLeadsAndNilDatesSink() {
        let undated = place("Middle", latitude: 43, createdAt: nil)
        let first = place("Older", latitude: 44, createdAt: older)
        let last = place("Newer", latitude: 45, createdAt: newer)
        let names = SavedPlaceDestinationOrdering.sorted(
            places: [undated, first, last],
            visits: []
        ).map(\.name)
        XCTAssertEqual(names, ["Newer", "Older", "Middle"])
    }

    func testSameDateSortsByName() {
        let beta = place("Beta", latitude: 41, createdAt: older)
        let alpha = place("Alpha", latitude: 42, createdAt: older)
        let names = SavedPlaceDestinationOrdering.sorted(places: [beta, alpha], visits: []).map(\.name)
        XCTAssertEqual(names, ["Alpha", "Beta"])
    }

    func testMergedIDsKeepTheOpenOrderAndAppendNewPlaces() {
        let home = place("Home", latitude: 41, createdAt: older)
        let work = place("Work", latitude: 42, createdAt: newer)
        let cafe = place("Cafe", latitude: 43, createdAt: newer.addingTimeInterval(10))
        let frozen = [work.id, home.id]
        let sorted = SavedPlaceDestinationOrdering.sorted(places: [home, work, cafe], visits: [])
        let merged = SavedPlaceDestinationOrdering.mergedIDs(previous: frozen, sorted: sorted)
        XCTAssertEqual(merged, [work.id, home.id, cafe.id])
        let dropped = SavedPlaceDestinationOrdering.mergedIDs(
            previous: frozen,
            sorted: SavedPlaceDestinationOrdering.sorted(places: [home], visits: [])
        )
        XCTAssertEqual(dropped, [home.id])
        XCTAssertEqual(
            SavedPlaceDestinationOrdering.ordered(places: [home, work], ids: [work.id, home.id]).map(\.name),
            ["Work", "Home"]
        )
    }

    private func place(
        _ name: String,
        latitude: Double,
        longitude: Double = 29,
        createdAt: Date?
    ) -> SavedPlace {
        SavedPlace(
            name: name,
            latitude: latitude,
            longitude: longitude,
            radiusMeters: 300,
            createdAt: createdAt
        )
    }
}
