import XCTest
@testable import Milehound

/// Shared pieces every Apple Intelligence feature builds on: date words, the one-at-a-time
/// model queue, stored generated text, and the background policy.
final class NaturalDateVocabularyTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func words(_ text: String) -> [String] {
        NaturalDateVocabulary.words(in: NaturalDateVocabulary.fold(text))
    }

    func testMonthWordsWithTurkishEndings() {
        let table: [(String, Int?)] = [
            ("mart", 3), ("mart'ta", 3), ("martta", 3), ("eylul'de", 9), ("eylulde", 9),
            ("ekimden", 10), ("subat'ta", 2), ("haziranda", 6), ("aralik'ta", 12), ("march", 3),
            ("marti", nil), ("martin", nil), ("mart'in", 3), ("smart", nil), ("ekmek", nil),
        ]
        for (word, month) in table {
            XCTAssertEqual(NaturalDateVocabulary.month(forWord: word, allowsSuffix: true), month, word)
        }
        XCTAssertNil(NaturalDateVocabulary.month(forWord: "mart'ta", allowsSuffix: false), "Search keeps exact words")
        XCTAssertNil(NaturalDateVocabulary.month(forWord: "martta", allowsSuffix: false))
        XCTAssertEqual(NaturalDateVocabulary.month(forWord: "mart", allowsSuffix: false), 3)
    }

    func testMentionReadsYearAndPreviousMarker() {
        XCTAssertEqual(
            NaturalDateVocabulary.monthMention(in: words("Mart'ta işe gidip gelmek kaça mal oldu?"), allowsSuffix: true),
            .init(wordIndex: 0, month: 3, explicitYear: nil, previousYear: false)
        )
        XCTAssertEqual(
            NaturalDateVocabulary.monthMention(in: words("geçen Mart ne kadar"), allowsSuffix: true)?.previousYear,
            true
        )
        XCTAssertEqual(NaturalDateVocabulary.monthMention(in: words("Mart 2025 masraf"), allowsSuffix: true)?.explicitYear, 2025)
        XCTAssertEqual(NaturalDateVocabulary.monthMention(in: words("last March"), allowsSuffix: true)?.previousYear, true)
    }

    func testEnglishMayIsAMonthOnlyInContext() {
        XCTAssertNil(NaturalDateVocabulary.monthMention(in: words("may I see my spending"), allowsSuffix: true))
        XCTAssertEqual(NaturalDateVocabulary.monthMention(in: words("spending in May"), allowsSuffix: true)?.month, 5)
        XCTAssertEqual(NaturalDateVocabulary.monthMention(in: words("May 2025 trips"), allowsSuffix: true)?.month, 5)
        XCTAssertEqual(NaturalDateVocabulary.monthMention(in: words("last May"), allowsSuffix: true)?.month, 5)
    }

    func testLatestYearPicksMostRecentStartedMonth() {
        let december = InMemoryStoreFixtures.now // 18 Dec 2026
        XCTAssertEqual(NaturalDateVocabulary.latestYear(month: 3, now: december, calendar: calendar), 2026)
        XCTAssertEqual(NaturalDateVocabulary.latestYear(month: 12, now: december, calendar: calendar), 2026)
        let march = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10))!
        XCTAssertEqual(NaturalDateVocabulary.latestYear(month: 12, now: march, calendar: calendar), 2025)
        XCTAssertEqual(NaturalDateVocabulary.latestYear(month: 3, now: march, calendar: calendar), 2026)
        let mention = NaturalDateVocabulary.MonthMention(wordIndex: 0, month: 3, explicitYear: nil, previousYear: true)
        XCTAssertEqual(NaturalDateVocabulary.resolvedYear(for: mention, now: december, calendar: calendar), 2025)
    }

    func testMonthIntervalCoversTheWholeMonth() {
        let interval = NaturalDateVocabulary.monthInterval(year: 2024, month: 2, calendar: calendar)!
        XCTAssertEqual(calendar.dateComponents([.day], from: interval.start, to: interval.end).day, 29)
    }
}

@MainActor
final class IntelligenceCallQueueTests: XCTestCase {
    func testCallsRunOneAtATime() async {
        let queue = IntelligenceCallQueue()
        let counter = ConcurrencyProbe()
        async let first = queue.run(.user) { await counter.work(for: .milliseconds(60)) }
        async let second = queue.run(.user) { await counter.work(for: .milliseconds(60)) }
        _ = await (first, second)
        let peak = await counter.peak
        XCTAssertEqual(peak, 1, "The on-device model never sees two calls at once")
        XCTAssertFalse(queue.isBusy)
    }

