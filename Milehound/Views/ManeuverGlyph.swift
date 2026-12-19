import SwiftUI

/// Roads of one junction in a unit square (y down), and the arm the driver takes.
///
/// A fork draws a Y with the other arm dimmed; a turn draws the corner at its real sharpness;
/// a roundabout draws the ring with the exit counted. The arrow flows along `route`.
struct ManeuverGlyphGeometry: Equatable {
    /// Context roads, drawn dim.
    var roads: [[CGPoint]] = []
    /// The way through the junction: a brighter road with the arrow on it.
    var route: [CGPoint]
    var ring: Ring?
    /// Roundabout exit number, drawn in the ring.
    var badge: Int?
    /// Arrival marker at the end of the route.
    var destination: CGPoint?

    struct Ring: Equatable {
        var center: CGPoint
        var radius: CGFloat
    }

    /// - Parameter clockwiseRoundabout: left-hand traffic circulates clockwise.
    static func make(_ kind: ManeuverKind, clockwiseRoundabout: Bool = false) -> ManeuverGlyphGeometry {
        switch kind {
        case .straight:
            return ManeuverGlyphGeometry(route: line(p(0.5, 0.92), p(0.5, 0.1)))
        case let .turn(side, sharpness):
            return turn(sharpness).mirrored(side == .left)
        case let .keep(side):
            return keep().mirrored(side == .left)
        case let .exit(side):
            return exit().mirrored(side == .left)
        case let .merge(side):
            return merge().mirrored(side == .left)
        case let .uTurn(side):
            return uTurn().mirrored(side == .right)
        case let .roundabout(exit):
            return roundabout(exit: exit, clockwise: clockwiseRoundabout)
        case .arrive:
            return ManeuverGlyphGeometry(route: line(p(0.5, 0.92), p(0.5, 0.56)), destination: p(0.5, 0.24))
        }
    }

    // MARK: Shapes (right-hand versions; left mirrors)

    private static func turn(_ sharpness: ManeuverSharpness) -> ManeuverGlyphGeometry {
        let degrees: CGFloat
        let pivot: CGPoint
        let reach: CGFloat
        switch sharpness {
        case .slight: degrees = 45; pivot = p(0.4, 0.5); reach = 0.46
        case .normal: degrees = 90; pivot = p(0.38, 0.5); reach = 0.48
        case .sharp: degrees = 140; pivot = p(0.36, 0.36); reach = 0.46
        }
        let radians = degrees * .pi / 180
        let direction = CGPoint(x: sin(radians), y: -cos(radians))
        let entry = p(pivot.x, 0.92)
        let bendStart = p(pivot.x, pivot.y + 0.12)
        let bendEnd = p(pivot.x + direction.x * 0.12, pivot.y + direction.y * 0.12)
        let end = p(pivot.x + direction.x * reach, pivot.y + direction.y * reach)
        let route = line(entry, bendStart) + quad(bendStart, pivot, bendEnd).dropFirst() + line(bendEnd, end).dropFirst()
        // Only the road ahead is drawn as context. MapKit does not say whether the junction is a
        // crossroads or a T, so no arm to the other side is invented.
        return ManeuverGlyphGeometry(roads: [line(pivot, p(pivot.x, 0.06))], route: Array(route))
    }

    private static func keep() -> ManeuverGlyphGeometry {
        let trunk = line(p(0.5, 0.92), p(0.5, 0.6))
        let rightArm = quad(p(0.5, 0.6), p(0.5, 0.4), p(0.74, 0.24)) + line(p(0.74, 0.24), p(0.8, 0.08)).dropFirst()
        let leftArm = quad(p(0.5, 0.6), p(0.5, 0.4), p(0.26, 0.24)) + line(p(0.26, 0.24), p(0.2, 0.08)).dropFirst()
        return ManeuverGlyphGeometry(roads: [Array(leftArm)], route: trunk + rightArm.dropFirst())
    }

