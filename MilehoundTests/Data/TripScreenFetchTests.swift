import SwiftData
import XCTest
@testable import Milehound

/// Reads behind the screens that used to hold every trip in a `@Query`.
@MainActor
final class TripScreenFetchTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_750_000_000)

    /// `age` counts hours back from `base`, so a higher age is an older trip.
    @discardableResult
    private func insertTrip(age: Int, finished: Bool = true, in context: ModelContext) -> Trip {
        let start = base.addingTimeInterval(-Double(age) * 3600)
        let trip = Trip(startedAt: start, endedAt: finished ? start.addingTimeInterval(600) : nil)
        context.insert(trip)
        return trip
    }

    // MARK: - Export

    func testExportReadsFinishedTripsNewestFirst() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let old = insertTrip(age: 5, in: context)
        let new = insertTrip(age: 1, in: context)
        insertTrip(age: 0, finished: false, in: context)
        try context.save()

        XCTAssertEqual(try TripStore.completedNewestFirst(from: context).map(\.id), [new.id, old.id])
    }

    // MARK: - Travel editor

    func testEditorPagesFreeTripsAndReachesTheEnd() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let trips = (0..<5).map { insertTrip(age: $0, in: context) }
        insertTrip(age: 9, finished: false, in: context)
        try context.save()

        let first = try TravelJournalTripPage.fetch(journalID: nil, pinnedIDs: [], limit: 3, in: context)
        XCTAssertEqual(first.trips.map(\.id), trips.prefix(3).map(\.id))
        XCTAssertTrue(first.hasMore)

        let all = try TravelJournalTripPage.fetch(journalID: nil, pinnedIDs: [], limit: 5, in: context)
        XCTAssertEqual(all.trips.map(\.id), trips.map(\.id))
        XCTAssertFalse(all.hasMore)
    }

    func testEditorLoadsItsOldTripsOutsideThePage() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let free = (0..<4).map { insertTrip(age: $0, in: context) }
        let member = insertTrip(age: 500, in: context)
        let journal = TravelJournal(title: "Ege")
        context.insert(journal)
        TravelJournalTotals.assign(trip: member, to: journal, in: context)
        try context.save()

        let page = try TravelJournalTripPage.fetch(
            journalID: journal.id, pinnedIDs: [member.id], limit: 2, in: context
        )
        XCTAssertEqual(page.trips.map(\.id), [free[0].id, free[1].id, member.id])
        XCTAssertTrue(page.hasMore)

        let rows = TravelJournalTripPage.rows(
            from: page.trips, selectedIDs: [member.id], journalID: journal.id
        )
        XCTAssertEqual(rows.map(\.id), [member.id, free[0].id, free[1].id])

        // Unticking keeps the row, so the choice can be taken back.
        let unticked = TravelJournalTripPage.rows(from: page.trips, selectedIDs: [], journalID: journal.id)
        XCTAssertTrue(unticked.contains { $0.id == member.id })
    }

    func testEditorHidesTripsOfAnotherTravel() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let free = insertTrip(age: 0, in: context)
        let taken = insertTrip(age: 1, in: context)
        let other = TravelJournal(title: "Other")
        context.insert(other)
        TravelJournalTotals.assign(trip: taken, to: other, in: context)
        try context.save()

        for journalID in [nil, UUID()] as [UUID?] {
            let page = try TravelJournalTripPage.fetch(
                journalID: journalID, pinnedIDs: [], limit: 10, in: context
            )
            XCTAssertEqual(page.trips.map(\.id), [free.id])
        }
    }

    func testSavingFindsSelectedTripsWhosePageIsNotLoaded() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let trips = (0..<(TravelJournalTripPage.pageSize + 10)).map { insertTrip(age: $0, in: context) }
        let recording = insertTrip(age: 0, finished: false, in: context)
        try context.save()

        let oldest = try XCTUnwrap(trips.last)
        let members = try TravelJournalTripPage.completed(
            ids: [oldest.id, trips[0].id, recording.id], in: context
        )
        XCTAssertEqual(members.map(\.id), [trips[0].id, oldest.id])
    }

    // MARK: - Place picker

    func testPlaceSuggestionsCountTheWholeLibrary() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        context.insert(SavedPlace(name: "Office", latitude: 38.45, longitude: 27.15, radiusMeters: 300))
        for index in 0..<60 {
            let trip = insertTrip(age: index, in: context)
            trip.startAddress = "Gym Street"
            trip.startLatitude = 38.42
            trip.startLongitude = 27.13
            trip.endAddress = "Office Street"
            trip.endLatitude = 38.45
            trip.endLongitude = 27.15
        }
        try context.save()

        let suggestions = await PlaceSuggestionLoader.load(container: container, privacyRadius: 200)

        XCTAssertEqual(
            suggestions,
            [PlaceSuggestion(name: "Gym Street", latitude: 38.42, longitude: 27.13, visits: 60)]
        )
    }
}
