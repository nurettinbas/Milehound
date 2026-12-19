import SwiftData
import XCTest
@testable import Milehound

private enum DigestFixture {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// December 2026: the 21st is a Monday.
    static func date(day: Int, hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
}

@MainActor
final class WeeklyDigestBuilderTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        try await super.setUp()
        container = try ModelContainerFactory.makeInMemory()
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    @discardableResult
    private func trip(day: Int, meters: Double, cost: Double? = 40, finished: Bool = true) -> Trip {
        let start = DigestFixture.date(day: day, hour: 8)
        let trip = Trip(
            startedAt: start,
            endedAt: finished ? start.addingTimeInterval(1_200) : nil,
            distanceMeters: meters,
            estimatedFuelCost: cost
        )
        context.insert(trip)
        return trip
    }

    func testCountsBothWindowsAndIgnoresEverythingElse() {
        trip(day: 20, meters: 10_000)
        trip(day: 15, meters: 5_000)
        trip(day: 13, meters: 7_000) // week before
        trip(day: 5, meters: 99_000) // older than both windows
        trip(day: 19, meters: 3_000, finished: false) // still recording
        let digest = WeeklyDigestBuilder.digest(endingAt: DigestFixture.date(day: 21, hour: 0), in: context, calendar: DigestFixture.calendar)
        XCTAssertEqual(digest.tripCount, 2)
        XCTAssertEqual(digest.distanceMeters, 15_000)
        XCTAssertEqual(digest.previousTripCount, 1)
        XCTAssertEqual(digest.previousDistanceMeters, 7_000)
        XCTAssertTrue(digest.hasTrips)
    }

    func testFuelCostIsTheStatsCost() {
        let trips = [trip(day: 20, meters: 10_000, cost: 55), trip(day: 18, meters: 12_000, cost: nil)]
        let digest = WeeklyDigestBuilder.digest(endingAt: DigestFixture.date(day: 21, hour: 0), in: context, calendar: DigestFixture.calendar)
        XCTAssertEqual(digest.fuelCost, trips.map(StatsViewModel.fuelCost(for:)).reduce(0, +), accuracy: 0.001)
    }

    func testFactsAllowOnlyTheirOwnNumbers() {
        let digest = WeeklyDigest(start: .distantPast, end: .distantFuture, tripCount: 6, distanceMeters: 72_000, fuelCost: 360, previousTripCount: 4, previousDistanceMeters: 50_000)
        let facts = WeeklyDigestBuilder.facts(digest)
        XCTAssertTrue(facts.lines.contains { $0.contains("6 (previous 4)") })
        XCTAssertTrue(facts.allowedNumbers.contains(6))
        XCTAssertTrue(facts.allowedNumbers.contains(4))
        XCTAssertFalse(facts.allowedNumbers.contains(2), "A difference is never given to the model")
        let noFuel = WeeklyDigestBuilder.facts(WeeklyDigest(start: .distantPast, end: .distantFuture, tripCount: 1, distanceMeters: 1_000, fuelCost: 0, previousTripCount: 0, previousDistanceMeters: 0))
        XCTAssertFalse(noFuel.lines.contains { $0.hasPrefix("Estimated fuel cost") })
    }

    func testTemplateKeepsFuelOptional() {
        var digest = WeeklyDigest(start: .distantPast, end: .distantFuture, tripCount: 6, distanceMeters: 72_000, fuelCost: 0, previousTripCount: 4, previousDistanceMeters: 50_000)
        let plain = WeeklyDigestBuilder.template(digest)
        XCTAssertTrue(plain.contains("6"))
        XCTAssertTrue(plain.contains("4"))
        XCTAssertFalse(plain.contains("·"))
        digest.fuelCost = 360
        let withFuel = WeeklyDigestBuilder.template(digest)
        XCTAssertTrue(withFuel.hasPrefix(plain + " · "))
        XCTAssertTrue(withFuel.contains(FuelCostCalculator.formatCost(360)))
        let notification = WeeklyDigestBuilder.notificationTemplate(digest)
        XCTAssertTrue(notification.hasPrefix(DateFormatters.formatDistance(72_000)))
        XCTAssertTrue(notification.hasSuffix(withFuel))
    }

    func testStringsExistInBothLanguages() {
        for key in ["trips.digest.trips", "trips.digest.fuel", "weekly.notification.title", "weekly.notification.body.locked",
                    "settings.weekly_digest.toggle", "settings.weekly_digest.footer"] {
            XCTAssertNotEqual(L10n.string(key), key, key)
        }
    }
}

@MainActor
final class WeeklyDigestNotificationPolicyTests: XCTestCase {
    private let calendar = DigestFixture.calendar

    func testFiresOnTheNextMondayAtNine() {
        let friday = DigestFixture.date(day: 18, hour: 20)
        XCTAssertEqual(WeeklyDigestNotificationPolicy.fireDate(after: friday, calendar: calendar), DigestFixture.date(day: 21, hour: 9))
        let mondayEarly = DigestFixture.date(day: 21, hour: 8, minute: 59)
        XCTAssertEqual(WeeklyDigestNotificationPolicy.fireDate(after: mondayEarly, calendar: calendar), DigestFixture.date(day: 21, hour: 9))
        let mondayAtNine = DigestFixture.date(day: 21, hour: 9)
        XCTAssertEqual(WeeklyDigestNotificationPolicy.fireDate(after: mondayAtNine, calendar: calendar), DigestFixture.date(day: 28, hour: 9))
    }

