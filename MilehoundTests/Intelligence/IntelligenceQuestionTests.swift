import SwiftData
import XCTest
@testable import Milehound

/// Named months, commute and business-trip scopes, trip cost, and follow-up questions.
final class QuestionRefinementParserTests: XCTestCase {
    private let categories = VehicleExpenseCategory.allCases.map(\.rawValue)

    private func refine(_ question: String, vehicles: [String] = []) -> IntelligenceQuestionRefinement {
        MilehoundQueryKeywordParser.refinement(question, vehicleNames: vehicles, categoryRaws: categories)
    }

    func testCommuteCostQuestionTurkishAndEnglish() {
        let table: [(String, MilehoundQueryTopic, IntelligenceParsedTripScope?, Int?)] = [
            ("Mart'ta işe gidip gelmek kaça mal oldu?", .tripCost, .commute, 3),
            ("Martta işe gidiş ne kadar tuttu", .tripCost, .commute, 3),
            ("What did my commute cost in March?", .tripCost, .commute, 3),
            ("Şubat'ta işe kaç kez gittim", .tripCount, .commute, 2),
            ("Eylül'de işe gidip gelirken kaç km yaptım", .distance, .commute, 9),
            ("Bu yıl iş yolculukları kaça mal oldu", .tripCost, .business, nil),
            ("Yolculuk maliyetim bu ay", .tripCost, nil, nil),
            ("How much did my trips cost last month", .tripCost, nil, nil),
            ("How much did I spend last month", .expenseTotal, nil, nil),
        ]
        for (question, topic, scope, month) in table {
            let parsed = refine(question)
            XCTAssertEqual(parsed.topic, topic, question)
            XCTAssertEqual(parsed.tripScope, scope, question)
            XCTAssertEqual(parsed.month?.month, month, question)
        }
    }

    func testNamedMonthReplacesThePeriod() {
        let parsed = refine("Mart 2025 masrafım ne kadar")
        XCTAssertEqual(parsed.month, IntelligenceParsedMonth(month: 3, year: 2025, previousYear: false))
        XCTAssertNil(parsed.period, "A named month is the window; the default month is not added")
        XCTAssertEqual(refine("geçen Mart ne kadar harcadım").month?.previousYear, true)
        XCTAssertEqual(refine("bu ay ne kadar harcadım").period, .thisMonth)
        XCTAssertNil(refine("ne kadar harcadım").period)
    }

    func testServiceIsNotABusinessTrip() {
        let parsed = refine("Servis için ne kadar ödedim")
        XCTAssertNil(parsed.tripScope, "\"servis için\" must not read as a business trip")
        XCTAssertEqual(parsed.topic, .expenseByCategory)
    }

    func testFollowUpsHaveNoTopicButRefine() {
        for question in ["ya Şubat'ta?", "peki geçen yıl?", "What about February?", "ya işe gidip gelme?"] {
            let parsed = refine(question)
            XCTAssertNil(parsed.topic, question)
            XCTAssertTrue(parsed.refinesSomething, question)
        }
        XCTAssertFalse(refine("Merhaba").refinesSomething)
        XCTAssertEqual(refine("ya Egea?", vehicles: ["Egea"]).vehicleIndex, 0)
    }

    func testRefinementAppliesToThePreviousQuery() {
        let calendar = Calendar(identifier: .gregorian)
        let now = InMemoryStoreFixtures.now
        let previous = MilehoundQuery(topic: .tripCost, period: .thisMonth, month: MilehoundQueryMonth(year: 2026, month: 3), tripScope: .commute)

        let february = refine("ya Şubat'ta?").applied(to: previous, vehicleIDs: [], now: now, calendar: calendar)
        XCTAssertEqual(february.topic, .tripCost)
        XCTAssertEqual(february.tripScope, .commute)
        XCTAssertEqual(february.month, MilehoundQueryMonth(year: 2026, month: 2))

        let lastYear = refine("peki geçen yıl?").applied(to: february, vehicleIDs: [], now: now, calendar: calendar)
        XCTAssertNil(lastYear.month, "A period clears the named month")
        XCTAssertEqual(lastYear.period, .lastYear)

        let vehicle = UUID()
        let named = refine("ya Egea?", vehicles: ["Egea"]).applied(to: previous, vehicleIDs: [vehicle], now: now, calendar: calendar)
        XCTAssertEqual(named.vehicleID, vehicle)

        let spend = MilehoundQuery(topic: .expenseTotal)
        let commute = refine("peki işe gidip gelme?").applied(to: spend, vehicleIDs: [], now: now, calendar: calendar)
        XCTAssertEqual(commute.topic, .tripCost, "A scope turns a spending question into trip cost")
        XCTAssertEqual(commute.tripScope, .commute)
    }

