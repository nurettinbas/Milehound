import SwiftUI

// MARK: - Cards

/// Every Stats card in arrival order, each with its own way in.
enum StatsEntranceCard: String, CaseIterable {
    case filter
    case goal
    case period
    case metrics
    case vehicles
    case daily
    case weekday
    case habits
    case mix
    case categories

    var motion: CardEntranceMotion {
        switch self {
        case .filter: CardEntranceMotion(x: 0, y: -0.7)
        // The pair closes in from both sides.
        case .goal: CardEntranceMotion(x: -1.6, y: 0.2)
        case .period: CardEntranceMotion(x: 1.6, y: 0.2)
        case .metrics: .rise
        case .daily: CardEntranceMotion(x: -1.3, y: 0.7)
        case .weekday: CardEntranceMotion(x: 1.3, y: 0.7)
        case .habits: CardEntranceMotion(x: -1.3, y: 0.4)
        case .mix: CardEntranceMotion(x: 0, y: 0.5, extraScale: 0.07, anchor: .center)
        // Drives in from the side.
        case .vehicles: CardEntranceMotion(x: -2.4, y: 0)
        case .categories: CardEntranceMotion(x: 0, y: 1.5)
        }
    }
}

/// Stats is rebuilt on every tab visit, so "already entered" has to outlive the view.
@MainActor
enum StatsTabSession {
    static var hasEntered = false

    /// Wider than Recap's step: three cards share the first screen, and each should be seen arriving.
    static func stepMilliseconds(_ style: RecapEntranceStyle) -> Int {
        style == .full ? 150 : style.stepMilliseconds
    }
}

// MARK: - Chart reveal

private struct StatsRevealCardKey: EnvironmentKey {
    static let defaultValue: StatsEntranceCard? = nil
}

private struct StatsRevealPageKey: EnvironmentKey {
    static let defaultValue = 0
}

private struct StatsRevealProgressKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    /// The Stats card a chart sits in. Picks its artwork reveal; nil means no reveal.
    var statsRevealCard: StatsEntranceCard? {
        get { self[StatsRevealCardKey.self] }
        set { self[StatsRevealCardKey.self] = newValue }
    }

    var statsRevealPage: Int {
        get { self[StatsRevealPageKey.self] }
        set { self[StatsRevealPageKey.self] = newValue }
    }

    /// 0 → 1 while a chart page opens. Rests at 1 everywhere else.
    var statsRevealProgress: CGFloat {
        get { self[StatsRevealProgressKey.self] }
        set { self[StatsRevealProgressKey.self] = newValue }
    }
}

/// Runs one chart page's reveal once per launch, after its card has arrived. Each pager page has
/// its own, so swiping to a new chart opens that chart too. A card counts as arrived while its chart
/// is still behind the tab bar, so the chart also waits until most of it can be seen.
private struct StatsChartRevealModifier: ViewModifier {
    @Environment(\.statsRevealCard) private var card
    @Environment(\.statsRevealPage) private var page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0
    @State private var isInView = false

    /// The part of the scroll view the floating tab bar covers.
    nonisolated private static let tabBarCover: CGFloat = 80

    func body(content: Content) -> some View {
        let id = "stats.\(card?.rawValue ?? "none").\(page)"
        content
            .environment(\.statsRevealProgress, card == nil ? 1 : progress)
            .recapReveal(
                id,
                // Nothing left to play (Reduce Motion, UI tests, already seen): show it right away.
                isEnabled: card != nil && (isInView || !RecapInsightReveal.isPending(id, reduceMotion: reduceMotion)),
                delay: 0.05,
                progress: $progress
            )
            .onGeometryChange(for: Bool.self) { proxy in
                // Vertical: the nearest scroll view is the chart pager, which always shows its page.
                guard let visible = proxy.bounds(of: .scrollView(axis: .vertical)) else { return true }
                return visible.maxY > proxy.size.height * 0.6 + Self.tabBarCover
            } action: { inView in
                if inView { isInView = true }
            }
    }
}

/// Clips a chart to its card's reveal shape. The chart itself is laid out once; only the mask moves.
private struct StatsChartMaskModifier: ViewModifier {
    @Environment(\.statsRevealCard) private var card
    @Environment(\.statsRevealProgress) private var progress

    func body(content: Content) -> some View {
        content
            .mask { StatsRevealShape(style: style, progress: progress) }
            .rotationEffect(.degrees(card == .vehicles ? -110 * (1 - progress) : 0))
            .scaleEffect(card == .vehicles ? 0.8 + 0.2 * progress : 1)
    }

    private var style: StatsRevealShape.Style {
        switch card {
        case .daily, .habits: .wave
        case .weekday: .crest
        case .mix: .sweep
        case .vehicles: .iris
        case .categories: .fan
        default: .none
        }
    }
}

