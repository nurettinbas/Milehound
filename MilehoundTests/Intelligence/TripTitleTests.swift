import SwiftData
import XCTest
@testable import Milehound

/// Wednesday 16 Dec 2026, UTC. Saturday is the 19th.
private enum TitleFixture {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    static func date(day: Int = 16, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    static let home = CommuteAnchors.Anchor(latitude: 41.0, longitude: 29.0, radiusMeters: 300, name: "Home")
    static let work = CommuteAnchors.Anchor(latitude: 41.05, longitude: 29.05, radiusMeters: 300, name: "Office")
    static let anchors = CommuteAnchors(homes: [home], works: [work])

    static func endpoint(_ anchor: CommuteAnchors.Anchor) -> CommuteAnchors.Endpoint {
        .init(latitude: anchor.latitude, longitude: anchor.longitude, placeName: anchor.name)
    }

    static let elsewhere = CommuteAnchors.Endpoint(latitude: 41.3, longitude: 29.7, placeName: nil)
    static let elsewhereToo = CommuteAnchors.Endpoint(latitude: 41.4, longitude: 29.9, placeName: nil)
}

final class TripTitleBuilderTests: XCTestCase {
    private typealias Kind = TripTitleBuilder.Kind

    private func kind(
        day: Int = 16,
        hour: Int = 10,
        km: Double = 12,
        business: Bool = false,
        start: CommuteAnchors.Endpoint = TitleFixture.elsewhere,
        end: CommuteAnchors.Endpoint = TitleFixture.elsewhereToo,
        anchors: CommuteAnchors? = TitleFixture.anchors
    ) -> Kind {
        let facts = TripTitleBuilder.Facts(
            startedAt: TitleFixture.date(day: day, hour: hour),
            distanceMeters: km * 1_000,
            isBusiness: business,
            start: start,
            end: end
        )
        return TripTitleBuilder.ruleKind(for: facts, anchors: anchors, calendar: TitleFixture.calendar)
    }

    func testRuleKindsInOrder() {
        let home = TitleFixture.endpoint(TitleFixture.home)
        let work = TitleFixture.endpoint(TitleFixture.work)
        XCTAssertEqual(kind(start: home, end: work), .toWork)
        XCTAssertEqual(kind(hour: 18, start: work, end: home), .toHome)
        XCTAssertEqual(kind(business: true, start: home, end: work), .toWork, "Commute wins over the category")
        XCTAssertEqual(kind(business: true), .business)
        XCTAssertEqual(kind(km: 100), .longDrive)
        XCTAssertEqual(kind(km: 99.9), .morning)
        XCTAssertEqual(kind(km: 8, start: TitleFixture.elsewhere, end: TitleFixture.elsewhere), .loop)
        XCTAssertEqual(kind(km: 1.5, start: TitleFixture.elsewhere, end: TitleFixture.elsewhere), .morning, "Short loops are errands")
        XCTAssertEqual(kind(day: 19), .weekend)
        XCTAssertEqual(kind(hour: 14), .afternoon)
        XCTAssertEqual(kind(hour: 19), .evening)
        XCTAssertEqual(kind(hour: 2), .night)
    }

    func testCommuteNeedsBothPlacesAndStoredEndpointsOnly() {
        let home = TitleFixture.endpoint(TitleFixture.home)
        let work = TitleFixture.endpoint(TitleFixture.work)
        XCTAssertEqual(kind(start: home, end: work, anchors: nil), .morning)
        // Name match when a trip has no stored coordinates.
        let namedHome = CommuteAnchors.Endpoint(latitude: nil, longitude: nil, placeName: "Home")
        let namedWork = CommuteAnchors.Endpoint(latitude: nil, longitude: nil, placeName: "Office")
        XCTAssertEqual(kind(start: namedHome, end: namedWork), .toWork)
    }

    func testEveryKindHasATitleInBothLanguages() {
        for kind in Kind.allCases {
            XCTAssertNotEqual(kind.title, "trip.title.\(kind.rawValue)", "Missing string for \(kind)")
        }
    }

