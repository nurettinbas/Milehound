import XCTest
@testable import Milehound

@MainActor
final class AssistantSessionTests: XCTestCase {
    private let clio = AssistantSession.VehicleRef(id: UUID(), name: "Clio")
    private let egea = AssistantSession.VehicleRef(id: UUID(), name: "Egea")

    private final class Recorder {
        var modelCalls = 0
        var queries: [MilehoundQuery] = []
    }

    private func session(
        context: UUID? = nil,
        model: IntelligenceParsedQuestion? = nil,
        mayReveal: Bool = true,
        recorder: Recorder
    ) -> AssistantSession {
        AssistantSession(
            contextVehicleID: context,
            resolveVehicles: { [clio, egea] in [clio, egea] },
            modelParse: { _, _, _ in
                recorder.modelCalls += 1
                return model
            },
            answerQuery: { query in
                recorder.queries.append(query)
                var answer = MilehoundQueryAnswer(query: query)
                answer.primary = .currency(6_250)
                return answer
            },
            mayReveal: { mayReveal }
        )
    }

    func testKeywordParserAnswersWithoutModel() async {
        let recorder = Recorder()
        let phase = await session(recorder: recorder).resolve("Egea ile bu ay ne kadar harcadım")
        XCTAssertEqual(recorder.modelCalls, 0)
        XCTAssertEqual(recorder.queries.first?.vehicleID, egea.id)
        XCTAssertEqual(recorder.queries.first?.topic, .expenseTotal)
        guard case .answered(let reply) = phase else { return XCTFail("Expected an answer") }
        XCTAssertFalse(reply.usedModel)
        XCTAssertFalse(reply.sentence.isEmpty)
    }

    func testModelFallbackWhenKeywordsFail() async {
        let recorder = Recorder()
        let parsed = IntelligenceParsedQuestion(topic: .fuelSpend, period: .lastMonth, vehicleIndex: 0, expenseCategoryRaw: nil)
        let phase = await session(model: parsed, recorder: recorder).resolve("Arabaya geçen sefer ne gitti")
        XCTAssertEqual(recorder.modelCalls, 1)
        XCTAssertEqual(recorder.queries.first, MilehoundQuery(topic: .fuelSpend, period: .lastMonth, vehicleID: clio.id))
        guard case .answered(let reply) = phase else { return XCTFail("Expected an answer") }
        XCTAssertTrue(reply.usedModel)
    }

    func testNotUnderstoodWhenBothFail() async {
        let recorder = Recorder()
        let phase = await session(recorder: recorder).resolve("Merhaba")
        XCTAssertEqual(phase, .notUnderstood)
        XCTAssertTrue(recorder.queries.isEmpty)
    }

    func testContextVehicleIsTheFallback() async {
        let recorder = Recorder()
        _ = await session(context: egea.id, recorder: recorder).resolve("bu ay ne kadar harcadım")
        XCTAssertEqual(recorder.queries.first?.vehicleID, egea.id)

        let outOfRange = IntelligenceParsedQuestion(topic: .expenseTotal, period: .thisMonth, vehicleIndex: 9, expenseCategoryRaw: nil)
        let second = Recorder()
        _ = await session(context: egea.id, model: outOfRange, recorder: second).resolve("xyz")
        XCTAssertEqual(second.queries.first?.vehicleID, egea.id)
    }

    func testLockedNeverQueries() {
        let recorder = Recorder()
        let locked = session(mayReveal: false, recorder: recorder)
        locked.ask("bu ay ne kadar harcadım")
        XCTAssertEqual(locked.phase, .locked)
        XCTAssertTrue(recorder.queries.isEmpty)
        XCTAssertEqual(recorder.modelCalls, 0)
    }

    func testBlankQuestionIsIgnored() {
        let recorder = Recorder()
        let idle = session(recorder: recorder)
        idle.ask("   \n")
        XCTAssertEqual(idle.phase, .idle)
    }

    func testAskMovesToAnswered() async throws {
        let recorder = Recorder()
        let asking = session(recorder: recorder)
        asking.ask("bu ay ne kadar harcadım")
        XCTAssertEqual(asking.phase, .loading)
        for _ in 0..<50 where asking.phase == .loading {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard case .answered = asking.phase else { return XCTFail("Still \(asking.phase)") }
    }

    func testCancelKeepsLoadingFromBeingOverwritten() async throws {
        let recorder = Recorder()
        let asking = session(recorder: recorder)
        asking.ask("bu ay ne kadar harcadım")
        asking.cancel()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(asking.phase, .loading)
    }

    func testSourceDestination() {
        let vehicleID = UUID()
        XCTAssertEqual(AssistantSession.sourceDestination(for: MilehoundQuery(topic: .expenseTotal, vehicleID: vehicleID)), .vehicle(vehicleID))
        XCTAssertEqual(AssistantSession.sourceDestination(for: MilehoundQuery(topic: .distance)), .trips)
        XCTAssertEqual(AssistantSession.sourceDestination(for: MilehoundQuery(topic: .tripCount)), .trips)
        XCTAssertEqual(AssistantSession.sourceDestination(for: MilehoundQuery(topic: .fuelSpend)), .stats)
    }

    func testExampleKeysAreLocalized() {
        for key in AssistantSession.exampleKeys {
            XCTAssertNotEqual(L10n.string(key), key, key)
        }
    }
}

final class AssistantPanelStyleTests: XCTestCase {
    func testEveryPostureResolvesToItsFamily() {
        let expected: [(MilehoundPosture, AssistantPanelStyle)] = [
            (.iPhone, .bottomPanel),
            (.iPhoneSE, .bottomPanel),
            (.iPhoneSELandscape, .bottomPanel),
            (.iPhoneWideLandscape, .bookPane),
            (.closedCoverPortrait, .bottomPanel),
            (.closedCoverLandscape, .bottomPanel),
            (.uprightDuo, .bottomPanel),
            (.openBookFlat, .bookPane),
            (.openBookHalf, .bookPane),
            (.padPortrait, .floating),
            (.padLandscape, .floating),
            (.padMini, .floating),
            (.pad13Landscape, .floating),
            (.padNarrowSplit, .bottomPanel),
        ]
        XCTAssertEqual(expected.count, MilehoundPosture.all.count)
        for (posture, style) in expected {
            XCTAssertEqual(AssistantPanelStyle.resolve(posture.layout), style, posture.name)
        }
    }

    func testRegionWidths() {
        XCTAssertEqual(AssistantPanelStyle.regionWidth(for: .bottomPanel, containerWidth: 393), 393)
        XCTAssertEqual(AssistantPanelStyle.regionWidth(for: .bookPane, containerWidth: 1600), (1600 - GlassTokens.hingeGutter) / 2)
        XCTAssertEqual(
            AssistantPanelStyle.regionWidth(for: .floating, containerWidth: 1180),
            GlassTokens.floatingPanelWidth + 2 * AssistantPanelStyle.sideInset
        )
        XCTAssertEqual(AssistantPanelStyle.regionWidth(for: .floating, containerWidth: 300), 300, "Never wider than the window")
        XCTAssertEqual(AssistantPanelStyle.regionWidth(for: .bookPane, containerWidth: 10), 0)
    }

    func testBookPaneNeverCrossesHinge() {
        for posture in [MilehoundPosture.openBookFlat, .openBookHalf, .iPhoneWideLandscape] {
            let pane = AssistantPanelStyle.regionWidth(for: .bookPane, containerWidth: posture.size.width)
            XCTAssertLessThanOrEqual(pane * 2 + GlassTokens.hingeGutter, posture.size.width + 0.5, posture.name)
        }
    }
}
