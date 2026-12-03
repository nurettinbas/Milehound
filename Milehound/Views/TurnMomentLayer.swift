import SwiftUI

/// The junction is here: the card's glyph rises into the largest clear square of the live map,
/// flows once toward the arm to take, and sinks back into the card.
///
/// Reads the approach on its own, so the live map body (and the MapKit host under it) does not
/// re-render on every fix. Never takes touches; never covers the puck, the HUD, or the hinge.
struct TurnMomentLayer: View {
    var plannedRoute: PlannedRouteStore
    var isPaused: Bool
    /// The map has settled and is not closing.
    var isActive: Bool
    /// Live map pane, global.
    var container: CGRect
    /// Route card and HUD, global. Zero when not measured.
    var cardFrame: CGRect
    var hudFrame: CGRect
    /// The car on screen, local to the pane.
    var puck: CGPoint
    /// Hinge band inside the pane, local.
    var hinge: CGRect?
    /// Window safe area: notch, camera hole, status bar, home indicator.
    var safe: UIEdgeInsets = .zero
    var isPad: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    @State private var shownKind: ManeuverKind?
    @State private var shownThen: FollowingManeuver?
    @State private var startedAt: Date?

    private var wantsMoment: Bool {
        isActive && !isPaused && !reduceMotion && plannedRoute.turnApproach.phase == .turnMoment
    }

    var body: some View {
        let local = localFrames
        let square = TurnMomentLayout.frame(
            container: container.size,
            puck: puck,
            obstacles: local.obstacles,
            isPad: isPad
        )
        ZStack(alignment: .topLeading) {
            if let kind = shownKind, let square, let startedAt {
                let rise = CGSize(
                    width: local.card.isEmpty ? 0 : local.card.midX - square.midX,
                    height: local.card.isEmpty ? -square.height : local.card.midY - square.midY
                )
                TurnMomentPlate(
                    kind: kind,
                    then: shownThen,
                    side: square.width,
                    startedAt: startedAt,
                    plate: TurnFillPalette.plate(from: shellPalette.atmosphere(for: colorScheme).tint).color
                )
                .position(x: square.midX, y: square.midY)
                .transition(
                    .modifier(
                        active: TurnMomentRise(offset: rise, scale: 0.28, opacity: 0),
                        identity: TurnMomentRise(offset: .zero, scale: 1, opacity: 1)
                    )
                )
            }
        }
        .frame(width: container.width, height: container.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: wantsMoment) { _, wants in
            var transaction = Transaction(animation: MilehoundMotion.turnMoment)
            transaction[LiveFollowSheetTransition.self] = true
            withTransaction(transaction) {
                if wants {
                    shownKind = plannedRoute.turnApproach.momentKind
                    shownThen = plannedRoute.upcomingManeuver?.then.flatMap { $0.isClose ? $0 : nil }
                    startedAt = Date()
                } else {
                    shownKind = nil
                }
            }
        }
    }

    private var localFrames: (card: CGRect, obstacles: [CGRect]) {
        func local(_ rect: CGRect) -> CGRect {
            guard rect.width > 0, rect.height > 0 else { return .null }
            return rect.offsetBy(dx: -container.minX, dy: -container.minY)
        }
        let card = local(cardFrame)
        let hud = local(hudFrame)
        let size = container.size
        let edges = [
            CGRect(x: 0, y: 0, width: size.width, height: safe.top),
            CGRect(x: 0, y: size.height - safe.bottom, width: size.width, height: safe.bottom),
            CGRect(x: 0, y: 0, width: safe.left, height: size.height),
            CGRect(x: size.width - safe.right, y: 0, width: safe.right, height: size.height),
        ]
        let obstacles = ([card, hud, hinge ?? .null] + edges).filter { !$0.isNull && !$0.isEmpty }
        return (card.isNull ? .zero : card, obstacles)
    }
}

/// The big plate of the turn moment: deep theme tint, the junction glyph, and the action under it.
struct TurnMomentPlate: View {
    var kind: ManeuverKind
    /// A second junction right behind this one, named under the action.
    var then: FollowingManeuver?
    var side: CGFloat
    var startedAt: Date
    var plate: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
        VStack(spacing: side * 0.03) {
            // Room for the "then" line below: the glyph gives way so the action keeps its size.
            ManeuverGlyph(
                kind: kind,
                side: side * (then == nil ? 0.62 : 0.5),
                ink: .white,
                roadInk: .white,
                motion: .once(start: startedAt, duration: MilehoundMotion.turnGlyphMomentFlow)
            )
            Text(kind.actionTitle)
                .font(.system(size: max(13, side * 0.1), weight: .bold))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let then {
                HStack(spacing: 4) {
                    Text(L10n.string("recording.live_map.maneuver.then"))
                    ManeuverGlyph(kind: then.kind, side: max(12, side * 0.09), ink: .white, roadInk: .white)
                    Text(then.kind.actionTitle)
                }
                .font(.system(size: max(10, side * 0.065), weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
        }
        .padding(side * 0.08)
        .frame(width: side, height: side)
        .background {
            // Slightly see-through: the map and the junction stay visible behind it.
            shape.fill(plate.opacity(0.88))
        }
        .overlay {
            shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
    }
}

/// Grows the plate out of the card and shrinks it back into it.
struct TurnMomentRise: ViewModifier {
    var offset: CGSize
    var scale: CGFloat
    var opacity: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .offset(offset)
            .opacity(opacity)
    }
}
