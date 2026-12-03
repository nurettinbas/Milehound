import CoreGraphics
import Foundation

/// Sizes for the live map route card, from the width it actually got and the height left under it.
///
/// The card is about 200 pt wide on the closed Duo cover and over 500 pt on a landscape phone,
/// so one scale factor cannot fit both. Cruise keeps today's sizes on `.regular`.
struct RouteCardMetrics: Equatable {
    enum WidthClass: Equatable {
        /// Under 230 pt: closed Duo upright, Slide Over.
        case narrow
        /// 230–320 pt: every iPhone upright, open Duo upright.
        case regular
        /// Over 320 pt: landscape phones and the closed cover sideways, iPad, book panes.
        case wide
    }

    enum ExpandedLayout: Equatable {
        /// Glyph and distance on top, the sentence under them.
        case stacked
        /// Glyph | distance and action | sentence, in one row. Short landscape screens.
        case inline
    }

    var widthClass: WidthClass
    var layout: ExpandedLayout

    // Cruise and prepare: the thin banner row.
    var bannerGlyph: CGFloat
    var bannerFont: CGFloat

    // Expanded.
    var heroGlyph: CGFloat
    var distanceFont: CGFloat
    var actionFont: CGFloat
    var sentenceFont: CGFloat
    var showsETA: Bool
    var showsThen: Bool
    var showsSentence: Bool

    static let narrowCeiling: CGFloat = 230
    static let wideFloor: CGFloat = 320

    /// Space the card keeps from whatever sits under it.
    static let obstacleGap: CGFloat = 12
    /// The expanded card stops this far above the car's centre when it spans the centre column.
    static let puckClearance: CGFloat = 32
    /// Destination row with ETA, its padding and the hairline.
    static let etaRowHeight: CGFloat = 54
    static let grabberHeight: CGFloat = 16
    static let cardInset: CGFloat = 10
    static let thenChipHeight: CGFloat = 26

    static func widthClass(for width: CGFloat) -> WidthClass {
        if width < narrowCeiling { return .narrow }
        if width > wideFloor { return .wide }
        return .regular
    }

    /// - Parameters:
    ///   - cardWidth: the width the card was laid out at.
    ///   - heightBudget: from the card's top to the first thing under it, minus the gap. Nil when unmeasured.
    ///   - typeScale: Dynamic Type factor, 1 at the default size.
    ///   - isAccessibilitySize: AX text sizes always stack.
    ///   - hasThen: a second maneuver follows closely.
    static func resolve(
        cardWidth: CGFloat,
        heightBudget: CGFloat?,
        typeScale: CGFloat = 1,
        isAccessibilitySize: Bool = false,
        hasThen: Bool = false
    ) -> RouteCardMetrics {
        let widthClass = widthClass(for: cardWidth)
        let scale = min(max(typeScale, 1), 1.6)
        var metrics: RouteCardMetrics
        switch widthClass {
        case .narrow:
            metrics = RouteCardMetrics(
                widthClass: .narrow, layout: .stacked,
                bannerGlyph: 26, bannerFont: 14,
                heroGlyph: 44, distanceFont: 26, actionFont: 15, sentenceFont: 12,
                showsETA: true, showsThen: hasThen, showsSentence: true
            )
        case .regular:
            metrics = RouteCardMetrics(
                widthClass: .regular, layout: .stacked,
                bannerGlyph: 30, bannerFont: 11 * 1.25 + 2,
                heroGlyph: 56, distanceFont: 32, actionFont: 17, sentenceFont: 13,
                showsETA: true, showsThen: hasThen, showsSentence: true
            )
        case .wide:
            metrics = RouteCardMetrics(
                widthClass: .wide, layout: isAccessibilitySize ? .stacked : .inline,
                bannerGlyph: 30, bannerFont: 11 * 1.25 + 2,
                heroGlyph: 52, distanceFont: 34, actionFont: 17, sentenceFont: 13,
                showsETA: true, showsThen: hasThen, showsSentence: true
            )
        }
        metrics.distanceFont *= scale
        metrics.actionFont *= scale
        metrics.sentenceFont *= scale
        metrics.bannerFont *= scale

        guard let heightBudget else { return metrics }
        // Drop in order until the expanded card fits: ETA, the "then" chip, the sentence, then shrink.
        if metrics.expandedHeight > heightBudget { metrics.showsETA = false }
        if metrics.expandedHeight > heightBudget { metrics.showsThen = false }
        if metrics.expandedHeight > heightBudget { metrics.showsSentence = false }
        var shrinkSteps = 0
        while metrics.expandedHeight > heightBudget, shrinkSteps < 4 {
            metrics.heroGlyph *= 0.88
            metrics.distanceFont *= 0.88
            metrics.actionFont = max(13, metrics.actionFont * 0.92)
            shrinkSteps += 1
        }
        return metrics
    }

    /// The expanded card's height with these choices.
    var expandedHeight: CGFloat {
        let textBlock = distanceFont * 1.2 + actionFont * 1.3
        var height = Self.cardInset * 2 + Self.grabberHeight
        switch layout {
        case .stacked:
            height += max(heroGlyph, textBlock)
            if showsSentence { height += 6 + sentenceFont * 1.3 * 2 }
        case .inline:
            height += max(heroGlyph, textBlock, showsSentence ? sentenceFont * 1.3 * 2 : 0)
        }
        if showsThen { height += 6 + Self.thenChipHeight }
        if showsETA { height += Self.etaRowHeight }
        return height
    }