    private static func exit() -> ManeuverGlyphGeometry {
        let main = line(p(0.36, 0.92), p(0.36, 0.06))
        let ramp = line(p(0.36, 0.92), p(0.36, 0.62))
            + quad(p(0.36, 0.62), p(0.36, 0.44), p(0.6, 0.34)).dropFirst()
            + line(p(0.6, 0.34), p(0.88, 0.2)).dropFirst()
        return ManeuverGlyphGeometry(roads: [main], route: Array(ramp))
    }

    private static func merge() -> ManeuverGlyphGeometry {
        let main = line(p(0.64, 0.92), p(0.64, 0.06))
        let joining = line(p(0.28, 0.92), p(0.28, 0.72))
            + quad(p(0.28, 0.72), p(0.28, 0.46), p(0.64, 0.4)).dropFirst()
            + line(p(0.64, 0.4), p(0.64, 0.1)).dropFirst()
        return ManeuverGlyphGeometry(roads: [main], route: Array(joining))
    }

    /// Left U-turn in right-hand traffic.
    private static func uTurn() -> ManeuverGlyphGeometry {
        let center = p(0.5, 0.4)
        let radius: CGFloat = 0.17
        let up = line(p(center.x + radius, 0.9), p(center.x + radius, center.y))
        let arcPoints = arc(center: center, radius: radius, from: 0, to: -.pi, steps: 18)
        let down = line(p(center.x - radius, center.y), p(center.x - radius, 0.8))
        return ManeuverGlyphGeometry(route: up + arcPoints.dropFirst() + down.dropFirst())
    }

    private static func roundabout(exit: Int?, clockwise: Bool) -> ManeuverGlyphGeometry {
        let center = p(0.5, 0.46)
        let radius: CGFloat = 0.17
        let count = max(1, min(exit ?? 2, 7))
        let arms = max(3, count)
        let step = arms <= 3 ? CGFloat.pi / 2 : 2 * .pi / CGFloat(arms + 1)
        let entryAngle = CGFloat.pi / 2
        let sign: CGFloat = clockwise ? 1 : -1
        func angle(_ index: Int) -> CGFloat { entryAngle + sign * step * CGFloat(index) }
        func onRing(_ a: CGFloat, _ r: CGFloat) -> CGPoint {
            p(center.x + cos(a) * r, center.y + sin(a) * r)
        }

        var roads: [[CGPoint]] = [line(onRing(entryAngle, radius), onRing(entryAngle, 0.44))]
        for index in 1...arms {
            roads.append(line(onRing(angle(index), radius), onRing(angle(index), 0.42)))
        }
        let entry = line(p(0.5, 0.94), onRing(entryAngle, radius))
        let around = arc(center: center, radius: radius, from: entryAngle, to: angle(count), steps: 10 * count)
        let out = line(onRing(angle(count), radius), onRing(angle(count), 0.42))
        return ManeuverGlyphGeometry(
            roads: roads,
            route: entry + around.dropFirst() + out.dropFirst(),
            ring: Ring(center: center, radius: radius),
            badge: exit
        )
    }

    // MARK: Builders

    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private static func line(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] { [a, b] }

    private static func quad(_ a: CGPoint, _ control: CGPoint, _ b: CGPoint, steps: Int = 14) -> [CGPoint] {
        (0...steps).map { index in
            let t = CGFloat(index) / CGFloat(steps)
            let u = 1 - t
            return CGPoint(
                x: u * u * a.x + 2 * u * t * control.x + t * t * b.x,
                y: u * u * a.y + 2 * u * t * control.y + t * t * b.y
            )
        }
    }

    private static func arc(center: CGPoint, radius: CGFloat, from: CGFloat, to: CGFloat, steps: Int) -> [CGPoint] {
        let count = max(2, steps)
        return (0...count).map { index in
            let a = from + (to - from) * CGFloat(index) / CGFloat(count)
            return CGPoint(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius)
        }
    }

    private func mirrored(_ flip: Bool) -> ManeuverGlyphGeometry {
        guard flip else { return self }
        func m(_ point: CGPoint) -> CGPoint { CGPoint(x: 1 - point.x, y: point.y) }
        return ManeuverGlyphGeometry(
            roads: roads.map { $0.map(m) },
            route: route.map(m),
            ring: ring.map { Ring(center: m($0.center), radius: $0.radius) },
            badge: badge,
            destination: destination.map(m)
        )
    }