    func testUserCallPreemptsRunningBackgroundCall() async {
        let queue = IntelligenceCallQueue()
        let background = Task { @MainActor in
            await queue.run(.background) { () async throws -> Int in
                try await Task.sleep(for: .seconds(5))
                return 1
            }
        }
        try? await Task.sleep(for: .milliseconds(50))
        let started = ContinuousClock.now
        let user = await queue.run(.user) { 2 }
        let backgroundResult = await background.value
        XCTAssertEqual(user, 2)
        XCTAssertNil(backgroundResult, "The cancelled background call returns nothing")
        XCTAssertEqual(queue.preemptionCount, 1)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2), "The user does not wait for background work")
    }

    func testUserWaiterJumpsAheadOfBackgroundWaiters() async {
        let queue = IntelligenceCallQueue()
        let order = OrderBox()
        let blocker = Task { @MainActor in await queue.run(.user) { try await Task.sleep(for: .milliseconds(80)) } }
        try? await Task.sleep(for: .milliseconds(20))
        let background = Task { @MainActor in
            _ = await queue.run(.background) { () }
            order.items.append("background")
        }
        try? await Task.sleep(for: .milliseconds(10))
        let user = Task { @MainActor in
            _ = await queue.run(.user) { () }
            order.items.append("user")
        }
        _ = await (blocker.value, background.value, user.value)
        XCTAssertEqual(order.items, ["user", "background"])
    }

    func testServiceSkipsBackgroundWorkWhenPolicySaysNo() async {
        let runner = StubIntelligenceRunner(text: .success("Fine"))
        let service = IntelligenceService(
            gate: IntelligenceTestFactory.gate(),
            runner: runner,
            cache: IntelligenceResultCache(),
            timeout: .seconds(2),
            backgroundAllowed: { false }
        )
        let facts = IntelligenceFacts(lines: ["Trips: 3"], allowedNumbers: [3])
        let background = await service.text(for: .tripNote, facts: facts, priority: .background)
        XCTAssertNil(background)
        XCTAssertEqual(runner.calls.text, 0, "Low Power Mode or heat: the model is not asked")
        XCTAssertFalse(service.mayRun(.background))
        XCTAssertTrue(service.mayRun(.user))
        let user = await service.text(for: .tripNote, facts: facts, priority: .user)
        XCTAssertEqual(user, "Fine")
    }

    func testBackgroundPolicy() {
        XCTAssertTrue(IntelligenceBackgroundPolicy.allowsBackgroundWork(lowPower: false, thermal: .nominal))
        XCTAssertTrue(IntelligenceBackgroundPolicy.allowsBackgroundWork(lowPower: false, thermal: .fair))
        XCTAssertFalse(IntelligenceBackgroundPolicy.allowsBackgroundWork(lowPower: true, thermal: .nominal))
        XCTAssertFalse(IntelligenceBackgroundPolicy.allowsBackgroundWork(lowPower: false, thermal: .serious))
        XCTAssertFalse(IntelligenceBackgroundPolicy.allowsBackgroundWork(lowPower: false, thermal: .critical))
    }
}

@MainActor
private final class OrderBox {
    var items: [String] = []
}

/// Counts how many calls overlap.
private actor ConcurrencyProbe {
    private(set) var peak = 0
    private var active = 0

    func work(for duration: Duration) async {
        active += 1
        peak = max(peak, active)
        try? await Task.sleep(for: duration)
        active -= 1
    }
}

@MainActor
final class IntelligenceStorageTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("IntelligenceStore-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private struct Record: Codable, Equatable {
        var fingerprint: String
        var text: String
    }

    func testStoreSurvivesANewInstanceAndRemoves() {
        let store = IntelligenceTextStore(directory: directory)
        store.store(Record(fingerprint: "a", text: "Hello"), for: "digest-2026-W51")
        XCTAssertEqual(IntelligenceTextStore(directory: directory).value(Record.self, for: "digest-2026-W51"), Record(fingerprint: "a", text: "Hello"))
        store.remove("digest-2026-W51")
        XCTAssertNil(IntelligenceTextStore(directory: directory).value(Record.self, for: "digest-2026-W51"))
    }

    func testRemoveAllClearsMemoryAndDisk() {
        let store = IntelligenceTextStore(directory: directory)
        store.store(Record(fingerprint: "a", text: "One"), for: "recap-2026")
        store.removeAll()
        XCTAssertNil(store.value(Record.self, for: "recap-2026"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testLedgerKeepsNewestIDs() {
        let suite = "IntelligenceLedger.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let ledger = IntelligenceAttemptLedger(key: "ids", limit: 3, defaults: defaults)
        ledger.append(["a", "b"])
        ledger.append(["c", "d"])
        XCTAssertEqual(ledger.ids(), ["b", "c", "d"])
        ledger.remove(["c"])
        XCTAssertEqual(ledger.ids(), ["b", "d"])
        ledger.reset()
        XCTAssertEqual(ledger.ids(), [])
    }
}