    /// The cruise card: ETA row, hairline, one or two banner lines, grabber.
    var cruiseHeight: CGFloat {
        Self.etaRowHeight + max(bannerGlyph, bannerFont * 1.3 * 2) + 10 + Self.grabberHeight
    }
}

/// Where the big glyph of the turn moment goes: the largest clear square in the live map pane.
///
/// Clear means off the card, the HUD and side controls, the hinge, and a ring around the car's puck,
/// so the glyph never hides the junction it points at.
enum TurnMomentLayout {
    static let edgeInset: CGFloat = 16
    static let gap: CGFloat = 12
    /// Keep-out radius around the puck.
    static let puckClearance: CGFloat = 56
    static let minSide: CGFloat = 96

    /// - Parameters:
    ///   - container: the live map pane, in its own coordinates.
    ///   - puck: the car on screen; the pane centre when unknown (the follow camera centres it).
    ///   - obstacles: card, HUD, controls, hinge band, camera housing.
    ///   - isPad: larger cap.
    /// - Returns: nil when no square of at least `minSide` is free; the card then flashes instead.
    static func frame(
        container: CGSize,
        puck: CGPoint?,
        obstacles: [CGRect],
        isPad: Bool = false
    ) -> CGRect? {
        guard container.width > 1, container.height > 1 else { return nil }
        let bounds = CGRect(origin: .zero, size: container).insetBy(dx: edgeInset, dy: edgeInset)
        let car = puck ?? CGPoint(x: container.width / 2, y: container.height / 2)
        let carBox = CGRect(
            x: car.x - puckClearance, y: car.y - puckClearance,
            width: puckClearance * 2, height: puckClearance * 2
        )
        let blocked = (obstacles + [carBox]).map { $0.insetBy(dx: -gap, dy: -gap) }

        // Above the car first (the road ahead), then beside it.
        let candidates = [
            CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(0, carBox.minY - bounds.minY)),
            CGRect(x: bounds.minX, y: bounds.minY, width: max(0, carBox.minX - bounds.minX), height: bounds.height),
            CGRect(x: carBox.maxX, y: bounds.minY, width: max(0, bounds.maxX - carBox.maxX), height: bounds.height),
        ]
        let cap = min(isPad ? 300 : 240, min(container.width, container.height) * 0.5)
        var best: CGRect?
        for (index, candidate) in candidates.enumerated() {
            let free = clear(candidate, avoiding: blocked)
            let side = min(free.width, free.height, cap)
            guard side >= minSide else { continue }
            let square = CGRect(x: free.midX - side / 2, y: free.midY - side / 2, width: side, height: side)
            // The region above the car wins ties; beside it must be clearly larger.
            if let current = best, index > 0, side <= current.width * 1.15 { continue }
            if best == nil || side > best!.width { best = square }
        }
        return best
    }

    /// Cuts each overlapping obstacle away from `region`, keeping the larger remaining side each time.
    static func clear(_ region: CGRect, avoiding obstacles: [CGRect]) -> CGRect {
        var area = region
        for obstacle in obstacles where area.intersects(obstacle) {
            let pieces = [
                CGRect(x: area.minX, y: area.minY, width: area.width, height: max(0, obstacle.minY - area.minY)),
                CGRect(x: area.minX, y: obstacle.maxY, width: area.width, height: max(0, area.maxY - obstacle.maxY)),
                CGRect(x: area.minX, y: area.minY, width: max(0, obstacle.minX - area.minX), height: area.height),
                CGRect(x: obstacle.maxX, y: area.minY, width: max(0, area.maxX - obstacle.maxX), height: area.height),
            ]
            area = pieces.max { min($0.width, $0.height) < min($1.width, $1.height) } ?? .zero
            if area.isEmpty { return .zero }
        }
        return area
    }
}

/// Plate colours for the expanded card. White ink sits on all of them, so each is deepened
/// from the theme tint until it holds at least 4.5:1 against white (WCAG AA body text).
enum TurnFillPalette {
    static let minimumContrast: Double = 4.5
    /// Filled slices sit this much deeper than the plate, so the fill reads at a glance.
    static let sliceDepth: Double = 0.22
    /// The newest slice, a little deeper again: the front of the fill.
    static let leadDepth: Double = 0.12

    /// The plate under the fill.
    static func plate(from tint: ShellRGB) -> ShellRGB {
        deepened(tint, toContrast: minimumContrast)
    }

    /// Slice `index` of `filled` (0-based). The last filled slice is the lead.
    static func slice(from tint: ShellRGB, index: Int, filled: Int) -> ShellRGB {
        let base = toward(black: plate(from: tint), by: sliceDepth)
        return index == filled - 1 ? toward(black: base, by: leadDepth) : base
    }

    static func contrastWithWhite(_ color: ShellRGB) -> Double {
        1.05 / (luminance(color) + 0.05)
    }

    /// WCAG relative luminance (linearised sRGB).
    static func luminance(_ color: ShellRGB) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
    }

    static func deepened(_ color: ShellRGB, toContrast target: Double) -> ShellRGB {
        var current = color
        var steps = 0
        while contrastWithWhite(current) < target, steps < 40 {
            current = toward(black: current, by: 0.06)
            steps += 1
        }
        return current
    }

    static func toward(black color: ShellRGB, by amount: Double) -> ShellRGB {
        let keep = 1 - min(max(amount, 0), 1)
        return ShellRGB(color.r * keep, color.g * keep, color.b * keep)
    }
}
