import CoreGraphics
import SwiftUI
import XCTest
@testable import Milehound

final class RecapConstellationLayoutTests: XCTestCase {
    private let insets = EdgeInsets(top: 18, leading: 40, bottom: 74, trailing: 40)
    private let size = CGSize(width: 340, height: 212)

    func testEveryCityStaysInsideTheClearArea() {
        let points = RecapConstellationLayout.points(for: cities, in: size, insets: insets)
        XCTAssertEqual(points.count, cities.count)
        let box = CGRect(x: 40, y: 18, width: 260, height: 120).insetBy(dx: -0.5, dy: -0.5)
        for point in points { XCTAssertTrue(box.contains(point), "\(point)") }
    }

    func testOneCityIsCentred() {
        let points = RecapConstellationLayout.points(for: [cities[0]], in: size, insets: insets)
        XCTAssertEqual(points, [CGPoint(x: 170, y: 78)])
        XCTAssertTrue(RecapConstellationLayout.links(for: points).isEmpty)
    }

    func testLinksJoinEveryCityOnceWithoutCrossing() {
        let points = RecapConstellationLayout.points(for: cities, in: size, insets: insets)
        let links = RecapConstellationLayout.links(for: points)
        XCTAssertEqual(links.count, points.count - 1)
        XCTAssertEqual(Set(links.map(\.to)), Set(1..<points.count))
        for (index, a) in links.enumerated() {
            for b in links[(index + 1)...] where Set([a.from, a.to]).isDisjoint(with: [b.from, b.to]) {
                XCTAssertFalse(cross(points[a.from], points[a.to], points[b.from], points[b.to]))
            }
        }
    }

    func testDepthGrowsByOneAlongEachLink() {
        let points = RecapConstellationLayout.points(for: cities, in: size, insets: insets)
        let links = RecapConstellationLayout.links(for: points)
        let depths = RecapConstellationLayout.depths(of: links, count: points.count)
        XCTAssertEqual(depths[0], 0)
        for link in links { XCTAssertEqual(depths[link.to], depths[link.from] + 1) }
    }

    func testLabelMovesToAFreeSideAndGivesUpWhenThereIsNone() throws {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let point = CGPoint(x: 100, y: 50)
        let label = CGSize(width: 40, height: 12)
        let right = CGRect(x: 105, y: 40, width: 60, height: 20)
        let moved = try XCTUnwrap(RecapConstellationLayout.labelRect(
            for: label, at: point, gap: 8, in: bounds, avoiding: [right]
        ))
        XCTAssertEqual(moved.maxX, 92, accuracy: 0.01)
        XCTAssertNil(RecapConstellationLayout.labelRect(for: label, at: point, gap: 8, in: bounds, avoiding: [bounds]))
    }

    private let cities: [RecapExplorePlace] = [
        ("Istanbul", 41.01, 28.98), ("Bursa", 40.19, 29.06), ("Izmir", 38.42, 27.14), ("Ankara", 39.93, 32.86),
        ("Eskisehir", 39.77, 30.52), ("Canakkale", 40.15, 26.41), ("Antalya", 36.90, 30.70), ("Bolu", 40.73, 31.61)
    ].map { name, latitude, longitude in
        RecapExplorePlace(
            name: name, visits: 1, latitude: latitude, longitude: longitude,
            countryCode: "TR", firstVisit: .distantPast, isNew: false
        )
    }

    private func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
        func side(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> CGFloat {
            (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
        }
        return side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0
    }
}