    func testModelFieldsOutsideTheListsAreDropped() {
        var parsed = IntelligenceParsedQuestion(topic: .tripCost, period: .thisMonth, vehicleIndex: 4, expenseCategoryRaw: "nope")
        parsed.month = IntelligenceParsedMonth(month: 13, year: nil)
        parsed.tripScope = .commute
        var safe = IntelligenceService.validated(parsed, vehicleNames: ["A"], categoryRaws: categories)
        XCTAssertNil(safe.vehicleIndex)
        XCTAssertNil(safe.expenseCategoryRaw)
        XCTAssertNil(safe.month)
        XCTAssertEqual(safe.tripScope, .commute)

        parsed.month = IntelligenceParsedMonth(month: 3, year: 1_900)
        parsed.topic = .expenseTotal
        safe = IntelligenceService.validated(parsed, vehicleNames: [], categoryRaws: categories)
        XCTAssertEqual(safe.month, IntelligenceParsedMonth(month: 3, year: nil))
        XCTAssertNil(safe.tripScope, "Scope applies to trip topics only")
    }
}

final class CommuteAnchorsTests: XCTestCase {
    private let home = CommuteAnchors.Anchor(latitude: 41, longitude: 29, radiusMeters: 300, name: "Home")
    private let work = CommuteAnchors.Anchor(latitude: 41.05, longitude: 29.05, radiusMeters: 300, name: "Office")

    func testNeedsBothHomeAndWork() {
        XCTAssertNil(CommuteAnchors(homes: [home], works: []))
        XCTAssertNil(CommuteAnchors(homes: [], works: [work]))
        XCTAssertNotNil(CommuteAnchors(homes: [home], works: [work]))
    }

    func testMatchesBothDirectionsByCoordinateThenName() throws {
        let anchors = try XCTUnwrap(CommuteAnchors(homes: [home], works: [work]))
        let atHome = CommuteAnchors.Endpoint(latitude: 41.0005, longitude: 29.0005, placeName: nil)
        let atWork = CommuteAnchors.Endpoint(latitude: 41.0501, longitude: 29.0501, placeName: nil)
        let elsewhere = CommuteAnchors.Endpoint(latitude: 41.3, longitude: 29.3, placeName: "Office")
        XCTAssertTrue(anchors.isCommute(start: atHome, end: atWork))
        XCTAssertTrue(anchors.isCommute(start: atWork, end: atHome))
        XCTAssertFalse(anchors.isCommute(start: atHome, end: atHome))
        XCTAssertFalse(anchors.isCommute(start: atHome, end: elsewhere), "A stored coordinate wins over the name")
        let namedOnly = CommuteAnchors.Endpoint(latitude: nil, longitude: nil, placeName: "Office")
        XCTAssertTrue(anchors.isCommute(start: atHome, end: namedOnly), "Without coordinates the place name decides")
        XCTAssertEqual(anchors.kind(of: atWork), .work)
    }
}

final class CommuteQueryEngineTests: XCTestCase {
    private let now = InMemoryStoreFixtures.now
    private let calendar = InMemoryStoreFixtures.utcCalendar

    @MainActor
    private func scenario(savesPlaces: Bool = true) throws -> (MilehoundQueryEngine, IntelligenceFixtures.CommuteScenario, ModelContainer) {
        let container = try InMemoryStoreFixtures.empty()
        let scenario = IntelligenceFixtures.insertCommuteScenario(in: container.mainContext, now: now, calendar: calendar, savesPlaces: savesPlaces)
        try container.mainContext.save()
        return (MilehoundQueryEngine(container: container), scenario, container)
    }

