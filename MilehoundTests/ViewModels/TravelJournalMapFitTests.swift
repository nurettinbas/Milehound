import UIKit
import XCTest
@testable import Milehound

final class TravelJournalMapFitTests: XCTestCase {
    private let mapSize = CGSize(width: 500, height: 360)

    func testSplitIgnoresBottomSheet() {
        let split = TravelJournalMapFit.padding(
            style: .split,
            mapExpanded: false,
            mapSize: mapSize,
            topChrome: 44,
            bottomChrome: 200,
            sheetHeight: 400,
            trailingCover: 59,
            homeIndicator: 21
        )
        let sheet = TravelJournalMapFit.padding(
            style: .overlay,
            mapExpanded: false,
            mapSize: mapSize,
            topChrome: 44,
            bottomChrome: 200,
            sheetHeight: 400,
            trailingCover: 59,
            homeIndicator: 21
        )

        XCTAssertEqual(split.bottom, 21, accuracy: 0.5)
        XCTAssertGreaterThan(sheet.bottom, 400)
        XCTAssertEqual(split.right, split.left + 59, accuracy: 0.5)
    }

    func testExpandedSplitDoesNotKeepTheSheetInset() {
        let expanded = TravelJournalMapFit.padding(
            style: .split,
            mapExpanded: true,
            mapSize: mapSize,
            topChrome: 44,
            bottomChrome: 90,
            sheetHeight: 400,
            trailingCover: 59,
            homeIndicator: 21
        )
        XCTAssertLessThan(expanded.bottom, 200)
        XCTAssertEqual(expanded.left, expanded.right, accuracy: 0.5)
    }

    func testClosedCoverLandscapeIsOnlyTheShortSidewaysCover() {
        let cover = MilehoundLayoutResolver.snapshot(
            horizontal: .compact,
            vertical: .compact,
            size: CGSize(width: 640, height: 400),
            idiom: .phone
        )
        let phoneBook = MilehoundLayoutResolver.snapshot(
            horizontal: .regular,
            vertical: .compact,
            size: CGSize(width: 844, height: 390),
            idiom: .phone
        )
        let portrait = MilehoundLayoutResolver.snapshot(
            horizontal: .compact,
            vertical: .regular,
            size: CGSize(width: 390, height: 844),
            idiom: .phone
        )
        XCTAssertTrue(cover.isClosedCoverLandscape)
        XCTAssertFalse(phoneBook.isClosedCoverLandscape)
        XCTAssertFalse(portrait.isClosedCoverLandscape)
        XCTAssertEqual(cover.coverCardWidthForTests, GlassTokens.TravelCornerCardMetrics.compactWidth(screenWidth: 640))
    }

    func testCoverCardPushesTheRouteBesideAndAboveIt() {
        let trailing = TravelJournalMapFit.padding(
            style: .floatingPanel,
            mapExpanded: false,
            mapSize: mapSize,
            topChrome: 54,
            bottomChrome: 34,
            sheetHeight: 400,
            trailingCover: 0,
            homeIndicator: 21,
            coverCardWidth: 200,
            coverCardHeight: 140,
            coverCardIsTrailing: true
        )
        let leading = TravelJournalMapFit.padding(
            style: .floatingPanel,
            mapExpanded: false,
            mapSize: mapSize,
            topChrome: 54,
            bottomChrome: 34,
            sheetHeight: 400,
            trailingCover: 0,
            homeIndicator: 21,
            coverCardWidth: 200,
            coverCardHeight: 140,
            coverCardIsTrailing: false
        )
        XCTAssertGreaterThan(trailing.right, trailing.left)
        XCTAssertGreaterThan(leading.left, leading.right)
        XCTAssertEqual(trailing.bottom, leading.bottom, accuracy: 0.5)
        XCTAssertGreaterThan(trailing.bottom, 140)
    }

