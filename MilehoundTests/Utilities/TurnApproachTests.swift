import CoreLocation
import SwiftUI
import XCTest
@testable import Milehound

/// Junction reading, the approach beats, the card sizes, and where the turn moment may go.
final class TurnApproachTests: XCTestCase {
    // MARK: ManeuverClassifier

    func testTurkishForkTextIsKeepNotStraight() {
        // These used to fall through to `arrow.up`: the driver saw "go straight" at a fork.
        XCTAssertEqual(ManeuverClassifier.kind(for: "Sağdan devam edin", turnAngle: nil), .keep(.right))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Solda kalın", turnAngle: nil), .keep(.left))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Sağda kalarak O-4 yönüne devam edin", turnAngle: nil), .keep(.right))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Keep right at the fork", turnAngle: nil), .keep(.right))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Keep left to stay on D100", turnAngle: nil), .keep(.left))
    }

    func testTurnsCarrySideAndSharpness() {
        XCTAssertEqual(ManeuverClassifier.kind(for: "Sağa dönün", turnAngle: nil), .turn(.right, .normal))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Atatürk Cd. üzerinde sola dönün", turnAngle: nil), .turn(.left, .normal))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Hafif sağa dönün", turnAngle: nil), .turn(.right, .slight))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Turn sharply left", turnAngle: -150), .turn(.left, .sharp))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Turn right onto Main St and continue", turnAngle: 90), .turn(.right, .normal))
    }

    func testExitsMergesRoundaboutsAndArrival() {
        XCTAssertEqual(ManeuverClassifier.kind(for: "Soldan çıkışı kullanın", turnAngle: nil), .exit(.left))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Take exit 12 toward Ankara", turnAngle: 30), .exit(.right))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Kavşakta 2. çıkıştan çıkın", turnAngle: nil), .roundabout(exit: 2))
        XCTAssertEqual(ManeuverClassifier.kind(for: "At the roundabout, take the third exit", turnAngle: nil), .roundabout(exit: 3))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Merge onto E80", turnAngle: nil), .merge(nil))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Hedefiniz sağda", turnAngle: nil), .arrive)
        XCTAssertEqual(ManeuverClassifier.kind(for: "U dönüşü yapın", turnAngle: nil), .uTurn(.left))
    }

    func testPlainJunctionIsNotARoundabout() {
        // "Kavşak" alone is any junction; only a counted exit or "döner kavşak" is a roundabout.
        XCTAssertEqual(ManeuverClassifier.kind(for: "Kavşakta sağa dönün", turnAngle: nil), .turn(.right, .normal))
    }

    func testRoadAngleOverridesMisleadingVerb() {
        // Says turn, bends 12°: a fork arm.
        XCTAssertEqual(ManeuverClassifier.kind(for: "Sağa dönün", turnAngle: 12), .keep(.right))
        // Says keep, bends 75°: a real (slight) turn.
        XCTAssertEqual(ManeuverClassifier.kind(for: "Sağdan devam edin", turnAngle: 75), .turn(.right, .slight))
        // No side in the words: the angle gives it.
        XCTAssertEqual(ManeuverClassifier.kind(for: "Continue onto Bağdat Cd.", turnAngle: -95), .turn(.left, .normal))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Continue onto Bağdat Cd.", turnAngle: 6), .straight)
    }

    func testTurnAngleFromPolylines() {
        let incoming = [
            CLLocationCoordinate2D(latitude: 41.0, longitude: 29.0),
            CLLocationCoordinate2D(latitude: 41.0005, longitude: 29.0),
        ]
        let east = [
            CLLocationCoordinate2D(latitude: 41.0005, longitude: 29.0),
            CLLocationCoordinate2D(latitude: 41.0005, longitude: 29.0006),
        ]
        let west = [
            CLLocationCoordinate2D(latitude: 41.0005, longitude: 29.0),
            CLLocationCoordinate2D(latitude: 41.0005, longitude: 28.9994),
        ]
        XCTAssertEqual(ManeuverGeometry.turnAngle(incoming: incoming, outgoing: east) ?? 0, 90, accuracy: 2)
        XCTAssertEqual(ManeuverGeometry.turnAngle(incoming: incoming, outgoing: west) ?? 0, -90, accuracy: 2)
    }

    func testUpcomingManeuverCarriesKindIndexAndThen() {
        let steps = [
            RouteStep(instruction: "", distanceMeters: 0),
            RouteStep(instruction: "Sağdan devam edin", distanceMeters: 400, at: CLLocationCoordinate2D(latitude: 41, longitude: 29)),
            RouteStep(instruction: "Sola dönün", distanceMeters: 120),
            RouteStep(instruction: "Hedefiniz sağda", distanceMeters: 300),
        ]
        let next = PlannedRouteProgress.upcomingManeuver(traveledMeters: 100, steps: steps)
        XCTAssertEqual(next?.kind, .keep(.right))
        XCTAssertEqual(next?.stepIndex, 1)
        XCTAssertEqual(next?.coordinate?.latitude, 41)
        XCTAssertEqual(next?.then?.kind, .turn(.left, .normal))
        XCTAssertEqual(next?.then?.gapMeters, 120)

        let later = PlannedRouteProgress.upcomingManeuver(traveledMeters: 450, steps: steps)
        XCTAssertEqual(later?.kind, .turn(.left, .normal))
        XCTAssertNil(later?.then, "300 m gap is beyond the then-window")
    }

    // MARK: Tracker

    private func maneuver(_ distance: Double, step: Int = 1, kind: ManeuverKind = .keep(.right)) -> UpcomingManeuver {
        UpcomingManeuver(distanceMeters: distance, instruction: "x", kind: kind, stepIndex: step)
    }

    private var t0: Date { Date(timeIntervalSinceReferenceDate: 1_000) }

    func testCityApproachRunsPrepareExpandFillMoment() {
        var tracker = TurnApproach.Tracker()
        let speed = 10.0 // 36 km/h → 100 m expand
        tracker.update(maneuver: maneuver(800), routeKey: 1, speed: speed, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .cruise)
        tracker.update(maneuver: maneuver(480), routeKey: 1, speed: speed, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .prepare)
        tracker.update(maneuver: maneuver(100), routeKey: 1, speed: speed, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .expanded)
        XCTAssertEqual(tracker.state.expandDistance, 100)
        XCTAssertEqual(tracker.state.slices, 0)
        XCTAssertEqual(tracker.state.expansionToken, 1)
        tracker.update(maneuver: maneuver(50), routeKey: 1, speed: speed, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.slices, 5)
        tracker.update(maneuver: maneuver(20), routeKey: 1, speed: speed, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.slices, 8)
        // 10 m at 10 m/s is one second away: the moment.
        tracker.update(maneuver: maneuver(10), routeKey: 1, speed: speed, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .turnMoment)
        XCTAssertEqual(tracker.state.slices, 10)
        XCTAssertEqual(tracker.state.momentKind, .keep(.right))
        XCTAssertEqual(tracker.state.momentToken, 1)
    }

    func testSlicesNeverDrainOnGPSJitter() {
        var tracker = TurnApproach.Tracker()
        tracker.update(maneuver: maneuver(90), routeKey: 1, speed: 5, blocked: false, now: t0)
        tracker.update(maneuver: maneuver(40), routeKey: 1, speed: 5, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.slices, 6)
        tracker.update(maneuver: maneuver(60), routeKey: 1, speed: 5, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.slices, 6)
        XCTAssertEqual(tracker.state.phase, .expanded)
    }

    func testHysteresisKeepsTheCardFromFlickering() {
        var tracker = TurnApproach.Tracker()
        tracker.update(maneuver: maneuver(490), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .prepare)
        tracker.update(maneuver: maneuver(520), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .prepare, "Under 540 m stays in prepare")
        tracker.update(maneuver: maneuver(540), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .cruise)

        tracker.update(maneuver: maneuver(95), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .expanded)
        tracker.update(maneuver: maneuver(110), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .expanded, "Under expand + 20 m stays expanded")
        tracker.update(maneuver: maneuver(120), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .prepare)
    }

    func testExpandDistanceFollowsSpeed() {
        XCTAssertEqual(TurnApproach.expandDistance(speed: 30 / 3.6), 100)
        XCTAssertEqual(TurnApproach.expandDistance(speed: 50 / 3.6), 100 * 50 / 45, accuracy: 0.5)
        XCTAssertEqual(TurnApproach.expandDistance(speed: 120 / 3.6), 120 / 3.6 * 8, accuracy: 0.5)
        XCTAssertEqual(TurnApproach.expandDistance(speed: 200 / 3.6), 400)

        var tracker = TurnApproach.Tracker()
        tracker.update(maneuver: maneuver(260), routeKey: 1, speed: 120 / 3.6, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .expanded)
        let fixed = tracker.state.expandDistance
        // Slowing down does not resize the slices of this junction.
        tracker.update(maneuver: maneuver(200), routeKey: 1, speed: 5, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.expandDistance, fixed)
    }

    func testMomentFiresOnceAndSettlesBackToCruise() {
        var tracker = TurnApproach.Tracker()
        tracker.update(maneuver: maneuver(60), routeKey: 1, speed: 10, blocked: false, now: t0)
        tracker.update(maneuver: maneuver(0), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .turnMoment)
        XCTAssertEqual(tracker.nextDeadline, t0.addingTimeInterval(TurnApproach.momentDuration))
        XCTAssertFalse(tracker.tick(now: t0.addingTimeInterval(0.5)))
        XCTAssertTrue(tracker.tick(now: t0.addingTimeInterval(1.2)))
        XCTAssertEqual(tracker.state.phase, .settling)
        XCTAssertTrue(tracker.tick(now: t0.addingTimeInterval(1.7)))
        XCTAssertEqual(tracker.state.phase, .cruise, "Same junction, still 0 m away: stays quiet")
        tracker.update(maneuver: maneuver(0), routeKey: 1, speed: 10, blocked: false, now: t0.addingTimeInterval(2))
        XCTAssertEqual(tracker.state.phase, .cruise)
        XCTAssertEqual(tracker.state.momentToken, 1)
    }

    func testCloseFollowingJunctionExpandsRightAfterTheMoment() {
        var tracker = TurnApproach.Tracker()
        tracker.update(maneuver: maneuver(60, step: 1), routeKey: 1, speed: 10, blocked: false, now: t0.addingTimeInterval(-6))
        tracker.update(maneuver: maneuver(5, step: 1), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .turnMoment)
        tracker.update(maneuver: maneuver(70, step: 2, kind: .turn(.left, .normal)), routeKey: 1, speed: 10, blocked: false, now: t0.addingTimeInterval(1))
        XCTAssertEqual(tracker.state.phase, .turnMoment, "The moment finishes first")
        tracker.tick(now: t0.addingTimeInterval(1.2))
        tracker.tick(now: t0.addingTimeInterval(1.7))
        XCTAssertEqual(tracker.state.phase, .expanded)
        XCTAssertEqual(tracker.state.slices, 3)
    }

    /// A fresh route or a reroute that starts on top of a junction: no "Now", the card just stays full.
    func testJunctionFirstSeenAtItsMomentStaysQuiet() {
        var tracker = TurnApproach.Tracker()
        tracker.update(maneuver: maneuver(0, step: 1), routeKey: 1, speed: 30, blocked: false, now: t0)
        XCTAssertNotEqual(tracker.state.phase, .turnMoment)
        XCTAssertEqual(tracker.state.momentToken, 0)
        tracker.update(maneuver: maneuver(0, step: 1), routeKey: 1, speed: 30, blocked: false, now: t0.addingTimeInterval(1))
        XCTAssertEqual(tracker.state.momentToken, 0)
        // The next junction, watched from afar, gets its moment as usual.
        tracker.update(maneuver: maneuver(300, step: 2), routeKey: 1, speed: 30, blocked: false, now: t0.addingTimeInterval(2))
        tracker.tick(now: t0.addingTimeInterval(3))
        tracker.update(maneuver: maneuver(30, step: 2), routeKey: 1, speed: 30, blocked: false, now: t0.addingTimeInterval(11))
        XCTAssertEqual(tracker.state.phase, .turnMoment)
    }

    func testLatePassSkipsTheMoment() {
        var tracker = TurnApproach.Tracker()
        tracker.update(maneuver: maneuver(80, step: 1), routeKey: 1, speed: 3, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .expanded)
        // Next fix already names the following step: GPS lag hid the junction.
        tracker.update(maneuver: maneuver(600, step: 2), routeKey: 1, speed: 3, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .settling)
        XCTAssertEqual(tracker.state.momentToken, 0, "No 'turn now' after the turn")
    }

    func testMissedTurnEmptiesTheCardWithoutAMoment() {
        var tracker = TurnApproach.Tracker()
        tracker.update(maneuver: maneuver(40), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .expanded)
        tracker.update(maneuver: maneuver(10), routeKey: 1, speed: 10, blocked: true, now: t0)
        XCTAssertEqual(tracker.state.phase, .cruise)
        XCTAssertEqual(tracker.state.slices, 0)
        XCTAssertEqual(tracker.state.momentToken, 0)
    }

    func testArrivalAndStraightHaveNoMoment() {
        var tracker = TurnApproach.Tracker()
        tracker.update(maneuver: maneuver(0, kind: .arrive), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(tracker.state.phase, .expanded)
        XCTAssertEqual(tracker.state.momentToken, 0)

        var straight = TurnApproach.Tracker()
        straight.update(maneuver: maneuver(50, kind: .straight), routeKey: 1, speed: 10, blocked: false, now: t0)
        XCTAssertEqual(straight.state.phase, .cruise)
    }

    func testEstimatedDistanceMovesBetweenFixesWithinLimits() {
        var state = TurnApproachState()
        state.fixDistance = 80
        state.fixSpeed = 10
        state.fixAt = t0
        XCTAssertEqual(state.estimatedDistance(at: t0.addingTimeInterval(0.5)), 75, accuracy: 0.01)
        XCTAssertEqual(state.estimatedDistance(at: t0.addingTimeInterval(5)), 70, accuracy: 0.01, "Never past the next 10 m step")
    }

    // MARK: RouteCardMetrics

    func testCruiseKeepsTodaysSizesOnRegularWidth() {
        let metrics = RouteCardMetrics.resolve(cardWidth: 262, heightBudget: nil)
        XCTAssertEqual(metrics.widthClass, .regular)
        XCTAssertEqual(metrics.bannerGlyph, 30)
        XCTAssertEqual(metrics.bannerFont, 11 * 1.25 + 2, accuracy: 0.001)
    }

    func testWidthClassesAcrossShells() {
        XCTAssertEqual(RouteCardMetrics.widthClass(for: 199), .narrow)   // closed Duo upright
        XCTAssertEqual(RouteCardMetrics.widthClass(for: 235), .regular)  // iPhone SE
        XCTAssertEqual(RouteCardMetrics.widthClass(for: 300), .regular)  // Pro Max
        XCTAssertEqual(RouteCardMetrics.widthClass(for: 506), .wide)     // landscape cover
        XCTAssertEqual(RouteCardMetrics.resolve(cardWidth: 506, heightBudget: nil).layout, .inline)
        XCTAssertEqual(
            RouteCardMetrics.resolve(cardWidth: 506, heightBudget: nil, isAccessibilitySize: true).layout,
            .stacked
        )
    }

    func testTightBudgetDropsInOrderAndNeverOverflows() {
        let roomy = RouteCardMetrics.resolve(cardWidth: 262, heightBudget: 600, hasThen: true)
        XCTAssertTrue(roomy.showsETA && roomy.showsThen && roomy.showsSentence)

        let full = roomy.expandedHeight
        let noETA = RouteCardMetrics.resolve(cardWidth: 262, heightBudget: full - 10, hasThen: true)
        XCTAssertFalse(noETA.showsETA)
        XCTAssertTrue(noETA.showsThen)

        for budget in stride(from: 60.0, through: 300.0, by: 20.0) {
            let metrics = RouteCardMetrics.resolve(cardWidth: 262, heightBudget: budget, hasThen: true)
            if budget >= 110 {
                XCTAssertLessThanOrEqual(metrics.expandedHeight, budget + 0.5, "budget \(budget)")
            }
        }
    }

    // MARK: TurnMomentLayout

    func testMomentSquareAvoidsCardHUDPuckAndHinge() {
        let cases: [(String, CGSize, CGRect, CGRect, CGRect?)] = [
            ("se", CGSize(width: 375, height: 667), CGRect(x: 64, y: 28, width: 235, height: 190), CGRect(x: 0, y: 520, width: 375, height: 147), nil),
            ("pro", CGSize(width: 402, height: 874), CGRect(x: 64, y: 62, width: 262, height: 210), CGRect(x: 0, y: 700, width: 402, height: 174), nil),
            ("landscape", CGSize(width: 874, height: 402), CGRect(x: 356, y: 32, width: 506, height: 120), CGRect(x: 0, y: 260, width: 874, height: 142), nil),
            ("duo-upright", CGSize(width: 680, height: 1100), CGRect(x: 12, y: 80, width: 321, height: 200), CGRect(x: 0, y: 960, width: 680, height: 140), CGRect(x: 0, y: 538, width: 680, height: 24)),
        ]
        for (name, size, card, hud, hinge) in cases {
            let puck = CGPoint(x: size.width / 2, y: size.height / 2)
            let obstacles = [card, hud] + (hinge.map { [$0] } ?? [])
            guard let square = TurnMomentLayout.frame(container: size, puck: puck, obstacles: obstacles) else {
                continue
            }
            XCTAssertGreaterThanOrEqual(square.width, TurnMomentLayout.minSide, name)
            for obstacle in obstacles {
                XCTAssertFalse(square.intersects(obstacle), "\(name) overlaps \(obstacle)")
            }
            let puckBox = CGRect(x: puck.x - 56, y: puck.y - 56, width: 112, height: 112)
            XCTAssertFalse(square.intersects(puckBox), "\(name) covers the car")
            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(square), name)
        }
    }

    // MARK: TurnFillPalette

    func testEveryThemeKeepsWhiteInkReadableOnThePlateAndSlices() {
        for palette in ShellPalette.allCases {
            for scheme in [ColorScheme.light, .dark] {
                let tint = palette.atmosphere(for: scheme).tint
                let plate = TurnFillPalette.plate(from: tint)
                XCTAssertGreaterThanOrEqual(TurnFillPalette.contrastWithWhite(plate), 4.5, "\(palette) \(scheme) plate")
                let lead = TurnFillPalette.slice(from: tint, index: 4, filled: 5)
                let body = TurnFillPalette.slice(from: tint, index: 0, filled: 5)
                XCTAssertGreaterThanOrEqual(TurnFillPalette.contrastWithWhite(body), 4.5)
                XCTAssertLessThan(TurnFillPalette.luminance(lead), TurnFillPalette.luminance(body), "lead slice is deeper")
            }
        }
    }

    // MARK: Glyph geometry

    func testGlyphGeometryStaysInsideTheSquareAndMirrors() {
        let kinds: [ManeuverKind] = [
            .straight, .turn(.right, .slight), .turn(.left, .normal), .turn(.right, .sharp),
            .keep(.left), .keep(.right), .exit(.right), .merge(.left), .roundabout(exit: 3),
            .roundabout(exit: 5), .uTurn(.left), .arrive,
        ]
        for kind in kinds {
            for clockwise in [false, true] {
                let geometry = ManeuverGlyphGeometry.make(kind, clockwiseRoundabout: clockwise)
                let all = geometry.route + geometry.roads.flatMap { $0 }
                for point in all {
                    XCTAssertTrue((0...1).contains(point.x) && (0...1).contains(point.y), "\(kind) \(point)")
                }
                XCTAssertGreaterThanOrEqual(geometry.route.count, 2)
            }
        }
        let right = ManeuverGlyphGeometry.make(.keep(.right))
        let left = ManeuverGlyphGeometry.make(.keep(.left))
        XCTAssertGreaterThan(right.route.last!.x, 0.5)
        XCTAssertLessThan(left.route.last!.x, 0.5)
    }

    func testRoundaboutCirculatesWithTraffic() {
        // Right-hand traffic: the first exit is to the right of the entry.
        let ccw = ManeuverGlyphGeometry.make(.roundabout(exit: 1), clockwiseRoundabout: false)
        XCTAssertGreaterThan(ccw.route.last!.x, 0.5)
        let cw = ManeuverGlyphGeometry.make(.roundabout(exit: 1), clockwiseRoundabout: true)
        XCTAssertLessThan(cw.route.last!.x, 0.5)
    }

    func testTrimmedRouteEndsWhereAsked() {
        let geometry = ManeuverGlyphGeometry.make(.straight)
        let half = geometry.trimmedRoute(0.5)
        XCTAssertEqual(half.points.last!.y, (0.92 + 0.1) / 2, accuracy: 0.001)
        XCTAssertEqual(half.tangent.dy, -1, accuracy: 0.001)
    }
}