    func testTitleNeverCarriesPlaceNamesOrAddresses() {
        let trip = Trip(startedAt: TitleFixture.date(hour: 8), endedAt: TitleFixture.date(hour: 9), distanceMeters: 12_000,
                        startAddress: "Bağdat Caddesi 12", endAddress: "Levent Plaza", startPlaceName: "Home", endPlaceName: "Office",
                        startLocality: "Kadıköy", endLocality: "Beşiktaş")
        let title = TripTitleBuilder.displayTitle(for: trip, anchors: TitleFixture.anchors, calendar: TitleFixture.calendar)
        for secret in ["Bağdat", "Levent", "Home", "Office", "Kadıköy", "Beşiktaş"] {
            XCTAssertFalse(title.contains(secret), "\(title) leaks \(secret)")
        }
    }

    func testDisplayOrderUserThenModelInLanguageThenRule() {
        var facts = TripTitleBuilder.Facts(startedAt: TitleFixture.date(hour: 19), distanceMeters: 5_000)
        let rule = Kind.evening.title
        XCTAssertEqual(TripTitleBuilder.displayTitle(for: facts, anchors: nil, language: "en", calendar: TitleFixture.calendar), rule)

        facts.label = "Dinner with Ayşe"
        facts.labelOrigin = .model(language: "en", fingerprint: "abc")
        XCTAssertEqual(TripTitleBuilder.displayTitle(for: facts, anchors: nil, language: "en", calendar: TitleFixture.calendar), "Dinner with Ayşe")
        XCTAssertEqual(TripTitleBuilder.displayTitle(for: facts, anchors: nil, language: "tr", calendar: TitleFixture.calendar), rule,
                       "A model title in another language is not shown")
        XCTAssertFalse(TripTitleBuilder.isUserTitle(facts))

        facts.labelOrigin = .user
        XCTAssertEqual(TripTitleBuilder.displayTitle(for: facts, anchors: nil, language: "tr", calendar: TitleFixture.calendar), "Dinner with Ayşe")
        facts.labelOrigin = nil
        XCTAssertTrue(TripTitleBuilder.isUserTitle(facts), "Labels from before origins count as the user's")
        facts.label = "   "
        XCTAssertEqual(TripTitleBuilder.displayTitle(for: facts, anchors: nil, calendar: TitleFixture.calendar), rule)
    }

    func testOriginRoundTrip() {
        XCTAssertEqual(TripLabelOrigin(raw: "user"), .user)
        XCTAssertEqual(TripLabelOrigin(raw: "model:tr:9f1c"), .model(language: "tr", fingerprint: "9f1c"))
        XCTAssertEqual(TripLabelOrigin(raw: TripLabelOrigin.model(language: "en", fingerprint: "a:b").raw), .model(language: "en", fingerprint: "a:b"))
        XCTAssertNil(TripLabelOrigin(raw: "model:tr"))
        XCTAssertNil(TripLabelOrigin(raw: nil))
        XCTAssertEqual(TripTitleBuilder.fingerprint(["a", "b"]), TripTitleBuilder.fingerprint(["a", "b"]))
        XCTAssertNotEqual(TripTitleBuilder.fingerprint(["a", "b"]), TripTitleBuilder.fingerprint(["ab"]))
    }

    func testStaleModelTitle() {
        var facts = TripTitleBuilder.Facts(startedAt: TitleFixture.date(hour: 9), distanceMeters: 1)
        facts.label = "Gym"
        facts.labelOrigin = .model(language: "en", fingerprint: "1")
        XCTAssertFalse(TripTitleBuilder.isModelTitleStale(facts, language: "en", fingerprint: "1"))
        XCTAssertTrue(TripTitleBuilder.isModelTitleStale(facts, language: "tr", fingerprint: "1"))
        XCTAssertTrue(TripTitleBuilder.isModelTitleStale(facts, language: "en", fingerprint: "2"))
        facts.labelOrigin = .user
        XCTAssertFalse(TripTitleBuilder.isModelTitleStale(facts, language: "tr", fingerprint: "2"), "User titles never go stale")
    }