    @MainActor
    func testMarchCommuteCostFromSavedPlaces() async throws {
        let (engine, scenario, _) = try scenario()
        let query = MilehoundQuery(topic: .tripCost, month: scenario.march, tripScope: .commute)
        let answer = await engine.answer(query, now: now, calendar: calendar)
        XCTAssertEqual(answer.primary, .currency(scenario.marchCommuteCost))
        XCTAssertEqual(answer.secondary, .count(scenario.marchCommuteTrips))
        XCTAssertEqual(answer.tertiary, .distance(meters: scenario.marchCommuteMeters))
        XCTAssertEqual(answer.scopeBasis, .savedPlaces, "Home is a privacy zone and still counts")

        let february = await engine.answer(MilehoundQuery(topic: .tripCost, month: scenario.february, tripScope: .commute), now: now, calendar: calendar)
        XCTAssertEqual(february.primary, .currency(scenario.februaryCommuteCost))
        XCTAssertEqual(february.secondary, .count(scenario.februaryCommuteTrips))
    }

    @MainActor
    func testWithoutHomeAndWorkTheBusinessCategoryCounts() async throws {
        let (engine, scenario, _) = try scenario(savesPlaces: false)
        let answer = await engine.answer(MilehoundQuery(topic: .tripCost, month: scenario.march, tripScope: .commute), now: now, calendar: calendar)
        XCTAssertEqual(answer.scopeBasis, .businessCategory)
        XCTAssertEqual(answer.primary, .currency(scenario.marchBusinessCost))
        XCTAssertEqual(answer.secondary, .count(scenario.marchBusinessTrips))

        let empty = await engine.answer(MilehoundQuery(topic: .tripCost, month: scenario.february, tripScope: .commute), now: now, calendar: calendar)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(empty.scopeBasis, .businessCategory)
    }

    @MainActor
    func testTripCostMatchesStatsForTheSameTrips() async throws {
        let (engine, scenario, container) = try scenario()
        let window = try XCTUnwrap(scenario.march.interval(calendar: calendar))
        let trips = try container.mainContext.fetch(FetchDescriptor<Trip>()).filter { window.contains($0.startedAt) }
        let stats = StatsViewModel.stats(for: trips, includeNightRatio: false)
        let answer = await engine.answer(MilehoundQuery(topic: .tripCost, month: scenario.march), now: now, calendar: calendar)
        XCTAssertEqual(answer.primary, .currency(stats.estimatedFuelCost), "Ask and Stats show the same figure")
        XCTAssertEqual(answer.primary, .currency(scenario.marchAllCost))
        XCTAssertEqual(answer.secondary, .count(scenario.marchAllTrips))
    }

    @MainActor
    func testScopeAppliesToDistanceAndCountButNotExpenses() async throws {
        let (engine, scenario, _) = try scenario()
        let count = await engine.answer(MilehoundQuery(topic: .tripCount, month: scenario.march, tripScope: .commute), now: now, calendar: calendar)
        XCTAssertEqual(count.primary, .count(scenario.marchCommuteTrips))
        let distance = await engine.answer(MilehoundQuery(topic: .distance, month: scenario.march, tripScope: .commute), now: now, calendar: calendar)
        XCTAssertEqual(distance.primary, .distance(meters: scenario.marchCommuteMeters))
        let spend = await engine.answer(MilehoundQuery(topic: .expenseTotal, month: scenario.march, tripScope: .commute), now: now, calendar: calendar)
        XCTAssertEqual(spend.query.tripScope, .all, "Expenses are not per trip")
    }

    @MainActor
    func testTripCostWithoutPriceAsksForSetup() {
        var answer = MilehoundQueryAnswer(query: MilehoundQuery(topic: .tripCost))
        answer.needsSetup = true
        XCTAssertEqual(MilehoundQueryFormatter.sentence(for: answer), L10n.string("query.answer.trip_cost.setup"))
    }

    @MainActor
    func testMonthOverridesPeriodAndPreviousIsTheMonthBefore() {
        let query = MilehoundQuery(topic: .expenseTotal, period: .thisYear, month: MilehoundQueryMonth(year: 2026, month: 1))
        let window = query.interval(now: now, calendar: calendar)
        XCTAssertEqual(calendar.component(.month, from: window.start), 1)
        let previous = query.previousInterval(now: now, calendar: calendar)
        XCTAssertEqual(previous.map { calendar.component(.year, from: $0.start) }, 2025)
        XCTAssertEqual(previous.map { calendar.component(.month, from: $0.start) }, 12)
    }
}

