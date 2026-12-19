import XCTest
@testable import Milehound

@MainActor
final class IntelligenceGateTests: XCTestCase {
    func testCanGenerateNeedsEveryCondition() {
        XCTAssertTrue(IntelligenceTestFactory.gate().canGenerate)
        XCTAssertFalse(IntelligenceTestFactory.gate(status: .deviceNotEligible).canGenerate)
        XCTAssertFalse(IntelligenceTestFactory.gate(status: .notEnabled).canGenerate)
        XCTAssertFalse(IntelligenceTestFactory.gate(status: .modelNotReady).canGenerate)
        XCTAssertFalse(IntelligenceTestFactory.gate(status: .unsupportedOS).canGenerate)
        XCTAssertFalse(IntelligenceTestFactory.gate(settings: IntelligenceTestFactory.isolatedSettings(suggestions: false)).canGenerate)
        XCTAssertFalse(IntelligenceTestFactory.gate(recording: true).canGenerate, "Never while driving")
        XCTAssertFalse(IntelligenceTestFactory.gate(unlocked: false).canGenerate, "Never behind App Lock")
    }

    func testBackgroundBlocksAndForegroundRefreshes() {
        var status = IntelligenceStatus.modelNotReady
        let gate = IntelligenceGate(
            settings: IntelligenceTestFactory.isolatedSettings(),
            recordingActive: { false },
            unlocked: { true },
            probe: { _ in status }
        )
        XCTAssertFalse(gate.canGenerate)
        status = .available
        gate.setForeground(false)
        XCTAssertFalse(gate.canGenerate)
        gate.setForeground(true)
        XCTAssertTrue(gate.canGenerate)
        XCTAssertTrue(gate.isModelReady)
    }

    func testModelReadyIgnoresSwitch() {
        let gate = IntelligenceTestFactory.gate(settings: IntelligenceTestFactory.isolatedSettings(suggestions: false))
        XCTAssertTrue(gate.isModelReady)
        XCTAssertFalse(gate.canGenerate)
    }
}

@MainActor
final class IntelligenceServiceTests: XCTestCase {
    private let facts = IntelligenceFacts(lines: ["You drove 412 km in 9 trips."], allowedNumbers: [412, 9], languageCode: "en")

    func testGateClosedNeverCallsModel() async {
        let runner = StubIntelligenceRunner(text: .success("You drove 412 km."), pick: 0)
        let service = IntelligenceTestFactory.service(runner: runner, gate: IntelligenceTestFactory.gate(recording: true))
        let text = await service.text(for: .statsWhy, facts: facts)
        let pick = await service.pick(.tripCategory, context: "Work", options: ["work"])
        let parse = await service.parse(question: "q", vehicleNames: [], categoryRaws: [])
        XCTAssertNil(text)
        XCTAssertNil(pick)
        XCTAssertNil(parse)
        XCTAssertEqual(runner.calls, .init())
    }

    func testGuardedTextIsCachedPerFacts() async {
        let runner = StubIntelligenceRunner(text: .success("  You drove 412 km in 9 trips.\n"))
        let service = IntelligenceTestFactory.service(runner: runner)
        let first = await service.text(for: .statsWhy, facts: facts)
        let second = await service.text(for: .statsWhy, facts: facts)
        XCTAssertEqual(first, "You drove 412 km in 9 trips.")
        XCTAssertEqual(second, first)
        XCTAssertEqual(runner.calls.text, 1)

        await service.invalidateCache()
        _ = await service.text(for: .statsWhy, facts: facts)
        XCTAssertEqual(runner.calls.text, 2)
    }

    func testInventedNumberIsRejected() async {
        let runner = StubIntelligenceRunner(text: .success("You drove 500 km."))
        let service = IntelligenceTestFactory.service(runner: runner)
        let text = await service.text(for: .statsWhy, facts: facts)
        XCTAssertNil(text)
    }

    func testTooLongOrMarkupIsRejected() async {
        let long = StubIntelligenceRunner(text: .success(String(repeating: "a", count: 400)))
        let longText = await IntelligenceTestFactory.service(runner: long).text(for: .tripNote, facts: facts)
        XCTAssertNil(longText)
        let link = StubIntelligenceRunner(text: .success("See https://example.com"))
        let linkText = await IntelligenceTestFactory.service(runner: link).text(for: .tripNote, facts: facts)
        XCTAssertNil(linkText)
    }

    func testTimeoutReturnsNil() async {
        let runner = StubIntelligenceRunner(text: .success("You drove 412 km."), delay: .seconds(5))
        let service = IntelligenceTestFactory.service(runner: runner, timeout: .milliseconds(100))
        let started = ContinuousClock.now
        let text = await service.text(for: .statsWhy, facts: facts)
        XCTAssertNil(text)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
    }