struct StatsRevealShape: Shape {
    enum Style {
        case none
        /// Bars grow from the baseline, first day to last.
        case wave
        /// Bars grow from the middle of the week outwards.
        case crest
        /// Clockwise from twelve o'clock.
        case sweep
        /// Opens from the ring's hole to its rim.
        case iris
        /// Both ways from twelve o'clock, meeting at the bottom.
        case fan
    }

    var style: Style
    var progress: CGFloat

    /// Axis labels may draw a little past the chart's bounds.
    private static let bleed: CGFloat = 24
    /// Share of the reveal spent travelling across the chart.
    private static let spread: CGFloat = 0.55

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// How far a column at `position` (0 = first to move, 1 = last) has grown.
    static func columnGrowth(at position: CGFloat, progress: CGFloat) -> CGFloat {
        min(1, max(0, (progress - position * spread) / (1 - spread)))
    }

    func path(in rect: CGRect) -> Path {
        let full = rect.insetBy(dx: -Self.bleed, dy: -Self.bleed)
        guard style != .none, progress < 1 else { return Path(full) }
        guard progress > 0 else { return Path() }

        let center = CGPoint(x: rect.midX, y: rect.midY)
        let reach = hypot(full.width, full.height)
        switch style {
        case .none:
            return Path(full)
        case .wave, .crest:
            let steps = 32
            var path = Path()
            path.move(to: CGPoint(x: full.minX, y: full.maxY))
            for step in 0...steps {
                let x = CGFloat(step) / CGFloat(steps)
                let position = style == .wave ? x : abs(x - 0.5) * 2
                let growth = Self.columnGrowth(at: position, progress: progress)
                path.addLine(to: CGPoint(x: full.minX + full.width * x, y: full.maxY - full.height * growth))
            }
            path.addLine(to: CGPoint(x: full.maxX, y: full.maxY))
            path.closeSubpath()
            return path
        case .sweep:
            return Self.sector(center: center, radius: reach, from: -90, to: -90 + 360 * Double(progress))
        case .fan:
            let half = 180 * Double(progress)
            return Self.sector(center: center, radius: reach, from: -90 - half, to: -90 + half)
        case .iris:
            let rim = min(rect.width, rect.height) / 2
            let radius = rim * (0.5 + 0.5 * progress)
            return Path(ellipseIn: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
        }
    }

    private static func sector(center: CGPoint, radius: CGFloat, from: Double, to: Double) -> Path {
        var path = Path()
        path.move(to: center)
        path.addArc(center: center, radius: radius, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Donut total: settles into the hole while the ring opens around it.
private struct StatsDonutCenterRevealModifier: ViewModifier {
    @Environment(\.statsRevealProgress) private var progress

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .scaleEffect(0.7 + 0.3 * progress)
    }
}

// MARK: - Item reveal

/// A tile or row inside a card. Waits for the card and for its own turn on screen, so a tall grid
/// keeps filling in as it is scrolled.
private struct StatsItemRevealModifier: ViewModifier {
    let id: String
    let delay: Double
    let offset: CGSize

    @Environment(\.recapCardHasArrived) private var cardHasArrived
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var isOnScreen = false
    @State private var hasArrived = false

    func body(content: Content) -> some View {
        let shown = hasArrived || voiceOver || !RecapInsightReveal.isPending(id, reduceMotion: reduceMotion)
        content
            .animation(RecapInsightReveal.tile.delay(delay)) { view in
                view
                    .opacity(shown ? 1 : 0)
                    .scaleEffect(shown ? 1 : 0.94)
                    .offset(shown ? .zero : offset)
            }
            .onGeometryChange(for: Bool.self) { proxy in
                guard let visible = proxy.bounds(of: .scrollView) else { return true }
                return visible.maxY > proxy.size.height * 0.3
            } action: { onScreen in
                if onScreen { isOnScreen = true }
                arriveIfReady()
            }
            .onChange(of: cardHasArrived) { _, _ in arriveIfReady() }
    }

    private func arriveIfReady() {
        guard cardHasArrived, isOnScreen, !hasArrived else { return }
        _ = RecapInsightReveal.claim(id, reduceMotion: reduceMotion)
        hasArrived = true
    }
}

extension View {
    func statsChartReveal() -> some View {
        modifier(StatsChartRevealModifier())
    }

    func statsChartMask() -> some View {
        modifier(StatsChartMaskModifier())
    }

    func statsDonutCenterReveal() -> some View {
        modifier(StatsDonutCenterRevealModifier())
    }

    func statsItemReveal(_ id: String, delay: Double, offset: CGSize) -> some View {
        modifier(StatsItemRevealModifier(id: "stats.item.\(id)", delay: delay, offset: offset))
    }
}
