import SnapshotTesting
import SwiftUI
import UIKit
import XCTest
@testable import Milehound

/// New Apple Intelligence surfaces across the posture matrix. References are recorded only when
/// missing; nothing here re-records an existing image.
@MainActor
final class IntelligenceSnapshotTests: XCTestCase {
    private static let lastFull = Date(timeIntervalSince1970: 1_797_163_200)

    // MARK: Ask panel

    private func session(mayReveal: Bool = true, understood: Bool = true) -> AssistantSession {
        let vehicle = AssistantSession.VehicleRef(id: UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000f2")!, name: "Expense QA")
        return AssistantSession(
            resolveVehicles: { [vehicle] },
            modelParse: { _, _, _ in nil },
            answerQuery: { query in
                var answer = MilehoundQueryAnswer(query: query)
                guard understood else { return answer }
                answer.primary = .currency(6_250)
                answer.rows = [
                    .init(id: "service", label: .category("service"), value: .currency(3_500), share: 0.56),
                    .init(id: "fuel", label: .category("fuel"), value: .currency(2_000), share: 0.32),
                    .init(id: "accessory", label: .category("accessory"), value: .currency(600), share: 0.096),
                ]
                return answer
            },
            mayReveal: { mayReveal }
        )
    }

    private func settle(_ session: AssistantSession) async throws {
        for _ in 0..<50 where session.phase == .loading {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func panelWidth(_ posture: MilehoundPosture) -> CGFloat {
        let style = AssistantPanelStyle.resolve(posture.layout)
        return AssistantPanelStyle.regionWidth(for: style, containerWidth: posture.size.width)
    }

    private func panel(_ session: AssistantSession, posture: MilehoundPosture? = nil) -> some View {
        let showsClose = posture.map { AssistantPanelStyle.resolve($0.layout) != .bottomPanel } ?? false
        return AssistantPanelContent(session: session, showsClose: showsClose)
            .glassCard(contentInset: 0)
            .padding(AssistantPanelStyle.sideInset)
            .frame(maxHeight: .infinity, alignment: .top)
    }

    func testAskPanelIdleAcrossPostures() {
        let idle = session()
        MilehoundSnapshotMatrix.assert(postures: MilehoundPosture.all, height: 520, widthForPosture: panelWidth) {
            self.panel(idle)
        }
    }

    func testAskPanelAnswered() async throws {
        let answered = session()
        answered.ask("Expense QA bu ay ne kadar harcadım")
        try await settle(answered)
        MilehoundSnapshotMatrix.assert(height: 620, widthForPosture: panelWidth) {
            self.panel(answered)
        }
    }

    func testAskPanelNotUnderstoodAndLocked() async throws {
        let confused = session()
        confused.ask("Merhaba")
        try await settle(confused)
        let locked = session(mayReveal: false)
        locked.ask("bu ay ne kadar harcadım")
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE, .padPortrait], height: 420, widthForPosture: panelWidth, named: "not-understood-") {
            self.panel(confused)
        }
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE, .padPortrait], height: 420, widthForPosture: panelWidth, named: "locked-") {
            self.panel(locked)
        }
    }

    // MARK: Commute, follow-up, empty scope

    /// 15 Dec 2026 noon UTC: "March" resolves to March 2026, "February" to February 2026.
    private static let commuteNow = Date(timeIntervalSince1970: 1_797_336_000)

    private func commuteSession(basis: MilehoundScopeBasis = .savedPlaces, empty: Bool = false) -> AssistantSession {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return AssistantSession(
            resolveVehicles: { [] },
            modelParse: { _, _, _ in nil },
            answerQuery: { query in
                var answer = MilehoundQueryAnswer(query: query)
                answer.scopeBasis = query.tripScope == .all ? nil : basis
                guard !empty else { return answer }
                let isFebruary = query.month?.month == 2
                answer.primary = .currency(isFebruary ? 110 : 360)
                answer.secondary = .count(isFebruary ? 2 : 6)
                answer.tertiary = .distance(meters: isFebruary ? 24_000 : 72_000)
                return answer
            },
            now: { Self.commuteNow },
            calendar: calendar
        )
    }

    func testAskPanelCommuteAcrossPostures() async throws {
        let commute = commuteSession()
        commute.ask("Mart'ta işe gidip gelmek kaça mal oldu?")
        try await settle(commute)
        XCTAssertNotNil(commute.answeredReply?.basisNote)
        MilehoundSnapshotMatrix.assert(postures: MilehoundPosture.all, height: 640, widthForPosture: panelWidth) {
            self.panel(commute)
        }
    }

    func testAskPanelFollowUp() async throws {
        let followUp = commuteSession()
        followUp.ask("Mart'ta işe gidip gelmek kaça mal oldu?")
        try await settle(followUp)
        followUp.ask("ya Şubat'ta?")
        try await settle(followUp)
        XCTAssertEqual(followUp.answeredReply?.isFollowUp, true)
        MilehoundSnapshotMatrix.assert(height: 640, widthForPosture: panelWidth, named: "follow-up-") {
            self.panel(followUp)
        }
    }

    func testAskPanelEmptyScopeSuggestsPlaces() async throws {
        let empty = commuteSession(basis: .businessCategory, empty: true)
        empty.ask("Mart'ta işe gidip gelmek kaça mal oldu?")
        try await settle(empty)
        XCTAssertEqual(empty.answeredReply?.suggestsAddingPlaces, true)
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE, .closedCoverLandscape, .openBookHalf, .padNarrowSplit, .padPortrait], height: 560, widthForPosture: panelWidth, named: "empty-") {
            self.panel(empty)
        }
    }

    func testAskPanelCommuteTurkishAndLargeText() async throws {
        let saved = AppLanguageStore.shared.language
        AppLanguageStore.shared.select(.tr)
        defer { if AppLanguageStore.shared.language != saved { AppLanguageStore.shared.select(saved) } }
        let commute = commuteSession()
        commute.ask("Mart'ta işe gidip gelmek kaça mal oldu?")
        try await settle(commute)
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE, .closedCoverPortrait, .padNarrowSplit, .padPortrait], locale: Locale(identifier: "tr_TR"), height: 680, widthForPosture: panelWidth) {
            self.panel(commute)
        }
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE, .openBookHalf], dynamicType: .accessibility3, locale: Locale(identifier: "tr_TR"), height: 1_200, widthForPosture: panelWidth, named: "ax3-") {
            self.panel(commute)
        }
    }

    func testAskPanelAccessibilitySize() {
        let idle = session()
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE, .openBookHalf], dynamicType: .accessibility3, height: 900, widthForPosture: panelWidth) {
            self.panel(idle)
        }
    }

    // MARK: Fuel status

    private func insight(level: FuelTankLevel?, deviation: Double? = nil, consumed: Double? = nil, capacity: Bool = true) -> VehicleFuelInsight {
        VehicleFuelInsight(
            vehicleName: "Fuel Seed",
            level: level,
            deviationPercent: deviation,
            deviationIntervalCount: deviation == nil ? 0 : 2,
            consumedSinceFullLitres: consumed,
            lastFullFill: consumed == nil ? level?.lastFullFill : Self.lastFull,
            hasTankCapacity: capacity
        )
    }

    private func fuelList(_ insights: [VehicleFuelInsight]) -> some View {
        List {
            ForEach(Array(insights.enumerated()), id: \.offset) { _, insight in
                Section { VehicleFuelStatusRows(insight: insight) }
            }
        }
        .listStyle(.insetGrouped)
        .glassListChrome(showsAtmosphere: false)
        .scrollDisabled(true)
    }

    func testFuelStatusStates() {
        let normal = FuelTankLevel(litres: 41.3, capacity: 50, rangeKm: 570, lastFullFill: Self.lastFull, basis: .measured)
        let low = FuelTankLevel(litres: 6, capacity: 50, rangeKm: 85, lastFullFill: Self.lastFull, basis: .setting)
        let states = [
            insight(level: normal, deviation: 8.4),
            insight(level: low),
            insight(level: nil, consumed: 18.2, capacity: false),
            insight(level: nil, capacity: false),
            insight(level: nil, capacity: true),
        ]
        MilehoundSnapshotMatrix.assert(
            postures: [.iPhoneSE, .closedCoverPortrait, .openBookHalf, .padPortrait],
            height: 900,
            widthForPosture: { $0.layout.layoutClass == .duoOpen ? ($0.size.width - GlassTokens.hingeGutter) / 2 : min($0.size.width, GlassTokens.paneCardMaxWidth * 1.5) }
        ) {
            self.fuelList(states)
        }
    }

    func testFuelStatusAccessibilitySize() {
        let normal = FuelTankLevel(litres: 41.3, capacity: 50, rangeKm: 570, lastFullFill: Self.lastFull, basis: .measured)
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE], dynamicType: .accessibility3, height: 700) {
            self.fuelList([self.insight(level: normal, deviation: -6)])
        }
    }

    // MARK: Siri snippet and scan preview

    func testQueryAnswerSnippet() {
        var answer = MilehoundQueryAnswer(query: MilehoundQuery(topic: .expenseTotal))
        answer.primary = .currency(6_250)
        answer.rows = [
            .init(id: "service", label: .category("service"), value: .currency(3_500), share: 0.56),
            .init(id: "fuel", label: .category("fuel"), value: .currency(2_000), share: 0.32),
        ]
        let sentence = MilehoundQueryFormatter.sentence(for: answer)
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE, .padPortrait], height: 260, widthForPosture: { min($0.size.width, 400) }) {
            QueryAnswerSnippetView(sentence: sentence, answer: answer)
        }
    }

    func testScanPhotoPreviewHighlight() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400), format: format).image { context in
            UIColor.darkGray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 72, weight: .bold),
                .foregroundColor: UIColor.green,
            ]
            ("084512" as NSString).draw(at: CGPoint(x: 150, y: 150), withAttributes: attributes)
        }
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE, .padPortrait], height: 380, widthForPosture: { min($0.size.width, 440) }) {
            ScanPhotoPreview(image: image, isScanning: false, highlight: CGRect(x: 0.23, y: 0.36, width: 0.55, height: 0.25))
                .padding()
        }
    }
}

final class FuelDeviationTextTests: XCTestCase {
    func testOnTargetAndSignedDeviation() {
        XCTAssertEqual(
            VehicleFuelStatusSection.deviationText(1.4, fills: 3),
            String(format: L10n.string("vehicles.fuel_status.deviation.on_target"), 3)
        )
        XCTAssertEqual(
            VehicleFuelStatusSection.deviationText(8.4, fills: 3),
            String(format: L10n.string("vehicles.fuel_status.deviation.more"), 3, 8)
        )
        XCTAssertEqual(
            VehicleFuelStatusSection.deviationText(-6.6, fills: 4),
            String(format: L10n.string("vehicles.fuel_status.deviation.less"), 4, 7)
        )
    }
}

private extension AssistantSession {
    var answeredReply: Reply? {
        if case .answered(let reply) = phase { return reply }
        return nil
    }
}