    // MARK: Path walking

    /// Route points up to `fraction` of its length, and the heading at the cut.
    func trimmedRoute(_ fraction: CGFloat) -> (points: [CGPoint], tangent: CGVector) {
        let fraction = min(max(fraction, 0), 1)
        guard route.count >= 2 else { return (route, CGVector(dx: 0, dy: -1)) }
        var lengths: [CGFloat] = [0]
        for index in 1..<route.count {
            lengths.append(lengths[index - 1] + hypot(route[index].x - route[index - 1].x, route[index].y - route[index - 1].y))
        }
        let target = lengths.last! * fraction
        var points: [CGPoint] = [route[0]]
        for index in 1..<route.count {
            let a = route[index - 1]
            let b = route[index]
            if lengths[index] >= target {
                let span = max(lengths[index] - lengths[index - 1], 0.0001)
                let t = (target - lengths[index - 1]) / span
                let cut = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                points.append(cut)
                return (points, normalized(CGVector(dx: b.x - a.x, dy: b.y - a.y)))
            }
            points.append(b)
        }
        let a = route[route.count - 2]
        let b = route[route.count - 1]
        return (points, normalized(CGVector(dx: b.x - a.x, dy: b.y - a.y)))
    }

    private func normalized(_ vector: CGVector) -> CGVector {
        let length = max(hypot(vector.dx, vector.dy), 0.0001)
        return CGVector(dx: vector.dx / length, dy: vector.dy / length)
    }
}

/// How the arrow moves.
enum ManeuverGlyphMotion: Equatable {
    /// Full arrow, no clock. Reduce Motion, snapshots, cruise.
    case still
    /// The arrow flows into the chosen arm, holds, and fades back to start every `period` seconds.
    case loop(period: TimeInterval)
    /// One flow that starts at `start` and then stays: the turn moment.
    case once(start: Date, duration: TimeInterval)

    /// Arrow length 0…1 and its opacity at `time`.
    func flow(at time: Date) -> (length: CGFloat, opacity: Double) {
        switch self {
        case .still:
            return (1, 1)
        case let .loop(period):
            let phase = time.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            if phase < 0.62 { return (CGFloat(Self.ease(phase / 0.62)), 1) }
            if phase < 0.84 { return (1, 1) }
            return (1, 1 - (phase - 0.84) / 0.16 * 0.8)
        case let .once(start, duration):
            let t = min(max(time.timeIntervalSince(start) / max(duration, 0.01), 0), 1)
            return (CGFloat(Self.ease(t)), 1)
        }
    }

    var animates: Bool { self != .still }

    private static func ease(_ t: Double) -> Double {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }
}

