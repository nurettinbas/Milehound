import SwiftUI

/// Places the mapped cities in a rect and decides which ones are joined.
enum RecapConstellationLayout {
    /// How far one axis may be stretched past true scale, so a compact region still fills a wide card.
    static let maxStretch: CGFloat = 1.7

    static func points(for places: [RecapExplorePlace], in size: CGSize, insets: EdgeInsets) -> [CGPoint] {
        let coords = places.compactMap { place -> (Double, Double)? in
            guard let lat = place.latitude, let lon = place.longitude else { return nil }
            return (lat, lon)
        }
        guard !coords.isEmpty,
              size.width > insets.leading + insets.trailing + 8,
              size.height > insets.top + insets.bottom + 8 else { return [] }
        // Equirectangular: longitude scaled by the mean latitude.
        let meanLat = coords.map(\.0).reduce(0, +) / Double(coords.count)
        let xScale = max(0.2, cos(meanLat * .pi / 180))
        let xs = coords.map { $0.1 * xScale }
        let ys = coords.map { -$0.0 }
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0
        let minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        let spanX = max(maxX - minX, 0.000_1)
        let spanY = max(maxY - minY, 0.000_1)
        let box = CGRect(
            x: insets.leading,
            y: insets.top,
            width: size.width - insets.leading - insets.trailing,
            height: size.height - insets.top - insets.bottom
        )
        let fit = min(box.width / spanX, box.height / spanY)
        let scaleX = min(box.width / spanX, fit * maxStretch)
        let scaleY = min(box.height / spanY, fit * maxStretch)
        return zip(xs, ys).map { x, y in
            guard coords.count > 1 else { return CGPoint(x: box.midX, y: box.midY) }
            return CGPoint(
                x: box.midX + (x - (minX + maxX) / 2) * scaleX,
                y: box.midY + (y - (minY + maxY) / 2) * scaleY
            )
        }
    }

    struct Link: Equatable {
        let from: Int
        let to: Int
    }

    /// Shortest tree that joins every point, grown from the first one. Such a tree never crosses itself.
    static func links(for points: [CGPoint]) -> [Link] {
        guard points.count > 1 else { return [] }
        var nearest = points.indices.map { (from: 0, distance: distance(points[0], points[$0])) }
        var waiting = Set(points.indices.dropFirst())
        var links: [Link] = []
        while let next = waiting.min(by: { (nearest[$0].distance, $0) < (nearest[$1].distance, $1) }) {
            waiting.remove(next)
            links.append(Link(from: nearest[next].from, to: next))
            for index in waiting {
                let candidate = distance(points[next], points[index])
                if candidate < nearest[index].distance { nearest[index] = (next, candidate) }
            }
        }
        return links
    }

    /// How many links away from the first point each point is.
    static func depths(of links: [Link], count: Int) -> [Int] {
        var depths = [Int](repeating: 0, count: count)
        // A link's start always joined the tree earlier, so its depth is already known.
        for link in links { depths[link.to] = depths[link.from] + 1 }
        return depths
    }

    /// Small boxes along a link, so a label can keep off it.
    static func footprint(of link: Link, in points: [CGPoint]) -> [CGRect] {
        let a = points[link.from], b = points[link.to]
        let count = max(1, Int(distance(a, b) / 6))
        return (0...count).map { index in
            let t = CGFloat(index) / CGFloat(count)
            return CGRect(x: a.x + (b.x - a.x) * t - 1.5, y: a.y + (b.y - a.y) * t - 1.5, width: 3, height: 3)
        }
    }

    /// First free spot beside a star: right, left, below, above, then the corners. Nil when every spot is taken.
    static func labelRect(
        for size: CGSize, at point: CGPoint, gap: CGFloat, in bounds: CGRect, avoiding taken: [CGRect]
    ) -> CGRect? {
        let origins = [
            CGPoint(x: point.x + gap, y: point.y - size.height / 2),
            CGPoint(x: point.x - gap - size.width, y: point.y - size.height / 2),
            CGPoint(x: point.x - size.width / 2, y: point.y + gap),
            CGPoint(x: point.x - size.width / 2, y: point.y - gap - size.height),
            CGPoint(x: point.x + gap * 0.5, y: point.y + gap * 1.5),
            CGPoint(x: point.x - gap * 0.5 - size.width, y: point.y + gap * 1.5),
            CGPoint(x: point.x + gap * 0.5, y: point.y - gap * 1.5 - size.height),
            CGPoint(x: point.x - gap * 0.5 - size.width, y: point.y - gap * 1.5 - size.height)
        ]
        return origins.lazy
            .map { CGRect(origin: $0, size: size) }
            .first { rect in bounds.contains(rect) && !taken.contains { $0.intersects(rect) } }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}

/// Cities as a constellation. Every city starts as a faint empty ring. Light leaves the first city and
/// branches along the links without pausing; each city it reaches fills, sends out one ripple, and
/// shows its name. The most visited city is the bright star. `progress` is the only animated input;
/// at 1 it is a still frame.
struct RecapExploreConstellation: View, Animatable {
    var progress: CGFloat
    let places: [RecapExplorePlace]
    /// Room kept clear for copy laid over the artwork. `nil` = an even margin.
    var insets: EdgeInsets?
    /// The most visited cities that carry their name, when there is room.
    var labelLimit = 3

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            draw(&context, size: size)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let tint = RecapInsightInk.color(0, scheme: colorScheme, palette: shellPalette)
        let fresh = RecapInsightInk.color(1, scheme: colorScheme, palette: shellPalette)
        let ink = StatsTextColor.secondary(for: colorScheme)
        let margin = insets ?? EdgeInsets(top: 30, leading: 34, bottom: 30, trailing: 34)
        let points = RecapConstellationLayout.points(for: places, in: size, insets: margin)
        guard !points.isEmpty else { return }

