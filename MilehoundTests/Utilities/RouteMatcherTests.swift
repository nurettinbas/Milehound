import CoreLocation
import XCTest
@testable import Milehound

final class RouteMatcherTests: XCTestCase {
    private func c(_ east: Double, _ north: Double) -> CLLocationCoordinate2D {
        TurnScenario.coordinate(east, north)
    }

    /// Dense line through metre waypoints, 5 m vertices.
    private func line(_ points: [(Double, Double)]) -> (coords: [CLLocationCoordinate2D], cumulative: [Double]) {
        var coords: [CLLocationCoordinate2D] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let length = hypot(b.0 - a.0, b.1 - a.1)
            let count = max(1, Int(length / 5))
            for i in 0..<count {
                let t = Double(i) / Double(count)
                coords.append(c(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t))
            }
        }
        coords.append(c(points.last!.0, points.last!.1))
        return (coords, PlannedRouteProgress.cumulativeDistances(coords))
    }

    private let start = Date(timeIntervalSince1970: 0)

    // MARK: Matcher

    func testOutAndBackPicksTheCarriagewayHeadingTheSameWay() {
        // Up at x = 0, back down at x = 18.
        let route = line([(0, 0), (0, 400), (18, 400), (18, 0)])
        var matcher = RouteMatcher()
        _ = matcher.match(vehicle: c(0, 50), course: 0, speed: 8, now: start,
                          coordinates: route.coords, cumulative: route.cumulative)
        // 11 m east: closer to the return leg (7 m) than to its own (11 m).
        let match = matcher.match(vehicle: c(11, 58), course: 0, speed: 8, now: start.addingTimeInterval(1),
                                  coordinates: route.coords, cumulative: route.cumulative)
        XCTAssertEqual(match?.along ?? 0, 58, accuracy: 3)
        XCTAssertEqual(match?.measure.segmentBearing ?? -1, 0, accuracy: 1)
    }

    func testFirstFixUsesHeadingToChooseBetweenNearbyLegs() {
        let route = line([(0, 0), (0, 400), (18, 400), (18, 0)])
        var matcher = RouteMatcher()
        let southbound = matcher.match(vehicle: c(10, 100), course: 180, speed: 8, now: start,
                                       coordinates: route.coords, cumulative: route.cumulative)
        XCTAssertGreaterThan(southbound?.along ?? 0, 400, "southbound car belongs on the return leg")
    }

    func testJitterBackwardsIsCapped() {
        let route = line([(0, 0), (0, 600)])
        var matcher = RouteMatcher()
        let first = matcher.match(vehicle: c(0, 300), course: 0, speed: 0, now: start,
                                  coordinates: route.coords, cumulative: route.cumulative)
        let reached = try! XCTUnwrap(first?.along)
        let back = matcher.match(vehicle: c(0, 265), course: 0, speed: 0, now: start.addingTimeInterval(1),
                                 coordinates: route.coords, cumulative: route.cumulative)
        XCTAssertEqual(back?.along ?? 0, reached - RouteMatcher.backtrackMeters, accuracy: 0.01)
        // A small slip is kept as measured.
        let small = matcher.match(vehicle: c(0, 275), course: 0, speed: 0, now: start.addingTimeInterval(2),
                                  coordinates: route.coords, cumulative: route.cumulative)
        XCTAssertLessThan(small?.along ?? 0, reached - RouteMatcher.backtrackMeters + 0.01)
    }

    func testSelfCrossingRouteKeepsTheCurrentPass() {
        // A loop that crosses its own start leg at (0, 200), like an overpass.
        let route = line([(0, 0), (0, 300), (100, 300), (100, 200), (-200, 200)])
        var matcher = RouteMatcher()
        _ = matcher.match(vehicle: c(0, 180), course: 0, speed: 10, now: start,
                          coordinates: route.coords, cumulative: route.cumulative)
        let atCrossing = matcher.match(vehicle: c(0, 199), course: 0, speed: 10, now: start.addingTimeInterval(1),
                                       coordinates: route.coords, cumulative: route.cumulative)
        XCTAssertEqual(atCrossing?.along ?? 0, 199, accuracy: 3, "still on the first pass northbound")
    }

    func testLongGapReacquiresAheadOnTheRoute() {
        let route = line([(0, 0), (0, 2_000)])
        var matcher = RouteMatcher()
        _ = matcher.match(vehicle: c(0, 100), course: 0, speed: 15, now: start,
                          coordinates: route.coords, cumulative: route.cumulative)
        // Out of a tunnel 900 m on.
        let after = matcher.match(vehicle: c(2, 1_000), course: 0, speed: 15, now: start.addingTimeInterval(2),
                                  coordinates: route.coords, cumulative: route.cumulative)
        XCTAssertEqual(after?.along ?? 0, 1_000, accuracy: 3)
        XCTAssertLessThan(after?.measure.offRouteMeters ?? .infinity, 5)
    }

    func testCarOffTheRouteIsReportedFarNotSnappedElsewhere() {
        let route = line([(0, 0), (0, 300), (18, 300), (18, 0)])
        var matcher = RouteMatcher()
        _ = matcher.match(vehicle: c(0, 100), course: 0, speed: 10, now: start,
                          coordinates: route.coords, cumulative: route.cumulative)
        // Turned west into a side street.
        let away = matcher.match(vehicle: c(-120, 110), course: 270, speed: 10, now: start.addingTimeInterval(1),
                                 coordinates: route.coords, cumulative: route.cumulative)
        XCTAssertGreaterThan(away?.measure.offRouteMeters ?? 0, PlannedRouteProgress.offRouteMeters)
    }

    func testSlowCarIgnoresUnreliableCourse() {
        let route = line([(0, 0), (0, 400), (18, 400), (18, 0)])
        var matcher = RouteMatcher()
        _ = matcher.match(vehicle: c(0, 50), course: 0, speed: 8, now: start,
                          coordinates: route.coords, cumulative: route.cumulative)
        // Creeping at lights; course reads backwards, which must not flip it onto the return leg.
        let creeping = matcher.match(vehicle: c(2, 52), course: 180, speed: 0.5, now: start.addingTimeInterval(1),
                                     coordinates: route.coords, cumulative: route.cumulative)
        XCTAssertEqual(creeping?.along ?? 0, 52, accuracy: 3)
    }

    func testSegmentLookup() {
        let cumulative: [Double] = [0, 10, 25, 40]
        XCTAssertEqual(RouteMatcher.segment(containing: -5, cumulative: cumulative), 0)
        XCTAssertEqual(RouteMatcher.segment(containing: 12, cumulative: cumulative), 1)
        XCTAssertEqual(RouteMatcher.segment(containing: 25, cumulative: cumulative), 2)
        XCTAssertEqual(RouteMatcher.segment(containing: 99, cumulative: cumulative), 2)
    }

    // MARK: Anchors

    func testAnchorsPinEachVisitOfARepeatedCornerSeparately() {
        // Passes (0, 200) twice: first northbound, later westbound after a loop.
        let points: [(Double, Double)] = [(0, 0), (0, 300), (100, 300), (100, 200), (-200, 200)]
        let route = line(points)
        let steps = [
            RouteStep(instruction: "", distanceMeters: 0, at: c(0, 0)),
            RouteStep(instruction: "Turn right", distanceMeters: 300, at: c(0, 300)),
            RouteStep(instruction: "Turn right", distanceMeters: 100, at: c(100, 300)),
            RouteStep(instruction: "Turn right", distanceMeters: 100, at: c(100, 200)),
            RouteStep(instruction: "Arrive", distanceMeters: 300, at: c(-200, 200)),
        ]
        let anchors = RouteStepAnchors.anchors(steps: steps, coordinates: route.coords,
                                               cumulative: route.cumulative, routeMeters: 800)
        // Metre grid vs. the great-circle length differ by a fraction of a percent.
        for (anchor, expected) in zip(anchors, [0.0, 300, 400, 500, 800]) {
            XCTAssertEqual(anchor.along, expected, accuracy: 3)
        }
        XCTAssertEqual(anchors.count, 5)
        XCTAssertEqual(anchors[1].outgoingBearing, 90, accuracy: 2)
        XCTAssertEqual(anchors[3].outgoingBearing, 270, accuracy: 2)
    }

    func testAnchorsNeedStepGeometry() {
        let route = line([(0, 0), (0, 300)])
        let steps = [
            RouteStep(instruction: "", distanceMeters: 100),
            RouteStep(instruction: "Turn left", distanceMeters: 200),
        ]
        XCTAssertTrue(RouteStepAnchors.anchors(steps: steps, coordinates: route.coords,
                                               cumulative: route.cumulative, routeMeters: 300).isEmpty)
    }

    func testPassingNeedsDistanceAndHeading() {
        let anchor = RouteStepAnchors.Anchor(along: 300, outgoingBearing: 90)
        // Cut the corner but still heading north.
        XCTAssertFalse(RouteStepAnchors.hasPassed(anchor, along: 316, course: 0, speed: 8))
        // Turned onto the new road.
        XCTAssertTrue(RouteStepAnchors.hasPassed(anchor, along: 316, course: 85, speed: 8))
        // Not far enough yet.
        XCTAssertFalse(RouteStepAnchors.hasPassed(anchor, along: 310, course: 90, speed: 8))
        // No usable heading: needs the longer margin.
        XCTAssertFalse(RouteStepAnchors.hasPassed(anchor, along: 320, course: -1, speed: 8))
        XCTAssertTrue(RouteStepAnchors.hasPassed(anchor, along: 331, course: -1, speed: 8))
        // Road keeps bending: far enough past counts regardless of heading.
        XCTAssertTrue(RouteStepAnchors.hasPassed(anchor, along: 381, course: 0, speed: 8))
    }

    func testAnchoredUpcomingStaysOnTheJunctionUntilPassed() {
        let steps = [
            RouteStep(instruction: "", distanceMeters: 0, at: c(0, 0)),
            RouteStep(instruction: "Turn right", distanceMeters: 300, at: c(0, 300)),
            RouteStep(instruction: "Turn left", distanceMeters: 40, at: c(40, 300)),
            RouteStep(instruction: "Arrive", distanceMeters: 300, at: c(40, 600)),
        ]
        let anchors = [
            RouteStepAnchors.Anchor(along: 0, outgoingBearing: 0),
            RouteStepAnchors.Anchor(along: 300, outgoingBearing: 90),
            RouteStepAnchors.Anchor(along: 340, outgoingBearing: 0),
            RouteStepAnchors.Anchor(along: 640, outgoingBearing: -1),
        ]
        let before = PlannedRouteProgress.upcomingManeuver(along: 306, anchors: anchors, passed: 0, steps: steps)
        XCTAssertEqual(before?.stepIndex, 1)
        XCTAssertEqual(before?.distanceMeters, 0)
        XCTAssertEqual(before?.then?.kind.side, .left)
        XCTAssertEqual(before?.then?.gapMeters, 40)
        let after = PlannedRouteProgress.upcomingManeuver(along: 320, anchors: anchors, passed: 1, steps: steps)
        XCTAssertEqual(after?.stepIndex, 2)
        XCTAssertEqual(after?.distanceMeters, 20)
    }

    // MARK: Classifier and angle

    func testSideWordClosestToTheVerbWins() {
        XCTAssertEqual(ManeuverClassifier.kind(for: "Sağdaki şeritten sola dönün", turnAngle: nil).side, .left)
        XCTAssertEqual(ManeuverClassifier.kind(for: "Soldaki şeritte kalarak sağa dönün", turnAngle: nil).side, .right)
        XCTAssertEqual(ManeuverClassifier.kind(for: "Turn right, then keep left", turnAngle: nil).side, .right)
        XCTAssertEqual(ManeuverClassifier.kind(for: "Use the left lane to turn right", turnAngle: nil).side, .right)
        XCTAssertEqual(ManeuverClassifier.kind(for: "Sağdan devam edin", turnAngle: nil), .keep(.right))
    }

    /// Recorded on I-280: the ramp leaves to the right while the motorway bends left, so the bend reads
    /// −9°. An exit without a side word is on the traffic side; Apple names left exits.
    func testUnnamedExitIsOnTheTrafficSide() {
        XCTAssertEqual(ManeuverClassifier.kind(for: "Take the exit onto Page Mill Rd", turnAngle: -8.9), .exit(.right))
        XCTAssertEqual(
            ManeuverClassifier.kind(for: "Take exit 24B on the left to merge onto US-101 North", turnAngle: 46),
            .exit(.left)
        )
    }

    func testTextSideIsNotOverturnedByAContraryAngle() {
        XCTAssertEqual(ManeuverClassifier.kind(for: "Turn left", turnAngle: 70).side, .left)
    }

    func testTinyArmsGiveNoAngle() {
        let incoming = [c(0, 0), c(0, 5)]
        let outgoing = [c(0, 5), c(30, 5)]
        XCTAssertNil(ManeuverGeometry.turnAngle(incoming: incoming, outgoing: outgoing))
        let longer = [c(0, -30), c(0, 5)]
        XCTAssertEqual(ManeuverGeometry.turnAngle(incoming: longer, outgoing: outgoing) ?? 0, 90, accuracy: 2)
    }
}