/// Live junction glyph: the roads, the arm to take, and an arrow flowing into it.
///
/// One view for the banner, the expanded card, the collapsed disc, the map marker, and the turn moment;
/// only `side` changes. Never mirrored for right-to-left text: roads are the real world.
struct ManeuverGlyph: View {
    var kind: ManeuverKind
    var side: CGFloat
    /// Arrow and chosen road.
    var ink: Color
    /// Context roads. Defaults to the ink, dimmed.
    var roadInk: Color?
    var motion: ManeuverGlyphMotion = .still

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.glassForcesSolidPlate) private var forcesSolidPlate
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale

    private var effectiveMotion: ManeuverGlyphMotion {
        if reduceMotion || forcesSolidPlate || scenePhase == .background { return .still }
        if UITestSupport.isEnabled { return .still }
        if ProcessInfo.processInfo.isLowPowerModeEnabled, case .loop = motion { return .still }
        return motion
    }

    var body: some View {
        let motion = effectiveMotion
        let geometry = ManeuverGlyphGeometry.make(kind, clockwiseRoundabout: Self.drivesOnLeft(locale))
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !motion.animates)) { timeline in
            let flow = motion.flow(at: timeline.date)
            Canvas { context, size in
                draw(geometry, flow: flow, in: &context, size: size)
            }
        }
        .frame(width: side, height: side)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func draw(
        _ geometry: ManeuverGlyphGeometry,
        flow: (length: CGFloat, opacity: Double),
        in context: inout GraphicsContext,
        size: CGSize
    ) {
        let unit = min(size.width, size.height)
        func at(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * unit, y: point.y * unit) }
        func path(_ points: [CGPoint]) -> Path {
            var path = Path()
            guard let first = points.first else { return path }
            path.move(to: at(first))
            for point in points.dropFirst() { path.addLine(to: at(point)) }
            return path
        }
        let roadWidth = max(2, unit * 0.15)
        let arrowWidth = max(1.6, unit * 0.075)
        let road = roadInk ?? ink
        let roadStyle = StrokeStyle(lineWidth: roadWidth, lineCap: .round, lineJoin: .round)
        let arrowStyle = StrokeStyle(lineWidth: arrowWidth, lineCap: .round, lineJoin: .round)

        for points in geometry.roads {
            context.stroke(path(points), with: .color(road.opacity(0.26)), style: roadStyle)
        }
        if let ring = geometry.ring {
            let rect = CGRect(
                x: (ring.center.x - ring.radius) * unit, y: (ring.center.y - ring.radius) * unit,
                width: ring.radius * 2 * unit, height: ring.radius * 2 * unit
            )
            context.stroke(Path(ellipseIn: rect), with: .color(road.opacity(0.26)), style: roadStyle)
        }
        // The arm to take, as a brighter road under the arrow.
        context.stroke(path(geometry.route), with: .color(road.opacity(0.42)), style: roadStyle)

        let trimmed = geometry.trimmedRoute(flow.length)
        if flow.length < 1 {
            // A faint full arrow, so the direction reads even at the start of a loop.
            context.stroke(path(geometry.route), with: .color(ink.opacity(0.28)), style: arrowStyle)
        }
        context.stroke(path(trimmed.points), with: .color(ink.opacity(flow.opacity)), style: arrowStyle)
        if let tip = trimmed.points.last, flow.length > 0.04 {
            context.fill(
                arrowHead(at: at(tip), tangent: trimmed.tangent, size: unit * 0.22),
                with: .color(ink.opacity(flow.opacity))
            )
        }

        if let destination = geometry.destination {
            let center = at(destination)
            let radius = unit * 0.11
            context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)), with: .color(ink))
            let inner = radius * 0.45
            context.fill(Path(ellipseIn: CGRect(x: center.x - inner, y: center.y - inner, width: inner * 2, height: inner * 2)), with: .color(road.opacity(0.9)))
        }
        if let badge = geometry.badge, let ring = geometry.ring, unit >= 28 {
            let text = Text("\(badge)")
                .font(.system(size: unit * 0.17, weight: .heavy, design: .rounded))
                .foregroundStyle(ink)
            context.draw(text, at: at(ring.center))
        }
    }

    private func arrowHead(at tip: CGPoint, tangent: CGVector, size: CGFloat) -> Path {
        let back = CGPoint(x: tip.x - tangent.dx * size * 0.55, y: tip.y - tangent.dy * size * 0.55)
        let normal = CGVector(dx: -tangent.dy, dy: tangent.dx)
        let point = CGPoint(x: tip.x + tangent.dx * size * 0.45, y: tip.y + tangent.dy * size * 0.45)
        var path = Path()
        path.move(to: point)
        path.addLine(to: CGPoint(x: back.x + normal.dx * size * 0.5, y: back.y + normal.dy * size * 0.5))
        path.addLine(to: CGPoint(x: back.x - normal.dx * size * 0.5, y: back.y - normal.dy * size * 0.5))
        path.closeSubpath()
        return path
    }

    /// Roundabouts run clockwise where traffic keeps left.
    nonisolated static func drivesOnLeft(_ locale: Locale) -> Bool {
        let leftHand: Set<String> = [
            "GB", "IE", "CY", "MT", "JP", "AU", "NZ", "IN", "ZA", "HK", "MO", "SG", "MY", "TH", "ID", "PK",
            "BD", "LK", "KE", "UG", "TZ", "ZM", "ZW", "BW", "NA", "MU", "JM", "TT", "BS", "BB",
        ]
        guard let region = locale.region?.identifier else { return false }
        return leftHand.contains(region)
    }
}
