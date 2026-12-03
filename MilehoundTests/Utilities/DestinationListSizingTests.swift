import SwiftUI
import UIKit
import XCTest
@testable import Milehound

final class DestinationListSizingTests: XCTestCase {
    private struct LayoutCase {
        var name: String
        var size: CGSize
        var horizontal: UserInterfaceSizeClass
        var vertical: UserInterfaceSizeClass
        var idiom: UIUserInterfaceIdiom
        var rows: CGFloat
    }

    /// The same nine shells the destination-sheet snapshots render.
    private let layouts: [LayoutCase] = [
        LayoutCase(name: "phone", size: CGSize(width: 390, height: 844), horizontal: .compact, vertical: .regular, idiom: .phone, rows: 4.5),
        LayoutCase(name: "phone-landscape", size: CGSize(width: 844, height: 390), horizontal: .compact, vertical: .compact, idiom: .phone, rows: 2.5),
        LayoutCase(name: "phone-book", size: CGSize(width: 1600, height: 402), horizontal: .regular, vertical: .compact, idiom: .phone, rows: 2.5),
        LayoutCase(name: "duo-closed-portrait", size: CGSize(width: 402, height: 874), horizontal: .compact, vertical: .regular, idiom: .phone, rows: 4.5),
        LayoutCase(name: "duo-closed-landscape", size: CGSize(width: 874, height: 402), horizontal: .compact, vertical: .compact, idiom: .phone, rows: 2.5),
        LayoutCase(name: "duo-open-portrait", size: CGSize(width: 680, height: 1100), horizontal: .regular, vertical: .regular, idiom: .phone, rows: 6.5),
        LayoutCase(name: "duo-open-book", size: CGSize(width: 1600, height: 1100), horizontal: .regular, vertical: .regular, idiom: .phone, rows: 6.5),
        LayoutCase(name: "pad-portrait", size: CGSize(width: 820, height: 1180), horizontal: .regular, vertical: .regular, idiom: .pad, rows: 6.5),
        LayoutCase(name: "pad-landscape", size: CGSize(width: 1180, height: 820), horizontal: .regular, vertical: .regular, idiom: .pad, rows: 6.5),
    ]

    func testVisibleRowsForEveryLiveMapShell() {
        for layout in layouts {
            let resolved = MilehoundLayoutResolver.resolve(
                horizontal: layout.horizontal,
                vertical: layout.vertical,
                size: layout.size,
                idiom: layout.idiom
            )
            XCTAssertEqual(
                DestinationListSizing.visibleRows(layoutClass: resolved, isAccessibilitySize: false),
                layout.rows,
                layout.name
            )
            let accessible = DestinationListSizing.visibleRows(layoutClass: resolved, isAccessibilitySize: true)
            XCTAssertEqual(accessible, max(DestinationListSizing.floorRows, layout.rows - 1), layout.name)
        }
    }

    func testBoxStaysInsideTheSheetOnEveryShell() {
        let row: CGFloat = 56
        let chrome: CGFloat = 220
        let content: CGFloat = 12 * row
        for layout in layouts {
            let height = DestinationListSizing.boxHeight(
                available: layout.size.height,
                chrome: chrome,
                contentHeight: content,
                rows: layout.rows,
                rowHeight: row
            )
            XCTAssertLessThanOrEqual(height, layout.rows * row, layout.name)
            XCTAssertLessThanOrEqual(height + chrome, layout.size.height, layout.name)
            XCTAssertGreaterThan(height, 0, layout.name)
        }
    }

    func testShortListDoesNotLeaveEmptySpace() {
        let height = DestinationListSizing.boxHeight(
            available: 844,
            chrome: 200,
            contentHeight: 80,
            rows: 4.5,
            rowHeight: 56
        )
        XCTAssertEqual(height, 80)
    }

    func testKeyboardLeavesTheSearchFieldRoom() {
        let height = DestinationListSizing.boxHeight(
            available: 340,
            chrome: 200,
            contentHeight: 800,
            rows: 4.5,
            rowHeight: 56
        )
        XCTAssertEqual(height, 140)
        XCTAssertLessThanOrEqual(height + 200, 340)
    }

    func testVeryShortSheetFallsBackToTheRowCap() {
        let height = DestinationListSizing.boxHeight(
            available: 180,
            chrome: 200,
            contentHeight: 800,
            rows: 2.5,
            rowHeight: 56
        )
        XCTAssertEqual(height, 140)
    }

    func testUnknownSheetHeightUsesTheRowCap() {
        let height = DestinationListSizing.boxHeight(
            available: 0,
            chrome: 0,
            contentHeight: 0,
            rows: 4.5,
            rowHeight: 56
        )
        XCTAssertEqual(height, 252)
    }
}