    func testIPadCornerCardIsNarrowerThanThePageAndShorterWhenOpen() {
        let page = CGSize(width: 1180, height: 820)
        let compact: CGFloat = 160
        let bottom: CGFloat = 20
        let openSpan = page.height - 80
        let landscape = TravelJournalPadCardMetrics.expandedHeight(
            pageHeight: page.height,
            openSpan: openSpan,
            compact: compact,
            landscape: true,
            bottomInset: bottom
        )
        let portrait = TravelJournalPadCardMetrics.expandedHeight(
            pageHeight: page.width,
            openSpan: page.width - 80,
            compact: compact,
            landscape: false,
            bottomInset: bottom
        )
        XCTAssertEqual(
            TravelJournalPadCardMetrics.width(screenWidth: page.width),
            page.width * 0.44,
            accuracy: 0.5
        )
        XCTAssertEqual(landscape, page.height / 2 - bottom, accuracy: 0.5)
        XCTAssertEqual(portrait, (page.width - 80) * 0.48, accuracy: 0.5)
        XCTAssertLessThan(landscape, page.height / 2)
        XCTAssertGreaterThan(landscape, compact)
    }

    // MARK: - iPad corner card (stacked portrait, floating landscape)

    private func padPadding(
        page: CGSize,
        expanded: Bool,
        trailing: Bool = true,
        cardHeight: CGFloat = 180
    ) -> UIEdgeInsets {
        TravelJournalMapFit.padding(
            style: page.width > page.height ? .floatingPanel : .stacked,
            mapExpanded: expanded,
            mapSize: page,
            topChrome: 74,
            bottomChrome: 20,
            sheetHeight: 0,
            trailingCover: 0,
            homeIndicator: 20,
            coverCardWidth: expanded ? 0 : TravelJournalPadCardMetrics.width(screenWidth: page.width),
            coverCardHeight: expanded ? 0 : cardHeight,
            coverCardIsTrailing: trailing
        )
    }

    func testIPadRouteFramesBesideTheCornerCardOnEveryPadSize() {
        let pages: [CGSize] = [
            CGSize(width: 820, height: 1180),   // 11-inch portrait
            CGSize(width: 1180, height: 820),   // 11-inch landscape
            CGSize(width: 744, height: 1133),   // mini
            CGSize(width: 1376, height: 1032),  // 13-inch landscape
        ]
        for page in pages {
            let card = TravelJournalPadCardMetrics.width(screenWidth: page.width)
            let padding = padPadding(page: page, expanded: false)
            XCTAssertGreaterThan(padding.right, card, "\(page): route clears the card")
            XCTAssertGreaterThan(padding.bottom, 180, "\(page): route sits above the card")
            let usable = page.width - padding.left - padding.right
            XCTAssertGreaterThan(usable, page.width * 0.3, "\(page): a real map area is left")
            XCTAssertGreaterThan(page.height - padding.top - padding.bottom, 200, "\(page)")
        }
    }

    func testIPadExpandedMapDropsTheCardInset() {
        let page = CGSize(width: 1180, height: 820)
        let padding = padPadding(page: page, expanded: true)
        XCTAssertEqual(padding.left, padding.right, accuracy: 0.5)
        XCTAssertLessThan(padding.bottom, 180)
    }

    func testIPadRightToLeftMovesTheCardInsetToTheLeft() {
        let page = CGSize(width: 820, height: 1180)
        let rtl = padPadding(page: page, expanded: false, trailing: false)
        let ltr = padPadding(page: page, expanded: false, trailing: true)
        XCTAssertGreaterThan(rtl.left, rtl.right)
        XCTAssertEqual(rtl.left, ltr.right, accuracy: 0.5)
    }

    func testIPadOpenCardStaysOnScreenOnEveryPadSize() {
        let pages: [(CGSize, Bool)] = [
            (CGSize(width: 820, height: 1180), false),
            (CGSize(width: 1180, height: 820), true),
            (CGSize(width: 744, height: 1133), false),
            (CGSize(width: 1376, height: 1032), true),
        ]
        for (page, landscape) in pages {
            let compact: CGFloat = 170
            let bottom: CGFloat = 20
            let openSpan = page.height - 74 - bottom - 12
            let open = TravelJournalPadCardMetrics.expandedHeight(
                pageHeight: page.height,
                openSpan: openSpan,
                compact: compact,
                landscape: landscape,
                bottomInset: bottom
            )
            XCTAssertGreaterThan(open, compact, "\(page)")
            XCTAssertLessThan(open + bottom, page.height - 74, "\(page): open card stays under the bar")
        }
    }
}

private extension MilehoundLayoutSnapshot {
    var coverCardWidthForTests: CGFloat {
        guard isClosedCoverLandscape else { return 0 }
        return GlassTokens.TravelCornerCardMetrics.compactWidth(screenWidth: size.width)
    }
}
