import CoreLocation
import XCTest
@testable import Milehound

/// A median U-turn Apple splits into two short same-side turns becomes one U-turn step.
final class ManeuverMergeTests: XCTestCase {
    private func split(
        first: Double = -90,
        second: Double = -90,
        connector: Double = 20,
        firstText: String = "Turn left",
        secondText: String = "Bear left"
    ) -> [RouteStep] {
        [
            RouteStep(instruction: "", distanceMeters: 0),
            RouteStep(instruction: firstText, distanceMeters: 300, at: CLLocationCoordinate2D(latitude: 41, longitude: 29), turnAngle: first),
            RouteStep(instruction: secondText, distanceMeters: connector, turnAngle: second),
            RouteStep(instruction: "Arrive at the destination", distanceMeters: 500),
        ]
    }

    func testShortLeftLeftIsOneUTurnLeft() {
        let merged = ManeuverMerge.mergingUTurns(split())
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged[1].turnAngle, -180)
        XCTAssertEqual(merged[1].distanceMeters, 300, "the U-turn stays at the first junction")
        XCTAssertEqual(merged[1].maneuver?.latitude, 41)
        XCTAssertEqual(merged[2].distanceMeters, 520, "the connector moves onto the next step")
        XCTAssertEqual(ManeuverClassifier.kind(for: merged[1].instruction, turnAngle: merged[1].turnAngle), .uTurn(.left))
    }

    func testMergedUTurnHasNoThenChip() {
        let maneuver = PlannedRouteProgress.upcomingManeuver(traveledMeters: 100, steps: ManeuverMerge.mergingUTurns(split()))
        XCTAssertEqual(maneuver?.kind, .uTurn(.left))
        XCTAssertNil(maneuver?.then, "the destination is 500 m on; nothing close follows")
    }

    func testTurkishSplitMerges() {
        let merged = ManeuverMerge.mergingUTurns(split(firstText: "Sola dönün", secondText: "Hafif sola dönün"))
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(ManeuverClassifier.kind(for: merged[1].instruction, turnAngle: merged[1].turnAngle), .uTurn(.left))
    }

    func testLongConnectorIsTwoCorners() {
        let steps = split(connector: 60)
        XCTAssertEqual(ManeuverMerge.mergingUTurns(steps), steps)
    }

    func testNormalTurnStaysATurn() {
        let steps = split(second: -10, secondText: "Continue onto Kennedy Cd.")
        XCTAssertEqual(ManeuverMerge.mergingUTurns(steps), steps)
        XCTAssertEqual(ManeuverClassifier.kind(for: "Turn left", turnAngle: -90), .turn(.left, .normal))
    }

    func testOppositeSidesDoNotMerge() {
        let steps = split(second: 90, secondText: "Turn right")
        XCTAssertEqual(ManeuverMerge.mergingUTurns(steps), steps)
    }

    func testRightHandUTurnInLeftHandTraffic() {
        let merged = ManeuverMerge.mergingUTurns(split(first: 90, second: 95, firstText: "Turn right", secondText: "Bear right"))
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(ManeuverClassifier.kind(for: merged[1].instruction, turnAngle: merged[1].turnAngle), .uTurn(.right))
    }

    func testRoundaboutExitIsNotFolded() {
        let steps = split(firstText: "At the roundabout, take the second exit")
        XCTAssertEqual(ManeuverMerge.mergingUTurns(steps), steps)
    }

    func testTwoUTurnsOnOneRouteBothFold() {
        let steps = [
            RouteStep(instruction: "", distanceMeters: 0),
            RouteStep(instruction: "Turn left", distanceMeters: 300, turnAngle: -90),
            RouteStep(instruction: "Turn left", distanceMeters: 18, turnAngle: -90),
            RouteStep(instruction: "Turn right", distanceMeters: 400, turnAngle: 85),
            RouteStep(instruction: "Bear right", distanceMeters: 25, turnAngle: 80),
            RouteStep(instruction: "Arrive", distanceMeters: 200),
        ]
        let merged = ManeuverMerge.mergingUTurns(steps)
        XCTAssertEqual(merged.map(\.distanceMeters), [0, 300, 418, 225])
        XCTAssertEqual(merged.map(\.turnAngle), [nil, -180, 165, nil])
    }

    // MARK: Classifier

    func testHairpinAngleIsAUTurnWithoutTheWord() {
        XCTAssertEqual(ManeuverClassifier.kind(for: "Turn left onto Gazi Blv.", turnAngle: -170), .uTurn(.left))
        XCTAssertEqual(ManeuverClassifier.kind(for: "Sağa dönün", turnAngle: 160), .uTurn(.right))
        // Called sharp: a sharp turn, not a U.
        XCTAssertEqual(ManeuverClassifier.kind(for: "Keskin sola dönün", turnAngle: -165), .turn(.left, .sharp))
        // Under the floor: still a sharp turn by its angle.
        XCTAssertEqual(ManeuverClassifier.kind(for: "Turn right", turnAngle: 140), .turn(.right, .sharp))
    }
}