    func testCleanedModelOutput() {
        XCTAssertEqual(TripTitlePass.cleaned("  “Morning gym run.” "), "Morning gym run")
        XCTAssertNil(TripTitlePass.cleaned("Line one\nLine two"))
        XCTAssertNil(TripTitlePass.cleaned(String(repeating: "a", count: 61)))
        XCTAssertNil(TripTitlePass.cleaned(" . "))
        XCTAssertEqual(TripTitlePass.lengthBand(9_999), "short")
        XCTAssertEqual(TripTitlePass.lengthBand(99_999), "medium")
        XCTAssertEqual(TripTitlePass.lengthBand(100_000), "long")
    }
}

@MainActor
final class TripTitleEditingTests: XCTestCase {
    func testUserTitleTrimsLimitsAndClears() {
        let trip = Trip(startedAt: TitleFixture.date(hour: 8), distanceMeters: 1_000)
        let revision = TripTitleBuilder.revision
        TripTitleBuilder.applyUserTitle("  Okul servisi  ", to: trip)
        XCTAssertEqual(trip.label, "Okul servisi")
        XCTAssertEqual(trip.labelOriginRaw, "user")
        XCTAssertEqual(TripTitleBuilder.editableTitle(for: trip), "Okul servisi")
        XCTAssertGreaterThan(TripTitleBuilder.revision, revision, "Spotlight re-indexes after a title edit")

        TripTitleBuilder.applyUserTitle(String(repeating: "x", count: 80), to: trip)
        XCTAssertEqual(trip.label?.count, TripTitleBuilder.maxLength)

        TripTitleBuilder.applyUserTitle("   ", to: trip)
        XCTAssertNil(trip.label)
        XCTAssertNil(trip.labelOriginRaw, "An empty field goes back to automatic titles")
    }

    func testModelTitleIsNotEditableTextAndClearsWithoutTouchingUserTitles() {
        let trip = Trip(startedAt: TitleFixture.date(hour: 8), distanceMeters: 1_000)
        trip.label = "Gym"
        trip.labelOriginRaw = TripLabelOrigin.model(language: "en", fingerprint: "1").raw
        XCTAssertEqual(TripTitleBuilder.editableTitle(for: trip), "", "The field shows a model title as its placeholder only")
        XCTAssertTrue(TripTitleBuilder.clearModelTitle(of: trip))
        XCTAssertNil(trip.label)

        TripTitleBuilder.applyUserTitle("Mine", to: trip)
        XCTAssertFalse(TripTitleBuilder.clearModelTitle(of: trip))
        XCTAssertEqual(trip.label, "Mine")
    }

    func testSiriSpotlightAndListShareOneTitle() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        context.insert(SavedPlace(name: "Home", latitude: 41.0, longitude: 29.0, kind: .home, isPrivacyZone: true))
        context.insert(SavedPlace(name: "Office", latitude: 41.05, longitude: 29.05, kind: .work))
        let trip = Trip(startedAt: TitleFixture.date(hour: 8), endedAt: TitleFixture.date(hour: 9), distanceMeters: 12_000)
        trip.startLatitude = 41.0
        trip.startLongitude = 29.0
        trip.endLatitude = 41.05
        trip.endLongitude = 29.05
        context.insert(trip)
        try context.save()

        let places = try context.fetch(FetchDescriptor<SavedPlace>())
        let listTitle = TripTitleBuilder.displayTitle(for: trip, anchors: CommuteAnchors(places: places))
        XCTAssertEqual(listTitle, TripTitleBuilder.Kind.toWork.title)
        XCTAssertEqual(MilehoundEntityMapping.trips([trip], in: context).first?.title, listTitle)
        XCTAssertTrue(TripListViewModel.matchesSearch(trip, searchText: listTitle, places: places), "Search finds the title")

        let snapshot = ExportService.snapshots(from: [trip], blurCoordinates: false, places: places, privacyRadius: 500)
        XCTAssertEqual(snapshot.first?.title, listTitle)
        let csv = ExportService.exportCSV(snapshots: snapshot)
        XCTAssertTrue(csv.hasPrefix("id,startedAt,endedAt,distanceKm,start,end,category,note,fuelCost,dynamicFuelCost,title"))
        XCTAssertTrue(csv.contains(listTitle))
    }
}

