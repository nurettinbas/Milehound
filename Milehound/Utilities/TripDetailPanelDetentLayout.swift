import CoreGraphics
import Foundation

/// Where the trip-detail bottom card rests.
enum TripDetailPanelDetent: Equatable {
    /// The historic card: about half the screen, the route stays the hero.
    case rest
    /// Pulled up to just under the navigation bar. The map stays behind it.
    case full
}

/// Pure layout math for the draggable trip-detail card (no UI).
///
/// Heights are measured from the bottom edge of the container the card sits in.
/// The full detent is derived from where the navigation bar ends on screen, so
/// it never covers the back, share or map buttons, whatever the device.
enum TripDetailPanelDetentLayout {
    /// Gap kept between the navigation bar and the top of the full card.
    static let barGap: CGFloat = 8
    /// Overscroll past either detent while dragging.
    static let rubberBand: CGFloat = 28
    /// A flick past this predicted translation picks the detent in its direction.
    static let flickThreshold: CGFloat = 240
    /// Below this travel the full detent is not worth offering (very short windows).
    static let minimumFullGain: CGFloat = 48
    /// Translation under this many points is a tap on the grabber, not a drag.
    static let tapSlop: CGFloat = 8

    static func restHeight(containerHeight: CGFloat) -> CGFloat {
        guard containerHeight > 0 else { return 0 }
        return containerHeight * TripDetailKeyboardLayout.restHeightFraction
    }

    /// `containerMaxY` is the container's bottom edge and `barBottom` the navigation
    /// bar's bottom edge, both in the same (global) coordinate space.
    static func fullHeight(containerHeight: CGFloat, containerMaxY: CGFloat, barBottom: CGFloat) -> CGFloat {
        let rest = restHeight(containerHeight: containerHeight)
        guard containerHeight > 0 else { return 0 }
        let reach = containerMaxY - barBottom - barGap
        return min(containerHeight, max(rest, reach))
    }

    /// Bottom edge of the navigation bar, in the same space as `containerMinY`.
    ///
    /// The card's container is laid out under the navigation bar, so its top edge is
    /// where the bar ends (54 pt bar on iOS 26, 44 or 32 pt before; no constant to keep
    /// in sync). The container's reported top safe-area inset is not used: on the trip
    /// map it still carries the bar although the container already starts under it.
    /// The window's safe top is a floor for a container that starts at the window top.
    static func barBottom(containerMinY: CGFloat, windowSafeTop: CGFloat) -> CGFloat {
        max(containerMinY, max(0, windowSafeTop))
    }

    static func supportsFull(rest: CGFloat, full: CGFloat) -> Bool {
        full - rest >= minimumFullGain
    }

    static func height(for detent: TripDetailPanelDetent, rest: CGFloat, full: CGFloat) -> CGFloat {
        switch detent {
        case .rest:
            return rest
        case .full:
            return supportsFull(rest: rest, full: full) ? full : rest
        }
    }

    /// `translation` is SwiftUI drag translation: positive Y shrinks the bottom card.
    static func draggedHeight(
        detent: TripDetailPanelDetent,
        translation: CGFloat,
        rest: CGFloat,
        full: CGFloat
    ) -> CGFloat {
        let base = height(for: detent, rest: rest, full: full)
        guard supportsFull(rest: rest, full: full) else { return base }
        return clampedHeight(base - translation, rest: rest, full: full)
    }

    static func clampedHeight(_ height: CGFloat, rest: CGFloat, full: CGFloat) -> CGFloat {
        min(max(height, rest - rubberBand), full + rubberBand)
    }

    static func snappedDetent(
        predictedTranslation: CGFloat,
        from detent: TripDetailPanelDetent,
        rest: CGFloat,
        full: CGFloat
    ) -> TripDetailPanelDetent {
        guard supportsFull(rest: rest, full: full) else { return .rest }
        if predictedTranslation < -flickThreshold { return .full }
        if predictedTranslation > flickThreshold { return .rest }
        let base = height(for: detent, rest: rest, full: full)
        let projected = clampedHeight(base - predictedTranslation, rest: rest, full: full)
        return projected >= (rest + full) / 2 ? .full : .rest
    }

    /// Card height once the keyboard is considered. Editing may grow the card,
    /// but a card already pulled up never shrinks when a field is focused.
    static func panelHeight(
        detentHeight: CGFloat,
        containerHeight: CGFloat,
        isEditing: Bool,
        mapPeek: CGFloat
    ) -> CGFloat {
        guard isEditing else { return detentHeight }
        let editing = TripDetailKeyboardLayout.panelHeight(
            containerHeight: containerHeight,
            isEditing: true,
            mapPeek: mapPeek
        )
        return max(detentHeight, editing)
    }
}
