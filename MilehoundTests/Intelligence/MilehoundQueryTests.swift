import SwiftData
import XCTest
@testable import Milehound

final class MilehoundQueryKeywordParserTests: XCTestCase {
    private let categories = VehicleExpenseCategory.allCases.map(\.rawValue)

    private func parse(_ question: String, vehicles: [String] = []) -> IntelligenceParsedQuestion? {
        MilehoundQueryKeywordParser.parse(question, vehicleNames: vehicles, categoryRaws: categories)
    }

    func testTopicTable() {
        let table: [(String, MilehoundQueryTopic)] = [
            ("Bu ay ne kadar harcadım?", .expenseTotal),
            ("Geçen ay yakıta ne kadar verdim", .fuelSpend),
            ("Bu ay masrafların ne kadarı yakıt?", .expenseCategoryShare),
            ("Bu yıl en çok neye harcadım", .topCategory),
            ("How much did I spend on parking last month?", .expenseByCategory),
            ("Bakıma ne kadar harcadım", .expenseByCategory),
            ("Ay sonu tahmini ne?", .monthForecast),
            ("Kilometre başına maliyetim", .costPerKm),
            ("Menzilim ne kadar", .fuelRange),
            ("Son dolum ne zaman", .lastFillUp),
            ("Geçen aya göre masrafım", .compareToPreviousPeriod),
            ("Aylık ortalama harcamam", .averageMonthlySpend),
            ("Hangi araç daha çok harcadı", .expenseByVehicle),
            ("Taksitlerim", .upcomingInstallments),
            ("Bakım ne zaman", .nextService),
            ("Bu hafta kaç sefer yaptım", .tripCount),
            ("How far did I drive this year", .distance),
            ("Masraf dağılımı", .expenseByCategory),
        ]
        for (question, topic) in table {
            XCTAssertEqual(parse(question)?.topic, topic, question)
        }
    }

    func testPeriodTable() {
        let table: [(String, MilehoundQueryPeriod)] = [
            ("bugün ne kadar harcadım", .today),
            ("bu hafta ne kadar harcadım", .thisWeek),
            ("geçen ay ne kadar harcadım", .lastMonth),
            ("geçen sene ne kadar harcadım", .lastYear),
            ("bu yıl ne kadar harcadım", .thisYear),
            ("şimdiye kadar ne kadar harcadım", .allTime),
            ("how much did I spend", .thisMonth),
        ]
        for (question, period) in table {
            XCTAssertEqual(parse(question)?.period, period, question)
        }
    }

    func testCategoryIsKeptOnlyWhenOffered() {
        XCTAssertEqual(parse("Bu ay aksesuara ne kadar harcadım")?.expenseCategoryRaw, VehicleExpenseCategory.accessory.rawValue)
        let restricted = MilehoundQueryKeywordParser.parse("Bu ay aksesuara ne kadar harcadım", vehicleNames: [], categoryRaws: ["fuel"])
        XCTAssertNil(restricted?.expenseCategoryRaw)
        XCTAssertEqual(restricted?.topic, .expenseTotal)
    }

    func testVehicleIndexPrefersLongestName() {
        XCTAssertEqual(parse("Clio ile bu ay ne kadar harcadım", vehicles: ["Egea", "Clio"])?.vehicleIndex, 1)
        XCTAssertEqual(parse("Clio Sport bu ay ne kadar harcadı", vehicles: ["Clio", "Clio Sport"])?.vehicleIndex, 1)
        XCTAssertNil(parse("bu ay ne kadar harcadım", vehicles: ["Egea"])?.vehicleIndex)
        XCTAssertNil(parse("bu ay ne kadar harcadım", vehicles: [""])?.vehicleIndex)
    }

    func testUnrelatedTextIsNil() {
        XCTAssertNil(parse(""))
        XCTAssertNil(parse("Merhaba"))
        XCTAssertNil(parse("Tell me a joke"))
    }
}