@MainActor
final class QuestionFormatterTests: XCTestCase {
    func testTripCostSentenceNamesMonthAndScope() {
        var answer = MilehoundQueryAnswer(query: MilehoundQuery(topic: .tripCost, month: MilehoundQueryMonth(year: 2026, month: 3), tripScope: .commute))
        answer.primary = .currency(360)
        answer.secondary = .count(6)
        answer.tertiary = .distance(meters: 72_000)
        let sentence = MilehoundQueryFormatter.sentence(for: answer)
        XCTAssertTrue(sentence.contains(MilehoundQueryFormatter.periodName(for: answer.query)), sentence)
        XCTAssertTrue(sentence.contains(L10n.string("query.scope.commute")), sentence)
        XCTAssertTrue(sentence.contains("6"), sentence)
        XCTAssertFalse(sentence.contains("%"), "No placeholder leaks: \(sentence)")
        let facts = MilehoundQueryFormatter.facts(for: answer)
        XCTAssertNotNil(IntelligenceOutputGuard.validate(sentence, allowedNumbers: facts.allowedNumbers, maxLength: 400))
    }

    func testEmptyScopedAnswerIsNotTheGenericEmptyLine() {
        let answer = MilehoundQueryAnswer(query: MilehoundQuery(topic: .tripCost, month: MilehoundQueryMonth(year: 2026, month: 2), tripScope: .commute))
        let sentence = MilehoundQueryFormatter.sentence(for: answer)
        XCTAssertNotEqual(sentence, L10n.string("query.answer.empty"))
        XCTAssertTrue(sentence.contains(L10n.string("query.scope.commute")), sentence)
    }

    func testInterpretationListsWhatAFollowUpCanChange() {
        let query = MilehoundQuery(topic: .tripCost, month: MilehoundQueryMonth(year: 2026, month: 3), tripScope: .commute)
        let text = MilehoundQueryFormatter.interpretation(for: query, vehicleName: "Egea")
        let parts = text.components(separatedBy: " · ")
        XCTAssertEqual(parts.count, 4, text)
        XCTAssertEqual(parts.last, MilehoundQueryFormatter.topicName(.tripCost))
        XCTAssertTrue(parts.contains("Egea"))
        let status = MilehoundQueryFormatter.interpretation(for: MilehoundQuery(topic: .fuelRange), vehicleName: nil)
        XCTAssertEqual(status, MilehoundQueryFormatter.topicName(.fuelRange), "Status topics have no period")
    }

    func testEveryTopicHasAName() {
        for topic in MilehoundQueryTopic.allCases {
            XCTAssertNotEqual(MilehoundQueryFormatter.topicName(topic), "query.topic.\(topic.rawValue)", "\(topic) has no string")
        }
    }

    func testSearchTextForAMonthRoundTripsThroughTripsSearch() {
        let calendar = InMemoryStoreFixtures.utcCalendar
        let month = MilehoundQueryMonth(year: 2025, month: 3)
        let text = TripNaturalSearch.searchText(for: month, calendar: calendar)
        let search = TripNaturalSearch.parse(text, now: InMemoryStoreFixtures.now, calendar: calendar)
        XCTAssertEqual(search.interval, month.interval(calendar: calendar), text)
        XCTAssertEqual(search.remainder, "", "Month and year are both read, nothing is left as text")
        let previous = TripNaturalSearch.parse("geçen mart İzmir", now: InMemoryStoreFixtures.now, calendar: calendar)
        XCTAssertEqual(previous.interval, MilehoundQueryMonth(year: 2025, month: 3).interval(calendar: calendar))
        XCTAssertEqual(previous.remainder, "izmir")
    }
}

@MainActor
final class AssistantFollowUpTests: XCTestCase {
    private let calendar = InMemoryStoreFixtures.utcCalendar

    private func session(answers: @escaping @MainActor (MilehoundQuery) -> MilehoundQueryAnswer) -> AssistantSession {
        AssistantSession(
            resolveVehicles: { [] },
            modelParse: { _, _, _ in nil },
            answerQuery: { answers($0) },
            mayReveal: { true },
            now: { InMemoryStoreFixtures.now },
            calendar: calendar
        )
    }