    func testWindowIsMondayToSunday() {
        let fire = DigestFixture.date(day: 21, hour: 9)
        let end = WeeklyDigestNotificationPolicy.windowEnd(forFireDate: fire, calendar: calendar)
        XCTAssertEqual(end, DigestFixture.date(day: 21, hour: 0))
        XCTAssertEqual(calendar.date(byAdding: .day, value: -WeeklyDigestBuilder.windowDays, to: end), DigestFixture.date(day: 14, hour: 0))
    }

    func testBodyOrder() {
        XCTAssertNil(WeeklyDigestNotificationPolicy.body(hasTrips: false, appLocked: false, generated: "A", template: "B"))
        XCTAssertEqual(WeeklyDigestNotificationPolicy.body(hasTrips: true, appLocked: true, generated: "A", template: "B"),
                       L10n.string("weekly.notification.body.locked"))
        XCTAssertEqual(WeeklyDigestNotificationPolicy.body(hasTrips: true, appLocked: false, generated: "A", template: "B"), "A")
        XCTAssertEqual(WeeklyDigestNotificationPolicy.body(hasTrips: true, appLocked: false, generated: nil, template: "B"), "B")
    }

    func testLockedBodyHasNoNumbers() {
        XCTAssertNil(L10n.string("weekly.notification.body.locked").rangeOfCharacter(from: .decimalDigits))
    }

    func testTapOpensTrips() {
        XCTAssertEqual(NotificationRoute.resolve(action: TripNotificationService.openTripsAction, target: nil, tripID: nil), .trips)
    }

    func testSettingIsOffByDefault() {
        let suite = "WeeklyDigestTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(AppSettings(userDefaults: defaults).weeklyDigestNotificationEnabled)
    }
}

@MainActor
final class WeeklyDigestNarrativeTests: XCTestCase {
    private var directory: URL!
    private var store: IntelligenceTextStore!
    private let digest = WeeklyDigest(start: .distantPast, end: .distantFuture, tripCount: 6, distanceMeters: 72_000, fuelCost: 360, previousTripCount: 4, previousDistanceMeters: 50_000)

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("WeeklyDigestTests-\(UUID().uuidString)")
        store = IntelligenceTextStore(directory: directory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        store = nil
        try await super.tearDown()
    }

    private func service(_ text: Result<String, IntelligenceError>, status: IntelligenceStatus = .available) -> (IntelligenceService, StubIntelligenceRunner) {
        let runner = StubIntelligenceRunner(text: text)
        let service = IntelligenceService(
            gate: IntelligenceTestFactory.gate(status: status),
            runner: runner,
            cache: IntelligenceResultCache(),
            timeout: .seconds(2),
            backgroundAllowed: { true }
        )
        return (service, runner)
    }

    func testSentenceIsStoredPerSlotAndReusedUntilFactsChange() async {
        let (service, runner) = service(.success("A busier week: 6 trips against 4."))
        let first = await WeeklyDigestNarrative.prepare(for: digest, slot: .row, service: service, store: store)
        XCTAssertEqual(first, "A busier week: 6 trips against 4.")
        XCTAssertEqual(WeeklyDigestNarrative.cachedSentence(for: digest, slot: .row, store: store, enabled: true), first)
        XCTAssertNil(WeeklyDigestNarrative.cachedSentence(for: digest, slot: .notification, store: store, enabled: true))
        _ = await WeeklyDigestNarrative.prepare(for: digest, slot: .row, service: service, store: store)
        XCTAssertEqual(runner.calls.text, 1, "A stored sentence is not asked again")

        var changed = digest
        changed.tripCount = 7
        XCTAssertNil(WeeklyDigestNarrative.cachedSentence(for: changed, slot: .row, store: store, enabled: true))
        XCTAssertNil(WeeklyDigestNarrative.cachedSentence(for: digest, slot: .row, store: store, enabled: false))
    }

    func testRejectsNumbersNotInTheFacts() async {
        let (service, _) = service(.success("You drove 9 trips."))
        let sentence = await WeeklyDigestNarrative.prepare(for: digest, slot: .row, service: service, store: store)
        XCTAssertNil(sentence)
        XCTAssertNil(WeeklyDigestNarrative.cachedSentence(for: digest, slot: .row, store: store, enabled: true))
    }

    func testNoModelNoTripsNoCall() async {
        let (unavailable, idleRunner) = service(.success("x"), status: .deviceNotEligible)
        let none = await WeeklyDigestNarrative.prepare(for: digest, slot: .row, service: unavailable, store: store)
        XCTAssertNil(none)
        XCTAssertEqual(idleRunner.calls.text, 0)

        let (service, runner) = service(.success("x"))
        var empty = digest
        empty.tripCount = 0
        let emptySentence = await WeeklyDigestNarrative.prepare(for: empty, slot: .row, service: service, store: store)
        XCTAssertNil(emptySentence)
        XCTAssertEqual(runner.calls.text, 0)
    }
}
