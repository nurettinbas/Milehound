import SwiftData
import XCTest
@testable import Milehound

final class IntelligenceFactsBuilderTests: XCTestCase {
    private func whyInput(percent: Double?) -> StatsWhyInput {
        StatsWhyInput(
            periodLabel: "December",
            distanceMeters: 620_000,
            previousDistanceMeters: 410_000,
            distancePercent: percent,
            tripCount: 31,
            previousTripCount: 22,
            drivingDays: 18,
            previousDrivingDays: 14,
            nightDistanceMeters: 35_000,
            topFuelFactors: [.idleTraffic, .coldStart]
        )
    }

    func testStatsWhyOnlyForClearChange() throws {
        XCTAssertNil(IntelligenceFactsBuilder.statsWhy(whyInput(percent: nil)))
        XCTAssertNil(IntelligenceFactsBuilder.statsWhy(whyInput(percent: 4.9)), "Small swings get no explanation")
        let facts = try XCTUnwrap(IntelligenceFactsBuilder.statsWhy(whyInput(percent: 51.2)))
        XCTAssertTrue(facts.lines.contains("Distance change: +51%"))
        XCTAssertTrue(facts.lines.contains { $0.contains("idling in traffic, cold starts") })
        XCTAssertTrue(facts.allowedNumbers.contains(31))
        XCTAssertTrue(facts.allowedNumbers.contains(22))
        XCTAssertNotNil(IntelligenceFactsBuilder.statsWhy(whyInput(percent: -12)))
    }

    func testRecapFactsSkipEmptyFields() {
        var snapshot = YearRecapSnapshot.empty(year: 2026)
        snapshot.distanceMeters = 12_345_000
        snapshot.tripCount = 410
        snapshot.busiestMonth = 7
        snapshot.longestStreak = 1
        let facts = IntelligenceFactsBuilder.recap(snapshot)
        XCTAssertTrue(facts.lines.contains("Year: 2026"))
        XCTAssertTrue(facts.lines.contains("Trips: 410"))
        XCTAssertTrue(facts.lines.contains { $0.hasPrefix("Busiest month:") })
        XCTAssertFalse(facts.lines.contains { $0.hasPrefix("Longest streak") }, "A one-day streak is not a story")
        XCTAssertFalse(facts.lines.contains { $0.hasPrefix("Cities") })
        XCTAssertTrue(facts.allowedNumbers.contains(2026))
    }

    func testRecapFingerprintChangesWithData() {
        var snapshot = YearRecapSnapshot.empty(year: 2026)
        snapshot.tripCount = 10
        let first = IntelligenceFactsBuilder.recap(snapshot).fingerprint
        snapshot.tripCount = 11
        XCTAssertNotEqual(IntelligenceFactsBuilder.recap(snapshot).fingerprint, first)
    }
}

final class TripNoteSuggestionTests: XCTestCase {
    func testPartOfDayBoundaries() {
        XCTAssertEqual(TripNoteSuggestion.partOfDay(hour: 4), "night")
        XCTAssertEqual(TripNoteSuggestion.partOfDay(hour: 5), "morning")
        XCTAssertEqual(TripNoteSuggestion.partOfDay(hour: 12), "afternoon")
        XCTAssertEqual(TripNoteSuggestion.partOfDay(hour: 17), "evening")
        XCTAssertEqual(TripNoteSuggestion.partOfDay(hour: 22), "night")
    }