@MainActor
final class TripTitlePassTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let now = TitleFixture.date(day: 18, hour: 12)
    private static let localities = ["Kadıköy", "Moda", "Fenerbahçe", "Göztepe", "Erenköy", "Suadiye", "Bostancı", "Maltepe", "Kartal"]

    override func setUp() async throws {
        try await super.setUp()
        TripTitlePass.ledger.reset()
        container = try ModelContainerFactory.makeInMemory()
    }

    override func tearDown() async throws {
        TripTitlePass.ledger.reset()
        container = nil
        try await super.tearDown()
    }

    @discardableResult
    private func insertTrips(_ count: Int, label: String? = nil, origin: TripLabelOrigin? = nil) -> [Trip] {
        (0..<count).map { index in
            let start = now.addingTimeInterval(-Double(index + 1) * 7_200)
            // Distinct facts per trip, so no answer comes from the service cache.
            let locality = Self.localities[index % Self.localities.count]
            let trip = Trip(startedAt: start, endedAt: start.addingTimeInterval(1_200), distanceMeters: 8_000, startLocality: locality)
            trip.label = label
            trip.labelOriginRaw = origin?.raw
            context.insert(trip)
            return trip
        }
    }

    private func service(_ text: Result<String, IntelligenceError>) -> (IntelligenceService, StubIntelligenceRunner) {
        let runner = StubIntelligenceRunner(text: text)
        let service = IntelligenceService(
            gate: IntelligenceTestFactory.gate(),
            runner: runner,
            cache: IntelligenceResultCache(),
            timeout: .seconds(2),
            backgroundAllowed: { true }
        )
        return (service, runner)
    }

    func testWritesAtMostFivePerPassAndNeverTheUsersTitle() async throws {
        insertTrips(7)
        let mine = insertTrips(1, label: "Mine", origin: .user).first!
        try context.save()
        let (service, runner) = service(.success("Coffee run"))

        let written = await TripTitlePass.runPass(in: context, now: now, calendar: TitleFixture.calendar, service: service)
        XCTAssertEqual(written, 5)
        XCTAssertEqual(runner.calls.text, 5)
        XCTAssertEqual(mine.label, "Mine")
        let titled = try context.fetch(FetchDescriptor<Trip>()).filter { $0.label == "Coffee run" }
        XCTAssertEqual(titled.count, 5)
        XCTAssertTrue(titled.allSatisfy { TripLabelOrigin(raw: $0.labelOriginRaw).map { if case .model = $0 { true } else { false } } ?? false })
        XCTAssertFalse(context.hasChanges, "One save at the end of the pass")

        await TripTitlePass.runPass(in: context, now: now, calendar: TitleFixture.calendar, service: service)
        XCTAssertEqual(runner.calls.text, 7, "The next pass takes the remaining two and skips titled trips")
    }

    func testRejectsNumbersAndAsksEachTripOnce() async throws {
        let trip = insertTrips(1).first!
        try context.save()
        let (service, runner) = service(.success("Trip 12"))
        let written = await TripTitlePass.runPass(in: context, now: now, calendar: TitleFixture.calendar, service: service)
        XCTAssertEqual(written, 0)
        XCTAssertNil(trip.label, "A title with a number is rejected; the rule title shows")
        await TripTitlePass.runPass(in: context, now: now, calendar: TitleFixture.calendar, service: service)
        XCTAssertEqual(runner.calls.text, 1, "Facts unchanged, so the trip is not asked again")
    }

    func testRewritesModelTitlesWhenLanguageOrFactsChange() async throws {
        let trip = insertTrips(1, label: "Old", origin: .model(language: "xx", fingerprint: "old")).first!
        try context.save()
        let (service, _) = service(.success("Fresh title"))
        await TripTitlePass.runPass(in: context, now: now, calendar: TitleFixture.calendar, service: service)
        XCTAssertEqual(trip.label, "Fresh title")
        guard case .model(let language, _)? = TripLabelOrigin(raw: trip.labelOriginRaw) else { return XCTFail("origin") }
        XCTAssertEqual(language, IntelligenceFacts.currentLanguageCode)

        // Same facts: nothing to do.
        let unchanged = await TripTitlePass.runPass(in: context, now: now, calendar: TitleFixture.calendar, service: service)
        XCTAssertEqual(unchanged, 0)

        // A new locality changes the facts, so the title is written again.
        trip.startLocality = "Üsküdar"
        let (second, runner) = self.service(.success("Ferry ride"))
        await TripTitlePass.runPass(in: context, now: now, calendar: TitleFixture.calendar, service: second)
        XCTAssertEqual(runner.calls.text, 1)
        XCTAssertEqual(trip.label, "Ferry ride")
    }

    func testFactsCarryNoNumbersAndNoPrivacyZoneNames() {
        let home = SavedPlace(name: "Ev Gizli", latitude: 41.0, longitude: 29.0, kind: .home, isPrivacyZone: true)
        let gym = SavedPlace(name: "Gym", latitude: 41.2, longitude: 29.2)
        let trip = Trip(startedAt: TitleFixture.date(hour: 7), endedAt: TitleFixture.date(hour: 8), distanceMeters: 23_456,
                        startPlaceName: "Ev Gizli", endPlaceName: "Gym", startLocality: nil, endLocality: "Ataşehir")
        let input = TripTitlePass.input(for: trip, titleFacts: .init(trip: trip), places: [home, gym], anchors: nil, calendar: TitleFixture.calendar)
        let facts = IntelligenceFactsBuilder.tripTitle(input)
        let text = facts.lines.joined(separator: " ")
        XCTAssertFalse(text.contains("Ev Gizli"))
        XCTAssertTrue(text.contains("To: Gym"))
        XCTAssertTrue(facts.allowedNumbers.isEmpty)
        XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits), "No distance or time digits: \(text)")
    }

    func testSkippedWhileBackgroundWorkIsNotAllowed() async throws {
        insertTrips(2)
        try context.save()
        let runner = StubIntelligenceRunner(text: .success("Title"))
        let service = IntelligenceService(gate: IntelligenceTestFactory.gate(), runner: runner, cache: IntelligenceResultCache(),
                                          timeout: .seconds(2), backgroundAllowed: { false })
        let written = await TripTitlePass.runPass(in: context, now: now, calendar: TitleFixture.calendar, service: service)
        XCTAssertEqual(written, 0)
        XCTAssertEqual(runner.calls.text, 0)
    }
}

