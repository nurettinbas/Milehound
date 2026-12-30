import CoreGraphics
import Foundation

/// Four corners in unit coordinates, top-left origin. Receipts are rarely photographed straight,
/// so an axis-aligned box around a tilted row also covers its neighbours.
struct ReceiptQuad: Equatable, Sendable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    init(_ box: CGRect) {
        self.init(
            topLeft: CGPoint(x: box.minX, y: box.minY),
            topRight: CGPoint(x: box.maxX, y: box.minY),
            bottomRight: CGPoint(x: box.maxX, y: box.maxY),
            bottomLeft: CGPoint(x: box.minX, y: box.maxY)
        )
    }

    var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    var bounds: CGRect {
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    var center: CGPoint {
        CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
    }

    func map(_ transform: (CGPoint) -> CGPoint) -> ReceiptQuad {
        ReceiptQuad(
            topLeft: transform(topLeft),
            topRight: transform(topRight),
            bottomRight: transform(bottomRight),
            bottomLeft: transform(bottomLeft)
        )
    }
}

/// Finds where the chosen amount and the litres are printed, so the photo can frame them.
enum ReceiptFigureLocator {
    /// `row` is the label and its value on one tilted row (`TOPLAM … *300,00`); `value` is the number alone.
    struct Amount: Equatable {
        let row: ReceiptQuad
        let value: ReceiptQuad

        init(row: ReceiptQuad, value: ReceiptQuad) {
            self.row = row
            self.value = value
        }

        init(both quad: ReceiptQuad) {
            self.init(row: quad, value: quad)
        }
    }

    static func amount(for candidate: ReceiptAmountCandidate, in lines: [ReceiptTextLine]) -> Amount? {
        guard let box = candidate.box else { return nil }
        let row = lines.filter { box.insetBy(dx: -0.002, dy: -0.002).contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
        let values = row.filter { $0.text.contains(candidate.printed) }
        let label = candidate.keyword.flatMap { keyword in
            row.first { ReceiptAmountParser.fold($0.text).contains(keyword) }
        }
        guard let label else {
            let nearest = values.min { abs($0.box.midY - box.midY) < abs($1.box.midY - box.midY) }?.quad
            return Amount(both: nearest ?? ReceiptQuad(box))
        }
        if label.text.contains(candidate.printed) { return Amount(both: label.quad) }
        let slope = tilt(of: lines)
        let start = label.quad.center
        func distance(_ line: ReceiptTextLine) -> CGFloat {
            let center = line.quad.center
            return abs(center.y - (start.y + slope * (center.x - start.x)))
        }
        guard let value = values.min(by: { distance($0) < distance($1) }) else { return Amount(both: ReceiptQuad(box)) }
        let (left, right) = start.x <= value.quad.center.x ? (label.quad, value.quad) : (value.quad, label.quad)
        let framed = ReceiptQuad(
            topLeft: left.topLeft,
            topRight: right.topRight,
            bottomRight: right.bottomRight,
            bottomLeft: left.bottomLeft
        )
        return Amount(row: framed, value: value.quad)
    }

    /// The printed litres. Nil when they came from the QR code and are not printed as text.
    static func litresQuad(for litres: Double, in lines: [ReceiptTextLine]) -> ReceiptQuad? {
        func matches(_ value: Double?) -> Bool { value.map { abs($0 - litres) < 0.001 } ?? false }
        let labelled = lines.first { matches(ReceiptFuelFieldsParser.parseText([$0.text])?.litres) }
        let bare = labelled ?? lines.first { line in
            line.text.matches(of: #/\d{1,3}[.,]\d{1,3}/#)
                .contains { matches(ReceiptFuelFieldsParser.decimal(String($0.output))) }
        }
        return bare?.quad
    }

    /// Median slope of the longer lines; one short word is too noisy to trust.
    static func tilt(of lines: [ReceiptTextLine]) -> CGFloat {
        let slopes = lines.compactMap { line -> CGFloat? in
            let width = line.quad.topRight.x - line.quad.topLeft.x
            guard width > 0.15 else { return nil }
            return (line.quad.topRight.y - line.quad.topLeft.y) / width
        }.sorted()
        return slopes.isEmpty ? 0 : slopes[slopes.count / 2]
    }
}