    private func costAnswer(_ query: MilehoundQuery) -> MilehoundQueryAnswer {
        var answer = MilehoundQueryAnswer(query: query)
        answer.primary = .currency(query.month?.month == 2 ? 110 : 360)
        answer.secondary = .count(2)
        answer.scopeBasis = query.tripScope == .commute ? .savedPlaces : nil
        return answer
    }

    func testFollowUpChangesOnlyTheMonth() async {
        let session = session(answers: costAnswer)
        let first = await session.resolve("Mart'ta işe gidip gelmek kaça mal oldu?")
        guard case .answered(let reply) = first else { return XCTFail("Not answered") }
        XCTAssertEqual(reply.answer.query.month, MilehoundQueryMonth(year: 2026, month: 3))
        XCTAssertEqual(reply.answer.query.tripScope, .commute)
        XCTAssertNotNil(reply.basisNote)
        XCTAssertFalse(reply.isFollowUp)
        XCTAssertTrue(AssistantPanelContent.showsInterpretation(reply))

        let second = await session.resolve("ya Şubat'ta?")
        guard case .answered(let followUp) = second else { return XCTFail("Follow-up not answered") }
        XCTAssertTrue(followUp.isFollowUp)
        XCTAssertEqual(followUp.answer.query.topic, .tripCost)
        XCTAssertEqual(followUp.answer.query.tripScope, .commute)
        XCTAssertEqual(followUp.answer.query.month, MilehoundQueryMonth(year: 2026, month: 2))
        XCTAssertEqual(followUp.answer.primary, .currency(110))
        XCTAssertEqual(session.placeholderKey, "assistant.placeholder.follow_up")
    }

    func testFollowUpWithoutContextIsNotUnderstood() async {
        let session = session(answers: costAnswer)
        let result = await session.resolve("ya Şubat'ta?")
        XCTAssertEqual(result, .notUnderstood)
    }

    func testResetForgetsTheContext() async {
        let session = session(answers: costAnswer)
        _ = await session.resolve("Mart'ta işe gidip gelmek kaça mal oldu?")
        session.resetContext()
        XCTAssertNil(session.context)
        XCTAssertEqual(session.phase, .idle)
        XCTAssertEqual(session.placeholderKey, "assistant.placeholder")
        let result = await session.resolve("ya Şubat'ta?")
        XCTAssertEqual(result, .notUnderstood)
    }

    func testPlainQuestionKeepsTheOldLook() async {
        let session = session(answers: { query in
            var answer = MilehoundQueryAnswer(query: query)
            answer.primary = .currency(6_250)
            return answer
        })
        guard case .answered(let reply) = await session.resolve("Bu ay ne kadar harcadım?") else { return XCTFail() }
        XCTAssertFalse(AssistantPanelContent.showsInterpretation(reply), "No reading line for an obvious question")
        XCTAssertNil(reply.basisNote)
        XCTAssertFalse(reply.suggestsAddingPlaces)
    }

    func testEmptyBusinessFallbackSuggestsAddingPlaces() async {
        let session = session(answers: { query in
            var answer = MilehoundQueryAnswer(query: query)
            answer.scopeBasis = .businessCategory
            return answer
        })
        guard case .answered(let reply) = await session.resolve("Mart'ta işe gidip gelmek kaça mal oldu?") else { return XCTFail() }
        XCTAssertTrue(reply.suggestsAddingPlaces)
    }

    func testAnsweredQuestionClearsTheField() async throws {
        let session = session(answers: costAnswer)
        session.ask("Mart'ta işe gidip gelmek kaça mal oldu?")
        for _ in 0..<50 where session.phase == .loading || session.phase == .idle {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(session.question, "", "The field is ready for a follow-up")
    }

    func testShowRecordsForAMonthOpensTripsFilteredToIt() {
        let month = MilehoundQueryMonth(year: 2026, month: 3)
        XCTAssertEqual(AssistantSession.sourceDestination(for: MilehoundQuery(topic: .tripCost, month: month)), .tripsInMonth(month))
        XCTAssertEqual(AssistantSession.sourceDestination(for: MilehoundQuery(topic: .tripCost)), .trips)
        XCTAssertEqual(AssistantSession.sourceDestination(for: MilehoundQuery(topic: .expenseTotal, month: month)), .stats)
    }
}