@MainActor
final class TripTitleMigrationTests: XCTestCase {
    func testV26DiskStoreOpensUnderV27WithLabelsKept() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TitleV27-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("Milehound.store")
        let moment = Date(timeIntervalSince1970: 1_790_000_000)
        do {
            let container = try ModelContainer(for: Schema(versionedSchema: MilehoundSchemaV26.self), configurations: ModelConfiguration(url: storeURL))
            container.mainContext.insert(Trip(startedAt: moment, endedAt: moment.addingTimeInterval(600), distanceMeters: 4_000, label: "Old label"))
            container.mainContext.insert(Trip(startedAt: moment.addingTimeInterval(3_600), distanceMeters: 2_000))
            try container.mainContext.save()
        }
        let reopened = try ModelContainer(for: Schema(versionedSchema: MilehoundSchemaV27.self), configurations: ModelConfiguration(url: storeURL))
        let trips = try reopened.mainContext.fetch(FetchDescriptor<Trip>(sortBy: [SortDescriptor(\.startedAt)]))
        XCTAssertEqual(trips.map(\.label), ["Old label", nil])
        XCTAssertTrue(trips.allSatisfy { $0.labelOriginRaw == nil })
        XCTAssertTrue(TripTitleBuilder.isUserTitle(.init(trip: trips[0])), "Old labels stay the user's")
        XCTAssertEqual(ModelContainerFactory.currentSchemaVersion, 27)
    }
}
