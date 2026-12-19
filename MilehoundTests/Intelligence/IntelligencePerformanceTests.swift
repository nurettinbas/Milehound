import SwiftData
import XCTest
@testable import Milehound

/// Budgets for code that runs on a keystroke or on the main actor.
final class IntelligencePerformanceTests: XCTestCase {
    func testKeywordParserAndNaturalSearchPerKeystroke() {
        let questions = [
            "Bu ay ne kadar harcadım?", "Geçen ay yakıta ne kadar verdim", "How much did I spend on parking last month?",
            "Kilometre başına maliyetim", "geçen hafta Ankara", "mart İzmir",
        ]
        let categories = VehicleExpenseCategory.allCases.map(\.rawValue)
        let vehicles = (0..<20).map { "Vehicle \($0)" }
        measure(metrics: [XCTClockMetric()]) {
            for _ in 0..<200 {
                for question in questions {
                    _ = MilehoundQueryKeywordParser.parse(question, vehicleNames: vehicles, categoryRaws: categories)
                    _ = TripNaturalSearch.parse(question)
                }
            }
        }
    }

    @MainActor
    func testExpenseAnswerOnALargeStore() async throws {
        let container = try InMemoryStoreFixtures.empty()
        let context = container.mainContext
        let vehicle = VehicleProfile(name: "Big")
        context.insert(vehicle)
        let now = InMemoryStoreFixtures.now
        let categories = VehicleExpenseCategory.allCases
        for index in 0..<5_000 {
            context.insert(VehicleExpense(
                category: categories[index % categories.count],
                amount: Double(100 + index % 900),
                occurredAt: now.addingTimeInterval(-Double(index) * 3_600),
                vehicle: vehicle
            ))
        }
        try context.save()
        let engine = MilehoundQueryEngine(container: container)
        let started = ContinuousClock.now
        let answer = await engine.answer(MilehoundQuery(topic: .expenseByCategory, period: .thisYear), now: now, calendar: InMemoryStoreFixtures.utcCalendar)
        XCTAssertFalse(answer.isEmpty)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2), "Answers come off the main actor and stay quick")
    }

    /// Commute cost reads stored endpoints only (no GPS points) on the worker, not the main actor.
    @MainActor
    func testCommuteCostOnALargeStore() async throws {
        let container = try InMemoryStoreFixtures.empty()
        let context = container.mainContext
        let home = (lat: 41.0, lon: 29.0)
        let work = (lat: 41.05, lon: 29.05)
        let elsewhere = (lat: 41.3, lon: 29.7)
        context.insert(SavedPlace(name: "Home", latitude: home.lat, longitude: home.lon, kind: .home, isPrivacyZone: true))
        context.insert(SavedPlace(name: "Office", latitude: work.lat, longitude: work.lon, kind: .work))
        let now = InMemoryStoreFixtures.now
        var expectedCount = 0
        var expectedCost = 0.0
        for index in 0..<5_000 {
            // Every fifth pair: Home→Work, Work→Home, then three other trips.
            let (from, to) = switch index % 5 {
            case 0: (home, work)
            case 1: (work, home)
            case 2: (home, elsewhere)
            case 3: (elsewhere, work)
            default: (elsewhere, elsewhere)
            }
            let cost = Double(10 + index % 50)
            let start = now.addingTimeInterval(-Double(index + 1) * 3_000)
            let trip = Trip(startedAt: start, endedAt: start.addingTimeInterval(1_200), distanceMeters: 10_000, category: .personal, estimatedFuelCost: cost)
            trip.startLatitude = from.lat
            trip.startLongitude = from.lon
            trip.endLatitude = to.lat
            trip.endLongitude = to.lon
            // Commute counting reads trips, not the daily rollups.
            context.insert(trip)
            if index % 5 < 2 {
                expectedCount += 1
                expectedCost += StatsViewModel.fuelCost(for: trip)
            }
        }
        try context.save()

        let engine = MilehoundQueryEngine(container: container)
        let query = MilehoundQuery(topic: .tripCost, period: .thisYear, tripScope: .commute)
        // Every trip above falls within the 174 days before `now`; this year must hold them all.
        let calendar = InMemoryStoreFixtures.utcCalendar
        let window = try XCTUnwrap(query.interval(now: now, calendar: calendar))
        XCTAssertLessThanOrEqual(window.start, now.addingTimeInterval(-5_000 * 3_000), "Fixture must stay inside this year")

        var mainActorTicks = 0
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                mainActorTicks += 1
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        let started = ContinuousClock.now
        let answer = await engine.answer(query, now: now, calendar: calendar)
        let elapsed = ContinuousClock.now - started
        heartbeat.cancel()

        XCTAssertEqual(answer.scopeBasis, .savedPlaces)
        XCTAssertEqual(answer.secondary, .count(expectedCount))
        guard case .currency(let cost)? = answer.primary else { return XCTFail("Commute cost missing") }
        XCTAssertEqual(cost, expectedCost, accuracy: 0.01)
        XCTAssertLessThan(elapsed, .seconds(2), "Commute cost over 5,000 trips stays quick")
        if elapsed > .milliseconds(200) {
            XCTAssertGreaterThan(mainActorTicks, 1, "The main actor stays free while the worker counts commutes")
        }
    }
}
