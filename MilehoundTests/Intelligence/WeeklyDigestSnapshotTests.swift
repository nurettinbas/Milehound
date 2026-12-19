import SnapshotTesting
import SwiftUI
import XCTest
@testable import Milehound

/// Week summary with the digest line: rule text, generated sentence, and short landscape screens
/// where the line is left out. The line always holds two rows, so both texts have one height.
@MainActor
final class WeeklyDigestSnapshotTests: XCTestCase {
    private struct Harness: View {
        let summary: String
        let line: String?
        @State private var search = ""
        @State private var date: TripDateSection?
        @State private var category: String?
        @State private var vehicle: TripListPage.VehicleFilter?
        @State private var place: UUID?
        @State private var mode: TripsTabListMode = .trips
        @FocusState private var focused: Bool

        var body: some View {
            TripListFiltersBar(
                searchText: $search,
                searchFocused: $focused,
                selectedDateSection: $date,
                selectedCategoryID: $category,
                selectedVehicleFilter: $vehicle,
                selectedPlaceID: $place,
                listMode: $mode,
                weekSummaryText: summary,
                weekDigestLine: line
            )
            .padding(14)
            .glassCard()
        }
    }

    private let digest = WeeklyDigest(start: .distantPast, end: .distantFuture, tripCount: 6, distanceMeters: 72_000, fuelCost: 360, previousTripCount: 4, previousDistanceMeters: 50_000)

    private func bars(sentence: String) -> some View {
        let summary = L10n.weekSummary(distance: DateFormatters.formatDistance(72_000), duration: DateFormatters.formatDuration(5_400))
        return VStack(spacing: 12) {
            Harness(summary: summary, line: WeeklyDigestBuilder.template(digest))
            Harness(summary: summary, line: sentence)
            Harness(summary: summary, line: nil)
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func width(_ posture: MilehoundPosture) -> CGFloat {
        posture.layout.layoutClass == .duoOpen ? (posture.size.width - GlassTokens.hingeGutter) / 2 : min(posture.size.width, 520)
    }

    func testDigestLineAcrossPostures() {
        let sentence = "A busier week than the last: 6 trips against 4, with about ₺360 of fuel."
        MilehoundSnapshotMatrix.assert(
            postures: MilehoundPosture.representative + [.iPhoneSELandscape, .iPhoneWideLandscape],
            height: 420,
            widthForPosture: width
        ) {
            self.bars(sentence: sentence)
        }
    }

    func testDigestLineTurkishAndLargeText() {
        let saved = AppLanguageStore.shared.language
        AppLanguageStore.shared.select(.tr)
        defer { if AppLanguageStore.shared.language != saved { AppLanguageStore.shared.select(saved) } }
        let sentence = "Geçen haftadan daha yoğun bir hafta: 4 yerine 6 yolculuk ve yaklaşık ₺360 yakıt."
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE, .padNarrowSplit], locale: Locale(identifier: "tr_TR"), height: 420, widthForPosture: width) {
            self.bars(sentence: sentence)
        }
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE], dynamicType: .accessibility3, locale: Locale(identifier: "tr_TR"), height: 900, widthForPosture: width, named: "ax3-") {
            self.bars(sentence: sentence)
        }
    }

    func testRuleTextAndSentenceTakeTheSameHeight() {
        let summary = "72 km · 1 h 30 min"
        func height(_ line: String) -> CGFloat {
            let host = UIHostingController(rootView: Harness(summary: summary, line: line))
            return host.sizeThatFits(in: CGSize(width: 375, height: CGFloat.greatestFiniteMagnitude)).height
        }
        XCTAssertEqual(height(WeeklyDigestBuilder.template(digest)), height("A busier week than the last: 6 trips against 4, with about ₺360 of fuel."))
    }
}