final class MilehoundQueryPeriodTests: XCTestCase {
    private let now = InMemoryStoreFixtures.now
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testIntervals() {
        XCTAssertEqual(MilehoundQueryPeriod.thisMonth.interval(now: now, calendar: calendar), DateInterval(start: date(2026, 12, 1), end: date(2027, 1, 1)))
        XCTAssertEqual(MilehoundQueryPeriod.lastMonth.interval(now: now, calendar: calendar), DateInterval(start: date(2026, 11, 1), end: date(2026, 12, 1)))
        XCTAssertEqual(MilehoundQueryPeriod.lastYear.interval(now: now, calendar: calendar), DateInterval(start: date(2025, 1, 1), end: date(2026, 1, 1)))
        XCTAssertEqual(MilehoundQueryPeriod.today.interval(now: now, calendar: calendar).start, date(2026, 12, 18))
        XCTAssertTrue(MilehoundQueryPeriod.allTime.interval(now: now, calendar: calendar).contains(date(1999, 1, 1)))
    }

    func testPreviousInterval() {
        XCTAssertEqual(MilehoundQueryPeriod.thisMonth.previousInterval(now: now, calendar: calendar), DateInterval(start: date(2026, 11, 1), end: date(2026, 12, 1)))
        XCTAssertEqual(MilehoundQueryPeriod.thisYear.previousInterval(now: now, calendar: calendar), DateInterval(start: date(2025, 1, 1), end: date(2026, 1, 1)))
        XCTAssertNil(MilehoundQueryPeriod.allTime.previousInterval(now: now, calendar: calendar))
    }

    func testElapsedMonths() {
        XCTAssertEqual(MilehoundQueryPeriod.thisYear.elapsedMonths(now: now, firstRecord: nil, calendar: calendar), 12)
        XCTAssertEqual(MilehoundQueryPeriod.thisYear.elapsedMonths(now: now, firstRecord: date(2026, 10, 5), calendar: calendar), 3)
        XCTAssertEqual(MilehoundQueryPeriod.thisMonth.elapsedMonths(now: now, firstRecord: nil, calendar: calendar), 1)
    }

    func testStatusTopicsIgnorePeriodAndExpenseTopicsAreTwelve() {
        XCTAssertEqual(MilehoundQueryTopic.expenseTopics.count, 12)
        XCTAssertTrue(MilehoundQueryTopic.fuelRange.ignoresPeriod)
        XCTAssertFalse(MilehoundQueryTopic.expenseTotal.ignoresPeriod)
        XCTAssertFalse(MilehoundQueryTopic.distance.isExpenseTopic)
    }
}

final class MilehoundQueryEngineTests: XCTestCase {
    private let now = InMemoryStoreFixtures.now
    private var calendar: Calendar { InMemoryStoreFixtures.utcCalendar }

    private func percent(_ value: MilehoundQueryAnswer.Value?) -> Double {
        guard case .percent(let percent)? = value else { return .nan }
        return percent
    }

    @MainActor
    private func engine(_ make: () throws -> (ModelContainer, VehicleProfile)) rethrows -> (MilehoundQueryEngine, UUID, ModelContainer) {
        let (container, vehicle) = try make()
        return (MilehoundQueryEngine(container: container), vehicle.id, container)
    }

