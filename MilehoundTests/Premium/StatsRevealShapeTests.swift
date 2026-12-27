import CoreGraphics
import SwiftUI
import XCTest
@testable import Milehound

final class StatsRevealShapeTests: XCTestCase {
    private let rect = CGRect(x: 0, y: 0, width: 300, height: 200)
    private let styles: [StatsRevealShape.Style] = [.wave, .crest, .sweep, .iris, .fan]

    func testFinishedRevealShowsTheWholeChart() {
        for style in styles + [.none] {
            let path = StatsRevealShape(style: style, progress: 1).path(in: rect)
            XCTAssertTrue(path.boundingRect.contains(rect), "\(style)")
        }
    }

    func testUnstartedRevealHidesTheChart() {
        for style in styles {
            XCTAssertTrue(StatsRevealShape(style: style, progress: 0).path(in: rect).isEmpty, "\(style)")
        }
    }

    func testWaveReachesTheFirstDayBeforeTheLast() {
        let path = StatsRevealShape(style: .wave, progress: 0.4).path(in: rect)
        XCTAssertTrue(path.contains(CGPoint(x: 10, y: 100)))
        XCTAssertFalse(path.contains(CGPoint(x: 290, y: 100)))
    }

    func testCrestStartsMidweekAndStaysSymmetric() {
        let path = StatsRevealShape(style: .crest, progress: 0.4).path(in: rect)
        XCTAssertTrue(path.contains(CGPoint(x: 150, y: 100)))
        XCTAssertFalse(path.contains(CGPoint(x: 10, y: 100)))
        XCTAssertFalse(path.contains(CGPoint(x: 290, y: 100)))
    }

    func testSweepOpensClockwiseAndFanOpensBothWays() {
        let right = CGPoint(x: 200, y: 60)
        let left = CGPoint(x: 100, y: 60)
        let sweep = StatsRevealShape(style: .sweep, progress: 0.3).path(in: rect)
        XCTAssertTrue(sweep.contains(right))
        XCTAssertFalse(sweep.contains(left))
        let fan = StatsRevealShape(style: .fan, progress: 0.4).path(in: rect)
        XCTAssertTrue(fan.contains(right))
        XCTAssertTrue(fan.contains(left))
        XCTAssertFalse(fan.contains(CGPoint(x: 150, y: 190)))
    }

    func testEveryColumnFinishesTogetherWithTheReveal() {
        for position in stride(from: CGFloat(0), through: 1, by: 0.25) {
            XCTAssertEqual(StatsRevealShape.columnGrowth(at: position, progress: 0), 0)
            XCTAssertEqual(StatsRevealShape.columnGrowth(at: position, progress: 1), 1, accuracy: 0.0001)
        }
    }

    func testEveryCardHasItsOwnWayIn() {
        let motions = StatsEntranceCard.allCases.map { "\($0.motion.x),\($0.motion.y),\($0.motion.extraScale)" }
        XCTAssertEqual(Set(motions).count, motions.count)
    }
}
