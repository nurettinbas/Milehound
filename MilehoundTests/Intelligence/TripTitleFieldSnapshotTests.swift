import SnapshotTesting
import SwiftUI
import XCTest
@testable import Milehound

/// Title field of the trip edit panel: automatic title as placeholder, and a long user title.
@MainActor
final class TripTitleFieldSnapshotTests: XCTestCase {
    private struct Harness: View {
        @State var text: String
        let automaticTitle: String
        @FocusState private var focus: TripDetailFocusedField?

        var body: some View {
            TripTitleField(text: $text, automaticTitle: automaticTitle, focus: $focus, onSubmit: {})
                .padding(14)
                .glassCard()
        }
    }

    private func fields() -> some View {
        VStack(spacing: 12) {
            Harness(text: "", automaticTitle: L10n.string("trip.title.to_work"))
            Harness(text: "Çocukları okuldan alıp yüzme kursuna bırakma turu", automaticTitle: L10n.string("trip.title.evening"))
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func fieldWidth(_ posture: MilehoundPosture) -> CGFloat {
        posture.layout.layoutClass == .duoOpen ? (posture.size.width - GlassTokens.hingeGutter) / 2 : min(posture.size.width, 520)
    }

    func testTitleFieldAcrossPostures() {
        MilehoundSnapshotMatrix.assert(
            postures: [.iPhoneSE, .closedCoverLandscape, .openBookHalf, .padPortrait, .padNarrowSplit],
            height: 260,
            widthForPosture: fieldWidth
        ) {
            self.fields()
        }
    }

    func testTitleFieldTurkishAndLargeText() {
        let saved = AppLanguageStore.shared.language
        AppLanguageStore.shared.select(.tr)
        defer { if AppLanguageStore.shared.language != saved { AppLanguageStore.shared.select(saved) } }
        MilehoundSnapshotMatrix.assert(
            postures: [.iPhoneSE],
            dynamicType: .accessibility3,
            locale: Locale(identifier: "tr_TR"),
            height: 420,
            widthForPosture: fieldWidth,
            named: "ax3-"
        ) {
            self.fields()
        }
    }
}
