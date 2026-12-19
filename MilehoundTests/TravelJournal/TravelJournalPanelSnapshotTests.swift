import SnapshotTesting
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import Milehound

/// Travel journal sheet and cards across phone, Duo, and iPad postures. The map is MapKit
/// and not drawn off screen, so these cover the panel the person reads and drags.
@MainActor
final class TravelJournalPanelSnapshotTests: XCTestCase {
    private var container: ModelContainer!
    private var savedTimeZone: TimeZone?

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = true
        // Trip times, day headers and "Night/Afternoon trip" follow the device time zone.
        // The references were recorded in Istanbul; a UTC runner drew other hours.
        savedTimeZone = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "Europe/Istanbul")!
        container = try ModelContainerFactory.makeInMemory()
    }

    override func tearDown() {
        container = nil
        if let savedTimeZone {
            NSTimeZone.default = savedTimeZone
        }
        savedTimeZone = nil
        super.tearDown()
    }

    private func journal(trips: Int, title: String = "Izmir Commutes", note: String? = "Every drive between home and the mall.") -> TravelJournal {
        TravelJournalFixtures.makeJournal(
            id: UUID(uuidString: String(format: "CCCCCCCC-0000-4000-8000-%012X", trips))!,
            title: title,
            note: note,
            tripCount: trips,
            in: container.mainContext
        )
    }

    private func members(of journal: TravelJournal) -> [Trip] {
        journal.trips.sorted { $0.startedAt > $1.startedAt }
    }

    private func panel(
        _ journal: TravelJournal,
        expanded: Bool,
        cornerMode: TravelJournalCornerMode? = nil,
        fillsColumn: Bool = false
    ) -> some View {
        let trips = members(of: journal)
        return TravelJournalEditPanel(
            journal: journal,
            trips: trips,
            dayGroups: TravelJournalDayGroup.groups(for: trips),
            selectedTripID: trips.first?.id,
            places: [],
            restHeight: 0,
            isExpanded: expanded,
            fillsColumn: fillsColumn,
            cornerMode: cornerMode,
            columnTopInset: fillsColumn ? 60 : 0,
            columnBottomInset: fillsColumn ? 24 : 0,
            reduceMotion: true,
            onSelectTrip: { _ in },
            onOpenTrip: { _ in },
            onRemoveTrip: { _ in },
            onEdit: {},
            onToggleExpanded: {},
            onGrabberDragChanged: { _ in },
            onGrabberDragEnded: { _ in }
        )
        .background { AtmosphericBackground(style: .lightweight) }
        .clipShape(RoundedRectangle(cornerRadius: GlassTokens.cardRadius, style: .continuous))
        .modelContainer(container)
    }

    // MARK: - Phone and upright Duo bottom sheet

    func testSheetCompactSummary() {
        let large = journal(trips: 150)
        MilehoundSnapshotMatrix.assert(
            postures: [.iPhoneSE, .iPhone, .closedCoverPortrait, .uprightDuo],
            height: 300
        ) {
            self.panel(large, expanded: false)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    func testSheetExpandedListsTheNewestTrips() {
        let large = journal(trips: 150)
        MilehoundSnapshotMatrix.assert(
            postures: [.iPhoneSE, .iPhone, .uprightDuo],
            height: 620
        ) {
            self.panel(large, expanded: true)
        }
    }

    func testSheetSingleTripAndEmptyJournal() {
        let single = journal(trips: 1, title: "One Drive", note: nil)
        let empty = journal(trips: 0, title: "Nothing Yet", note: nil)
        MilehoundSnapshotMatrix.assert(postures: [.iPhone], height: 420, named: "single-") {
            self.panel(single, expanded: true)
        }
        MilehoundSnapshotMatrix.assert(postures: [.iPhone], height: 300, named: "empty-") {
            self.panel(empty, expanded: true)
        }
    }

    func testSheetLongTitleAndNoteWrapWithoutClipping() {
        let long = journal(
            trips: 12,
            title: "Summer along the Aegean coast with every stop between Izmir and Bodrum",
            note: "A long note that keeps going so the summary has to wrap over several lines and still leave room for the trip, distance, and fuel chips below it."
        )
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE], height: 360) {
            self.panel(long, expanded: false)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    func testSheetAccessibilityTypeAndRightToLeft() {
        let large = journal(trips: 150)
        MilehoundSnapshotMatrix.assert(postures: [.iPhone], dynamicType: .accessibility3, height: 620) {
            self.panel(large, expanded: true)
        }
        MilehoundSnapshotMatrix.assert(
            postures: [.iPhone],
            schemes: [("light", .light)],
            height: 620,
            named: "rtl-"
        ) {
            self.panel(large, expanded: true)
                .environment(\.layoutDirection, .rightToLeft)
        }
    }

    // MARK: - iPad and landscape corner card

    func testPadCornerCardCompactAndOpen() {
        let large = journal(trips: 150)
        let pads: [MilehoundPosture] = [.padPortrait, .padLandscape, .padMini, .pad13Landscape]
        let width: (MilehoundPosture) -> CGFloat = { TravelJournalPadCardMetrics.width(screenWidth: $0.size.width) }
        MilehoundSnapshotMatrix.assert(postures: pads, height: 190, widthForPosture: width, named: "compact-") {
            self.panel(large, expanded: false, cornerMode: .compact)
        }
        MilehoundSnapshotMatrix.assert(postures: pads, height: 460, widthForPosture: width, named: "open-") {
            self.panel(large, expanded: true, cornerMode: .expanded)
        }
    }

    func testClosedCoverLandscapeCornerCard() {
        let large = journal(trips: 150)
        let width: (MilehoundPosture) -> CGFloat = {
            GlassTokens.TravelCornerCardMetrics.compactWidth(screenWidth: $0.size.width)
        }
        MilehoundSnapshotMatrix.assert(
            postures: [.closedCoverLandscape, .iPhoneWideLandscape],
            height: 340,
            widthForPosture: width
        ) {
            self.panel(large, expanded: true, cornerMode: .expanded)
        }
    }

    // MARK: - Open book and narrow iPad split column

    func testColumnListsEveryDay() {
        let large = journal(trips: 150)
        MilehoundSnapshotMatrix.assert(
            postures: [.openBookHalf],
            height: 900,
            widthForPosture: { min($0.size.width / 2, 420) }
        ) {
            self.panel(large, expanded: true, fillsColumn: true)
        }
    }

    /// iPad Slide Over and a one-third split are phone-sized: the full-width bottom sheet.
    func testPadNarrowSplitUsesThePhoneSheet() {
        let large = journal(trips: 150)
        MilehoundSnapshotMatrix.assert(postures: [.padNarrowSplit], height: 620) {
            self.panel(large, expanded: true)
        }
    }
}