    func testInputUsesLocalitiesNeverAddresses() {
        let start = InMemoryStoreFixtures.now
        let trip = Trip(
            startedAt: start,
            endedAt: start.addingTimeInterval(1_800),
            distanceMeters: 24_000,
            startAddress: "Atatürk Cd. No:12",
            endAddress: "İnönü Sk. 4",
            startLocality: "Kadıköy",
            endLocality: "Beşiktaş"
        )
        let input = TripNoteSuggestion.input(for: trip, calendar: InMemoryStoreFixtures.utcCalendar)
        XCTAssertEqual(input.fromLocality, "Kadıköy")
        XCTAssertEqual(input.toLocality, "Beşiktaş")
        XCTAssertEqual(input.duration, 1_800)
        XCTAssertEqual(input.partOfDay, "afternoon")
        let facts = IntelligenceFactsBuilder.tripNote(input)
        XCTAssertFalse(facts.lines.joined().contains("Atatürk"))
        XCTAssertFalse(facts.lines.joined().contains("No:12"))
    }

    @MainActor
    func testNoSuggestionForNotedOrOpenTrips() async {
        let open = Trip(startedAt: Date())
        let noted = Trip(startedAt: Date().addingTimeInterval(-600), endedAt: Date(), note: "Groceries")
        let openNote = await TripNoteSuggestion.generate(for: open)
        let notedNote = await TripNoteSuggestion.generate(for: noted)
        XCTAssertNil(openNote)
        XCTAssertNil(notedNote)
    }
}

@MainActor
final class IntelligenceCategoryFallbackTests: XCTestCase {
    func testContextUsesSavedPlaceNamesOnlyWhenOffered() {
        let calendar = InMemoryStoreFixtures.utcCalendar
        let trip = Trip(
            startedAt: InMemoryStoreFixtures.now,
            endedAt: InMemoryStoreFixtures.now.addingTimeInterval(900),
            distanceMeters: 12_400,
            startAddress: "Secret Street 1",
            startPlaceName: "Home",
            endPlaceName: "Clinic",
            startLocality: "Moda",
            endLocality: "Şişli"
        )
        let office = SavedPlace(name: "Home", latitude: 0, longitude: 0)
        let context = IntelligenceCategoryFallback.context(for: trip, places: [office], calendar: calendar)
        XCTAssertTrue(context.contains("From: Home"))
        XCTAssertTrue(context.contains("To: Şişli"), "A place missing from the list (privacy zone) falls back to the locality")
        XCTAssertFalse(context.contains("Clinic"))
        XCTAssertFalse(context.contains("Secret Street"))
        XCTAssertTrue(context.contains("Day: weekday"))
        XCTAssertTrue(context.contains("Distance: 12 km"))
    }

    func testCandidatesAreRecentUnsuggestedAndCapped() throws {
        let container = try InMemoryStoreFixtures.empty()
        let context = container.mainContext
        let now = InMemoryStoreFixtures.now
        for index in 0..<8 {
            let start = now.addingTimeInterval(-Double(index + 1) * 3_600)
            context.insert(Trip(startedAt: start, endedAt: start.addingTimeInterval(600), distanceMeters: 5_000))
        }
        let old = Trip(startedAt: now.addingTimeInterval(-40 * 86_400), endedAt: now.addingTimeInterval(-40 * 86_400 + 600))
        context.insert(old)
        let pending = Trip(startedAt: now.addingTimeInterval(-600), endedAt: now)
        pending.pendingSuggestedCategoryID = "work"
        context.insert(pending)
        let open = Trip(startedAt: now.addingTimeInterval(-300))
        context.insert(open)
        try context.save()

        let candidates = IntelligenceCategoryFallback.candidates(in: context, now: now)
        XCTAssertEqual(candidates.count, IntelligenceCategoryFallback.maxTripsPerPass)
        XCTAssertFalse(candidates.contains { $0.id == old.id })
        XCTAssertFalse(candidates.contains { $0.id == pending.id })
        XCTAssertFalse(candidates.contains { $0.id == open.id })
        XCTAssertEqual(candidates.map(\.startedAt), candidates.map(\.startedAt).sorted(by: >), "Newest first")
    }

    func testIntelligenceReasonRoundTrips() {
        XCTAssertEqual(TripCategorySuggestionReason(rawValue: "intelligence"), .intelligence)
    }
}