        let sky = CGRect(
            x: 0, y: 0, width: size.width,
            height: size.height - (insets == nil ? 0 : margin.bottom * 0.5)
        )
        drawSky(context, in: sky, tint: tint, dust: ink)

        let links = RecapConstellationLayout.links(for: points)
        let depths = RecapConstellationLayout.depths(of: links, count: points.count)
        // Links of one depth run together and hand over to the next depth, so the light keeps moving.
        let leg = min(Timing.longestLeg, Timing.travel / CGFloat(max(depths.max() ?? 1, 1)))
        func arrival(_ index: Int) -> CGFloat { Timing.departure + CGFloat(depths[index]) * leg }
        let fill = points.indices.map { Self.smooth(Self.ramp(progress, from: arrival($0), length: Timing.fill)) }

        for link in links {
            let reach = Self.ramp(progress, from: arrival(link.from), length: leg)
            guard reach > 0 else { continue }
            let a = points[link.from], b = points[link.to]
            let head = CGPoint(x: a.x + (b.x - a.x) * reach, y: a.y + (b.y - a.y) * reach)
            let line = Path { $0.move(to: a); $0.addLine(to: head) }
            context.stroke(line, with: .color(tint.opacity(0.22)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            // Brighter at the stars, thinner light in between.
            context.stroke(
                line,
                with: .linearGradient(
                    Gradient(colors: [ink.opacity(0.75), ink.opacity(0.3), ink.opacity(0.75)]),
                    startPoint: a, endPoint: b
                ),
                style: StrokeStyle(lineWidth: 1, lineCap: .round)
            )
            // The travelling light: a bright head with a tail, which melts into the city it reaches.
            let melt = 1 - fill[link.to]
            if melt > 0 {
                let back = max(0, reach - 0.45)
                let tail = CGPoint(x: a.x + (b.x - a.x) * back, y: a.y + (b.y - a.y) * back)
                context.stroke(
                    Path { $0.move(to: tail); $0.addLine(to: head) },
                    with: .linearGradient(
                        Gradient(colors: [ink.opacity(0), ink.opacity(0.95 * melt)]), startPoint: tail, endPoint: head
                    ),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                glow(context, at: head, radius: 10, color: ink.opacity(0.75 * melt))
            }
        }

        let ranked = places.indices.sorted { (places[$0].visits, $1) > (places[$1].visits, $0) }
        let maxVisits = Double(places[ranked[0]].visits)
        let waiting = Self.smooth(Self.ramp(progress, from: 0, length: Timing.departure))
        var taken = links.flatMap { RecapConstellationLayout.footprint(of: $0, in: points) }
        for (index, point) in points.enumerated() {
            let weight = maxVisits > 0 ? sqrt(Double(places[index].visits) / maxVisits) : 0
            let radius = 1.8 + 2.2 * weight
            taken.append(Self.circle(at: point, radius: radius + 3))
            let color = places[index].isNew ? fresh : tint
            let full = fill[index]
            if full < 1 {
                context.stroke(
                    Path(ellipseIn: Self.circle(at: point, radius: radius + 0.5)),
                    with: .color(ink.opacity(0.4 * waiting * (1 - full))),
                    lineWidth: 1
                )
            }
            guard full > 0 else { continue }
            glow(context, at: point, radius: radius * 5 * full, color: color.opacity(0.65 * full))
            if full < 1 {
                context.stroke(
                    Path(ellipseIn: Self.circle(at: point, radius: radius + 16 * full)),
                    with: .color(ink.opacity(0.55 * (1 - full))),
                    lineWidth: 1
                )
            }
            if index == ranked[0], points.count > 1 {
                context.fill(Self.flare(at: point, reach: 15 * Self.easeOutBack(full)), with: .color(ink.opacity(0.9 * full)))
            }
            let core = Self.circle(at: point, radius: radius * Self.easeOutBack(full))
            context.fill(Path(ellipseIn: core), with: .color(ink))
            if places[index].isNew {
                context.stroke(
                    Path(ellipseIn: core.insetBy(dx: -3, dy: -3)),
                    with: .color(fresh.opacity(0.9 * full)),
                    lineWidth: 1
                )
            }
        }

        let bounds = CGRect(
            x: 10, y: 2, width: size.width - 20,
            height: size.height - (insets == nil ? 4 : margin.bottom - 8)
        )
        for index in ranked.prefix(labelLimit) {
            let text = context.resolve(
                Text(places[index].name).font(.caption2.weight(.semibold)).foregroundStyle(ink)
            )
            let measured = text.measure(in: CGSize(width: 110, height: 20))
            guard let rect = RecapConstellationLayout.labelRect(
                for: measured, at: points[index], gap: index == ranked[0] ? 14 : 9, in: bounds, avoiding: taken
            ) else { continue }
            taken.append(rect)
            let shown = Self.smooth(Self.ramp(progress, from: arrival(index) + 0.05, length: 0.15))
            guard shown > 0 else { continue }
            var label = context
            label.opacity = shown
            label.draw(text, in: rect.offsetBy(dx: 0, dy: 4 * (1 - shown)))
        }
    }

    /// Shares of the sweep. The last city is reached at 0.8 and its name has settled at 1.
    private enum Timing {
        static let departure: CGFloat = 0.1
        static let travel: CGFloat = 0.7
        static let longestLeg: CGFloat = 0.3
        static let fill: CGFloat = 0.18
    }

    private static func circle(at point: CGPoint, radius: CGFloat) -> CGRect {
        CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
    }

    private static func smooth(_ t: CGFloat) -> CGFloat {
        t * t * (3 - 2 * t)
    }

    /// A pool of light and fine dust that both die out before the edge, so the card shows no seam.
    private func drawSky(_ context: GraphicsContext, in sky: CGRect, tint: Color, dust: Color) {
        let dawn = Self.smooth(Self.ramp(progress, from: 0, length: 0.45))
        var pool = context
        pool.translateBy(x: sky.midX, y: sky.midY)
        pool.scaleBy(x: sky.width / 2, y: sky.height / 2)
        pool.fill(
            Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
            with: .radialGradient(
                Gradient(colors: [tint.opacity(0.3 * dawn), tint.opacity(0.1 * dawn), .clear]),
                center: .zero, startRadius: 0, endRadius: 1
            )
        )
        for index in 0..<44 {
            // Low-discrepancy scatter: even, repeatable, and never in rows.
            let u = (CGFloat(index) * 0.754_877_666 + 0.31).truncatingRemainder(dividingBy: 1)
            let v = (CGFloat(index) * 0.569_840_291 + 0.17).truncatingRemainder(dividingBy: 1)
            let edge = max(0, 1 - hypot(u * 2 - 1, v * 2 - 1))
            // The dust comes up speck by speck instead of as one layer.
            let shown = Self.ramp(progress, from: CGFloat(index * 17 % 44) / 44 * 0.6, length: 0.25)
            let radius: CGFloat = index % 7 == 0 ? 0.9 : 0.55
            let center = CGPoint(x: sky.minX + u * sky.width, y: sky.minY + v * sky.height)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(dust.opacity(0.55 * min(1, edge * 2) * shown))
            )
        }
    }

    private func glow(_ context: GraphicsContext, at point: CGPoint, radius: CGFloat, color: Color) {
        guard radius > 0 else { return }
        context.fill(
            Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
            with: .radialGradient(Gradient(colors: [color, .clear]), center: point, startRadius: 0, endRadius: radius)
        )
    }

    /// Four-point sparkle with concave sides.
    private static func flare(at center: CGPoint, reach: CGFloat) -> Path {
        Path { path in
            let tips = [(0, -1), (1, 0), (0, 1), (-1, 0)].map {
                CGPoint(x: center.x + CGFloat($0.0) * reach, y: center.y + CGFloat($0.1) * reach)
            }
            path.move(to: tips[0])
            for index in 1...4 { path.addQuadCurve(to: tips[index % 4], control: center) }
            path.closeSubpath()
        }
    }

    private static func ramp(_ progress: CGFloat, from start: CGFloat, length: CGFloat) -> CGFloat {
        min(1, max(0, (progress - start) / length))
    }

    private static func easeOutBack(_ t: CGFloat) -> CGFloat {
        let c1: CGFloat = 1.70158, c3 = c1 + 1
        return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    }
}