    @MainActor
    func testExpenseTotalAndBreakdownMatchFixture() async throws {
        let (engine, vehicleID, _) = try engine { try InMemoryStoreFixtures.expenses(now: now) }
        let answer = await engine.answer(MilehoundQuery(topic: .expenseTotal, period: .thisMonth, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertEqual(answer.primary, .currency(6_250))
        XCTAssertEqual(answer.rows.map(\.id), ["service", "fuel", "accessory"])
        XCTAssertEqual(answer.vehicleName, "Expense QA")
    }

    @MainActor
    func testCategoryShareAndFuelSpend() async throws {
        let (engine, vehicleID, _) = try engine { try InMemoryStoreFixtures.expenses(now: now) }
        let share = await engine.answer(
            MilehoundQuery(topic: .expenseCategoryShare, period: .thisMonth, vehicleID: vehicleID, expenseCategoryRaw: "accessory"),
            now: now, calendar: calendar
        )
        XCTAssertEqual(percent(share.primary), 9.6, accuracy: 0.0001)
        XCTAssertEqual(share.secondary, .currency(600))

        let fuel = await engine.answer(MilehoundQuery(topic: .fuelSpend, period: .thisMonth, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertEqual(fuel.primary, .currency(2_000))
        XCTAssertEqual(fuel.secondary, .volume(40))

        let byCategory = await engine.answer(
            MilehoundQuery(topic: .expenseByCategory, period: .thisMonth, vehicleID: vehicleID, expenseCategoryRaw: "fuel"),
            now: now, calendar: calendar
        )
        XCTAssertEqual(byCategory.primary, .currency(2_000))
        XCTAssertEqual(percent(byCategory.secondary), 32, accuracy: 0.0001)
    }

    @MainActor
    func testShareDefaultsToFuelWhenNoCategory() async throws {
        let (engine, vehicleID, _) = try engine { try InMemoryStoreFixtures.expenses(now: now) }
        let share = await engine.answer(MilehoundQuery(topic: .expenseCategoryShare, period: .thisMonth, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertEqual(share.query.expenseCategoryRaw, "fuel")
        XCTAssertEqual(percent(share.primary), 32, accuracy: 0.0001)
    }

    @MainActor
    func testCompareTopCategoryAndLastFill() async throws {
        let (engine, vehicleID, _) = try engine { try InMemoryStoreFixtures.expenses(now: now) }
        let compare = await engine.answer(MilehoundQuery(topic: .compareToPreviousPeriod, period: .thisMonth, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertEqual(compare.primary, .currency(6_250))
        XCTAssertEqual(compare.secondary, .currency(1_800))
        guard case .percent(let change)? = compare.rows.first?.value else { return XCTFail("Missing change row") }
        XCTAssertEqual(change, (6_250 - 1_800) / 1_800 * 100, accuracy: 0.001)

        let top = await engine.answer(MilehoundQuery(topic: .topCategory, period: .thisMonth, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertEqual(top.query.expenseCategoryRaw, "service")
        XCTAssertEqual(top.primary, .currency(3_500))

        let last = await engine.answer(MilehoundQuery(topic: .lastFillUp, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertEqual(last.primary, .currency(2_000))
        XCTAssertEqual(last.secondary, .volume(40))
    }

    @MainActor
    func testByVehicleIgnoresSelectedVehicle() async throws {
        let (engine, vehicleID, container) = try engine { try InMemoryStoreFixtures.expenses(now: now) }
        let other = VehicleProfile(name: "Second")
        container.mainContext.insert(other)
        container.mainContext.insert(VehicleExpense(category: .hgs, amount: 50, occurredAt: now.addingTimeInterval(-3_600), vehicle: other))
        try container.mainContext.save()

        let answer = await engine.answer(MilehoundQuery(topic: .expenseByVehicle, period: .thisMonth, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertEqual(answer.primary, .currency(6_300))
        XCTAssertEqual(answer.rows.map(\.label), [.vehicle("Expense QA"), .vehicle("Second")])
    }

    @MainActor
    func testUnknownVehicleAndEmptyPeriodGiveEmptyAnswer() async throws {
        let (engine, _, _) = try engine { try InMemoryStoreFixtures.expenses(now: now) }
        let stranger = await engine.answer(MilehoundQuery(topic: .expenseTotal, period: .thisMonth, vehicleID: UUID()), now: now, calendar: calendar)
        XCTAssertTrue(stranger.isEmpty)
        let lastYear = await engine.answer(MilehoundQuery(topic: .expenseTotal, period: .lastYear), now: now, calendar: calendar)
        XCTAssertTrue(lastYear.isEmpty)
        let distance = await engine.answer(MilehoundQuery(topic: .distance, period: .thisMonth), now: now, calendar: calendar)
        XCTAssertTrue(distance.isEmpty, "No rollups, no distance")
    }

    @MainActor
    func testStatusTopicsAskForSetup() async throws {
        let (engine, vehicleID, _) = try engine { try InMemoryStoreFixtures.expenses(now: now) }
        let service = await engine.answer(MilehoundQuery(topic: .nextService, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertTrue(service.needsSetup)
        let range = await engine.answer(MilehoundQuery(topic: .fuelRange, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertTrue(range.needsSetup, "No tank size")
    }

    @MainActor
    func testFuelRangeFromFillUpFixture() async throws {
        let (engine, vehicleID, _) = try engine { try InMemoryStoreFixtures.fillUps(now: now) }
        let answer = await engine.answer(MilehoundQuery(topic: .fuelRange, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertFalse(answer.needsSetup)
        XCTAssertEqual(answer.vehicleName, "Fuel Seed")
        guard case .volume(let litres)? = answer.secondary else { return XCTFail("Missing litres") }
        XCTAssertEqual(litres, 50 - 120 * 7.25 / 100, accuracy: 0.01)
        guard case .kilometres(let km)? = answer.primary else { return XCTFail("Missing range") }
        XCTAssertEqual(km, litres / 7.25 * 100, accuracy: 0.1)

        let insight = await engine.fuelInsight(vehicleID: vehicleID)
        XCTAssertEqual(insight?.hasTankCapacity, true)
        XCTAssertNil(insight?.deviationPercent, "Fixture trips carry no estimate")
    }

    @MainActor
    func testUpcomingInstallmentsSumFutureSlices() async throws {
        let (engine, vehicleID, container) = try engine { try InMemoryStoreFixtures.expenses(now: now) }
        let vehicle = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<VehicleProfile>()).first)
        let group = UUID()
        for index in 0..<4 {
            container.mainContext.insert(VehicleExpense(
                category: .casco,
                amount: 1_000,
                occurredAt: now.addingTimeInterval(Double(index) * 30 * 86_400 - 15 * 86_400),
                vehicle: vehicle,
                installmentGroupID: group,
                installmentIndex: index,
                installmentCount: 4,
                installmentTotalAmount: 4_000
            ))
        }
        try container.mainContext.save()
        let answer = await engine.answer(MilehoundQuery(topic: .upcomingInstallments, vehicleID: vehicleID), now: now, calendar: calendar)
        XCTAssertEqual(answer.primary, .currency(3_000))
        XCTAssertEqual(answer.secondary, .count(3))
        XCTAssertEqual(answer.rows.count, 3)
    }
}

@MainActor
final class MilehoundQueryFormatterTests: XCTestCase {
    func testEmptyAndSetupSentences() {
        let empty = MilehoundQueryAnswer(query: MilehoundQuery(topic: .expenseTotal))
        XCTAssertEqual(MilehoundQueryFormatter.sentence(for: empty), L10n.string("query.answer.empty"))

        var setup = MilehoundQueryAnswer(query: MilehoundQuery(topic: .fuelRange))
        setup.needsSetup = true
        XCTAssertEqual(MilehoundQueryFormatter.sentence(for: setup), L10n.string("query.answer.fuel_range.setup"))
        setup.query.topic = .nextService
        XCTAssertEqual(MilehoundQueryFormatter.sentence(for: setup), L10n.string("query.answer.next_service.setup"))
    }

    func testEveryTopicFormatsWithoutPlaceholderLeaks() {
        for topic in MilehoundQueryTopic.allCases {
            var answer = MilehoundQueryAnswer(query: MilehoundQuery(topic: topic, expenseCategoryRaw: "fuel"))
            answer.primary = topic == .nextService ? .days(12) : .currency(1_234)
            answer.secondary = .percent(25)
            answer.rows = [.init(id: "fuel", label: .category("fuel"), value: .currency(1_234), share: 0.25)]
            let sentence = MilehoundQueryFormatter.sentence(for: answer)
            XCTAssertFalse(sentence.isEmpty, topic.rawValue)
            XCTAssertFalse(sentence.contains("%@"), topic.rawValue)
            XCTAssertFalse(sentence.contains("query.answer"), "Missing localization for \(topic.rawValue)")
        }
    }

    func testVehiclePrefixAndPrimaryNumber() {
        var answer = MilehoundQueryAnswer(query: MilehoundQuery(topic: .expenseTotal))
        answer.primary = .currency(6_250)
        answer.vehicleName = "Clio"
        let sentence = MilehoundQueryFormatter.sentence(for: answer)
        XCTAssertTrue(sentence.contains("Clio"))
        XCTAssertTrue(sentence.contains(MilehoundQueryFormatter.text(.currency(6_250))))
    }

    func testFactsAllowEveryPrintedNumber() {
        var answer = MilehoundQueryAnswer(query: MilehoundQuery(topic: .expenseTotal))
        answer.primary = .currency(6_250)
        answer.rows = [.init(id: "service", label: .category("service"), value: .currency(3_500), share: 0.56)]
        let facts = MilehoundQueryFormatter.facts(for: answer)
        let reworded = "You spent \(MilehoundQueryFormatter.text(.currency(6_250))), mostly service."
        XCTAssertNotNil(IntelligenceOutputGuard.validate(reworded, allowedNumbers: facts.allowedNumbers, maxLength: 200))
        XCTAssertNil(IntelligenceOutputGuard.validate("You spent 9,999.", allowedNumbers: facts.allowedNumbers, maxLength: 200))
    }
}
