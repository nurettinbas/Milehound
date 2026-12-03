import CoreGraphics
import Foundation

/// How tall the destination sheet's scrolling list may be.
/// The row cap depends on the screen class. The height cap is whatever room the sheet
/// has left after the header, the current destination, and the search field.
enum DestinationListSizing {
    /// A half row at the bottom shows that the list continues.
    static let floorRows: CGFloat = 1.5
    /// One saved-place row at the default text size. The sheet scales this with Dynamic Type.
    static let rowHeight: CGFloat = 56

    static func visibleRows(layoutClass: MilehoundLayoutClass, isAccessibilitySize: Bool) -> CGFloat {
        let base: CGFloat
        switch layoutClass {
        case .phone:
            base = 4.5
        case .phoneLandscape:
            base = 2.5
        case .duoOpen, .pad:
            base = 6.5
        }
        guard isAccessibilitySize else { return base }
        return max(floorRows, base - 1)
    }

    /// Height of the scrolling viewport, not the glass padding around it.
    ///
    /// Returns the smaller of the list's own height, the row cap, and the room left in the sheet.
    /// A short list does not leave an empty box. When the sheet has no room left under the chrome,
    /// the row cap is returned and the sheet's outer scroll is the fallback.
    static func boxHeight(
        available: CGFloat,
        chrome: CGFloat,
        contentHeight: CGFloat,
        rows: CGFloat,
        rowHeight: CGFloat
    ) -> CGFloat {
        let rowCapHeight = max(rows, 0) * max(rowHeight, 0)
        guard rowCapHeight > 0 else { return 0 }
        let content = contentHeight > 0 ? contentHeight : rowCapHeight
        guard available > 0 else { return min(content, rowCapHeight) }
        let heightCap = available - max(chrome, 0)
        guard heightCap > 0 else { return min(content, rowCapHeight) }
        return min(content, rowCapHeight, heightCap)
    }
}
