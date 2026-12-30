import CoreImage
import SwiftUI
import UIKit

enum ReceiptFigureKind: Hashable, CaseIterable, Sendable {
    case amount
    case litres
}

/// A figure on the photo (`source`) and its place in the result card (`target`).
enum ReceiptInkSlot: Hashable {
    case source(ReceiptFigureKind)
    case target(ReceiptFigureKind)
}

struct ReceiptInkAnchorKey: PreferenceKey {
    static let defaultValue: [ReceiptInkSlot: Anchor<CGRect>] = [:]
    static func reduce(value: inout [ReceiptInkSlot: Anchor<CGRect>], nextValue: () -> [ReceiptInkSlot: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Beam position as a pure function of time, so the sheet can wait for the end of a pass.
enum ReceiptScanBeam {
    static let passDuration: TimeInterval = 0.85

    /// 0 at the top, 1 at the bottom; eased at both ends. `isGoingDown` gives the trail its side.
    static func state(at elapsed: TimeInterval) -> (progress: Double, isGoingDown: Bool) {
        let passes = max(0, elapsed) / passDuration
        let pass = Int(passes)
        let eased = (1 - cos((passes - Double(pass)) * .pi)) / 2
        return pass.isMultiple(of: 2) ? (eased, true) : (1 - eased, false)
    }

    /// Time until the beam rests at an edge, with at least half a pass left to light the text it found.
    static func remaining(after elapsed: TimeInterval) -> TimeInterval {
        let rest = passDuration - elapsed.truncatingRemainder(dividingBy: passDuration)
        return rest < passDuration / 2 ? rest + passDuration : rest
    }
}

/// Receipt photo while it is read. A light passes over the paper and the text answers it; then the
/// camera moves in and the light traces a frame around the amount and the litres.
struct ReceiptScanStage: View {
    let image: UIImage?
    let isReading: Bool
    let startedAt: Date
    let textQuads: [ReceiptQuad]
    /// Framed rows.
    let figures: [ReceiptFigureKind: ReceiptQuad]
    /// The numbers inside them, which travel to the card.
    let ink: [ReceiptFigureKind: ReceiptQuad]

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var backdrop: UIImage?

    static let height: CGFloat = 300

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GlassTokens.cardRadius, style: .continuous)
        Group {
            if let image {
                GeometryReader { proxy in
                    stage(image, in: proxy.size)
                }
            } else {
                shape
                    .fill(Color.white.opacity(0.12))
                    .overlay { VehicleInspectLoader(size: .hero) }
            }
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.28 : 0.56), lineWidth: 1)
        }
        .accessibilityHidden(true)
        .task(id: image.map(ObjectIdentifier.init)) {
            backdrop = await image?.byPreparingThumbnail(ofSize: CGSize(width: 48, height: 64))
        }
    }

    private func stage(_ image: UIImage, in size: CGSize) -> some View {
        let fit = ReceiptStageCamera.fit(image.size, in: size)
        let camera = isReading ? fit : fit.focused(on: Array(figures.values), in: size)
        return ZStack(alignment: .topLeading) {
            backdropLayer(size)
            Image(uiImage: image)
                .resizable()
                .frame(width: fit.frame.width, height: fit.frame.height)
                .scaleEffect(camera.frame.width / max(1, fit.frame.width), anchor: .topLeading)
                .offset(x: camera.frame.minX, y: camera.frame.minY)
            if isReading {
                readingLayer(fit)
                    .transition(.opacity)
            }
            figureLayer(camera)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// The photo's own colours fill the sides, so a tall receipt never sits in an empty box.
    private func backdropLayer(_ size: CGSize) -> some View {
        ZStack {
            Color.black
            if let backdrop {
                Image(uiImage: backdrop)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 18, opaque: true)
                    .opacity(0.75)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    // MARK: - Reading

    @ViewBuilder
    private func readingLayer(_ camera: ReceiptStageCamera) -> some View {
        if reduceMotion {
            Color.black.opacity(0.35)
        } else {
            let tint = shellPalette.tintColor(for: .dark)
            TimelineView(.animation) { timeline in
                Canvas { context, size in
                    let beam = ReceiptScanBeam.state(at: timeline.date.timeIntervalSince(startedAt))
                    Self.drawBeam(beam, tint: tint, quads: textQuads, camera: camera, size: size, in: &context)
                }
            }
        }
    }

    private static func drawBeam(
        _ beam: (progress: Double, isGoingDown: Bool),
        tint: Color,
        quads: [ReceiptQuad],
        camera: ReceiptStageCamera,
        size: CGSize,
        in context: inout GraphicsContext
    ) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.42)))
        context.blendMode = .plusLighter
        let y = size.height * beam.progress
        let trail: CGFloat = 120
        let back: CGFloat = beam.isGoingDown ? -1 : 1

        // Light on the paper, strongest at the beam and fading behind it.
        let sheet = CGRect(x: 0, y: min(y, y + back * trail), width: size.width, height: trail)
        context.fill(Path(sheet), with: .linearGradient(
            Gradient(colors: [tint.opacity(0.34), tint.opacity(0.10), .clear]),
            startPoint: CGPoint(x: 0, y: y),
            endPoint: CGPoint(x: 0, y: y + back * trail)
        ))

        // Each printed line lights up as the beam crosses it and cools down behind.
        for quad in quads {
            let placed = quad.map(camera.point)
            let behind = (placed.center.y - y) * back
            let glow = behind >= 0 ? exp(-behind / 60) : exp(behind / 10)
            guard glow > 0.02 else { continue }
            context.fill(ReceiptQuadShape(quad: placed, padding: 2, radius: 3).path(in: .zero), with: .color(tint.opacity(0.55 * glow)))
        }

        let across = Gradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: tint, location: 0.22),
            .init(color: .white, location: 0.5),
            .init(color: tint, location: 0.78),
            .init(color: .clear, location: 1),
        ])
        let start = CGPoint(x: 0, y: y), end = CGPoint(x: size.width, y: y)
        for (thickness, strength) in [(CGFloat(14), 0.10), (6, 0.22), (1.6, 0.95)] {
            context.opacity = strength
            context.fill(
                Path(ellipseIn: CGRect(x: 0, y: y - thickness / 2, width: size.width, height: thickness)),
                with: .linearGradient(across, startPoint: start, endPoint: end)
            )
        }
    }

    // MARK: - Figures

    private func figureLayer(_ camera: ReceiptStageCamera) -> some View {
        let tint = shellPalette.tintColor(for: .dark)
        let placed = ReceiptFigureKind.allCases.compactMap { kind in
            figures[kind].map { (kind: kind, quad: $0.map(camera.point)) }
        }
        return ZStack(alignment: .topLeading) {
            if !placed.isEmpty {
                ZStack {
                    Color.black.opacity(0.34)
                    ForEach(placed, id: \.kind) { figure in
                        ReceiptQuadShape(quad: figure.quad)
                            .fill(.black)
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
                .opacity(isReading ? 0 : 1)
            }
            ForEach(placed, id: \.kind) { figure in
                let frame = ReceiptQuadShape(quad: figure.quad)
                frame
                    .trim(from: 0, to: isReading ? 0 : 1)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .shadow(color: tint.opacity(0.9), radius: 7)
                    .opacity(isReading ? 0 : 1)
                let bounds = ink[figure.kind]?.map(camera.point).bounds ?? figure.quad.bounds
                Color.clear
                    .frame(width: max(1, bounds.width), height: max(1, bounds.height))
                    .anchorPreference(key: ReceiptInkAnchorKey.self, value: .bounds) { [.source(figure.kind): $0] }
                    .offset(x: bounds.minX, y: bounds.minY)
            }
        }
    }
}

/// Where the photo sits on the stage. Moves only by scale and offset, so points on it move in step.
struct ReceiptStageCamera: Equatable {
    var frame: CGRect

    static let maxZoom: CGFloat = 2.4

    static func fit(_ image: CGSize, in stage: CGSize) -> ReceiptStageCamera {
        guard image.width > 0, image.height > 0 else { return .init(frame: CGRect(origin: .zero, size: stage)) }
        let scale = min(stage.width / image.width, stage.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return .init(frame: CGRect(
            x: (stage.width - size.width) / 2, y: (stage.height - size.height) / 2,
            width: size.width, height: size.height
        ))
    }

    func point(_ unit: CGPoint) -> CGPoint {
        CGPoint(x: frame.minX + unit.x * frame.width, y: frame.minY + unit.y * frame.height)
    }

    /// Moves in until the figures fill the stage. Never shows past the photo's edge on a side it covers.
    func focused(on quads: [ReceiptQuad], in stage: CGSize) -> ReceiptStageCamera {
        guard let first = quads.first else { return self }
        let area = quads.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }
        let zoom = min(
            Self.maxZoom,
            stage.width * 0.84 / max(1, area.width * frame.width),
            stage.height * 0.62 / max(1, area.height * frame.height)
        )
        guard zoom > 1 else { return self }
        let size = CGSize(width: frame.width * zoom, height: frame.height * zoom)
        func origin(_ center: CGFloat, _ length: CGFloat, _ available: CGFloat) -> CGFloat {
            guard length > available else { return (available - length) / 2 }
            return min(0, max(available - length, available / 2 - center * length))
        }
        return .init(frame: CGRect(
            x: origin(area.midX, size.width, stage.width),
            y: origin(area.midY, size.height, stage.height),
            width: size.width, height: size.height
        ))
    }
}

/// Rounded four-corner outline. Corners animate one by one, so a frame can travel to another row.
struct ReceiptQuadShape: Shape {
    var quad: ReceiptQuad
    var padding: CGFloat = 6
    /// Receipt rows sit close together; a taller frame would cut into the next one.
    var verticalPadding: CGFloat = 1.5
    var radius: CGFloat = 7

    typealias CornerPair = AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>
    var animatableData: AnimatablePair<CornerPair, CornerPair> {
        get {
            .init(
                .init(quad.topLeft.animatableData, quad.topRight.animatableData),
                .init(quad.bottomRight.animatableData, quad.bottomLeft.animatableData)
            )
        }
        set {
            quad.topLeft.animatableData = newValue.first.first
            quad.topRight.animatableData = newValue.first.second
            quad.bottomRight.animatableData = newValue.second.first
            quad.bottomLeft.animatableData = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let grown = padded
        let points = grown.corners
        let shortSide = hypot(grown.bottomLeft.x - grown.topLeft.x, grown.bottomLeft.y - grown.topLeft.y)
        let corner = min(radius, shortSide / 2)
        var path = Path()
        path.move(to: CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2))
        for index in 1...4 {
            path.addArc(tangent1End: points[index % 4], tangent2End: points[(index + 1) % 4], radius: corner)
        }
        path.closeSubpath()
        return path
    }

    private var padded: ReceiptQuad {
        let dx = quad.topRight.x - quad.topLeft.x, dy = quad.topRight.y - quad.topLeft.y
        let length = max(0.001, hypot(dx, dy))
        let along = CGVector(dx: dx / length * padding, dy: dy / length * padding)
        let down = CGVector(dx: -dy / length * verticalPadding, dy: dx / length * verticalPadding)
        func move(_ point: CGPoint, _ a: CGFloat, _ d: CGFloat) -> CGPoint {
            CGPoint(x: point.x + along.dx * a + down.dx * d, y: point.y + along.dy * a + down.dy * d)
        }
        return ReceiptQuad(
            topLeft: move(quad.topLeft, -1, -1),
            topRight: move(quad.topRight, 1, -1),
            bottomRight: move(quad.bottomRight, 1, 1),
            bottomLeft: move(quad.bottomLeft, -1, 1)
        )
    }
}

/// The printed figure itself, straightened and lifted off the paper on its way to the card.
struct ReceiptInkFlight: ViewModifier, Animatable {
    var progress: CGFloat
    let from: CGRect
    let to: CGRect

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let landing = min(1, to.height / max(1, from.height), to.width / max(1, from.width))
        let scale = 1 + (landing - 1) * progress
        // Digits in the card start at the leading edge, so the strip lands there too.
        let endX = to.minX + from.width * landing / 2
        let lift = sin(progress * .pi)
        content
            .frame(width: from.width, height: from.height)
            .scaleEffect(scale * (1 + 0.12 * lift))
            .shadow(color: .black.opacity(0.45 * lift), radius: 14 * lift, y: 10 * lift)
            .opacity(progress <= 0 ? 0 : Double(min(1, (1 - progress) / 0.3)))
            .position(
                x: from.midX + (endX - from.midX) * progress,
                y: from.midY + (to.midY - from.midY) * progress * progress
            )
    }
}

enum ReceiptInkStrip {
    /// Cuts one figure out of the photo and removes its tilt.
    static func cut(_ quads: [ReceiptFigureKind: ReceiptQuad], from image: UIImage) async -> [ReceiptFigureKind: UIImage] {
        guard let cgImage = image.cgImage else { return [:] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let source = CIImage(cgImage: cgImage).oriented(orientation)
            let extent = source.extent
            let context = CIContext()
            return quads.compactMapValues { quad in
                func vector(_ point: CGPoint) -> CIVector {
                    CIVector(x: extent.minX + point.x * extent.width, y: extent.minY + (1 - point.y) * extent.height)
                }
                let strip = source.applyingFilter("CIPerspectiveCorrection", parameters: [
                    "inputTopLeft": vector(quad.topLeft),
                    "inputTopRight": vector(quad.topRight),
                    "inputBottomRight": vector(quad.bottomRight),
                    "inputBottomLeft": vector(quad.bottomLeft),
                ])
                guard strip.extent.width >= 1, strip.extent.height >= 1,
                      let cut = context.createCGImage(strip, from: strip.extent) else { return nil }
                return UIImage(cgImage: cut)
            }
        }.value
    }
}