    func testModelErrorReturnsNil() async {
        let runner = StubIntelligenceRunner(text: .failure(.modelFailed))
        let text = await IntelligenceTestFactory.service(runner: runner).text(for: .statsWhy, facts: facts)
        XCTAssertNil(text)
    }

    func testPickOutOfRangeOrEmptyIsNil() async {
        let runner = StubIntelligenceRunner(pick: 5)
        let service = IntelligenceTestFactory.service(runner: runner)
        let outOfRange = await service.pick(.expenseCategory, context: "Shell", options: ["fuel", "service"])
        XCTAssertNil(outOfRange)
        let noOptions = await service.pick(.expenseCategory, context: "Shell", options: [])
        XCTAssertNil(noOptions)
        let blank = await service.pick(.expenseCategory, context: "   \n ", options: ["fuel"])
        XCTAssertNil(blank)
        XCTAssertEqual(runner.calls.pick, 1, "Empty options or blank context never reach the model")

        runner.pickResult = 1
        let valid = await service.pick(.expenseCategory, context: "Shell", options: ["fuel", "service"])
        XCTAssertEqual(valid, 1)
    }

    func testParseDropsUnknownVehicleAndCategory() async {
        let runner = StubIntelligenceRunner(parse: IntelligenceParsedQuestion(topic: .expenseTotal, period: .thisMonth, vehicleIndex: 3, expenseCategoryRaw: "spaceship"))
        let service = IntelligenceTestFactory.service(runner: runner)
        let parsed = await service.parse(question: "how much", vehicleNames: ["Clio"], categoryRaws: ["fuel"])
        XCTAssertEqual(parsed?.topic, .expenseTotal)
        XCTAssertNil(parsed?.vehicleIndex)
        XCTAssertNil(parsed?.expenseCategoryRaw)
    }
}

final class IntelligenceOutputGuardTests: XCTestCase {
    func testTurkishAndEnglishSeparatorsMatch() {
        XCTAssertNotNil(IntelligenceOutputGuard.validate("Toplam 1.234,5 TL", allowedNumbers: [1_234.5], maxLength: 100))
        XCTAssertNotNil(IntelligenceOutputGuard.validate("Total 1,234.5", allowedNumbers: [1_234.5], maxLength: 100))
        XCTAssertNotNil(IntelligenceOutputGuard.validate("About 1,235 TL", allowedNumbers: [1_234.5], maxLength: 100), "Rounded value is fine")
        XCTAssertNil(IntelligenceOutputGuard.validate("Total 1,300", allowedNumbers: [1_234.5], maxLength: 100))
    }

    func testCollapseTrimsQuotesAndNewlines() {
        XCTAssertEqual(IntelligenceOutputGuard.validate("“Hello\n  there”", allowedNumbers: [], maxLength: 100), "Hello there")
        XCTAssertNil(IntelligenceOutputGuard.validate("   \n ", allowedNumbers: [], maxLength: 100))
    }

    func testMarkupAndLengthAreRejected() {
        XCTAssertNil(IntelligenceOutputGuard.validate("<b>Hi</b>", allowedNumbers: [], maxLength: 100))
        XCTAssertNil(IntelligenceOutputGuard.validate("```code```", allowedNumbers: [], maxLength: 100))
        XCTAssertNil(IntelligenceOutputGuard.validate("abcdef", allowedNumbers: [], maxLength: 5))
    }

    func testClippedInputCapsLength() {
        let clipped = IntelligenceOutputGuard.clippedInput(String(repeating: "x", count: 2_000))
        XCTAssertEqual(clipped.count, IntelligenceOutputGuard.maxInputLength)
    }

    func testDerivedFactsAllowPrintedNumbers() {
        let facts = IntelligenceFacts.derived(from: ["Bu ay 1.250,75 TL harcadın, %32'si yakıt."])
        XCTAssertNotNil(IntelligenceOutputGuard.validate("1.250,75 TL'nin %32'si yakıt.", allowedNumbers: facts.allowedNumbers, maxLength: 100))
        XCTAssertNil(IntelligenceOutputGuard.validate("%45'i yakıt.", allowedNumbers: facts.allowedNumbers, maxLength: 100))
    }
}

final class IntelligenceResultCacheTests: XCTestCase {
    func testEvictsOldestBeyondCapacity() async {
        let cache = IntelligenceResultCache(capacity: 2)
        await cache.store("a", for: "1")
        await cache.store("b", for: "2")
        await cache.store("c", for: "3")
        let first = await cache.value(for: "1")
        let third = await cache.value(for: "3")
        let count = await cache.count
        XCTAssertNil(first)
        XCTAssertEqual(third, "c")
        XCTAssertEqual(count, 2)
        await cache.removeAll()
        let cleared = await cache.count
        XCTAssertEqual(cleared, 0)
    }
}
