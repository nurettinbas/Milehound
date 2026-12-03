import CoreLocation
import Foundation

/// One Apple driving step. The instruction is Apple's text; the distance is that step's length.
///
/// MapKit's instruction describes what to do at the **end** of the step's line: "Take exit 15",
/// 2 312 m, means drive 2 312 m, then take the exit. (Recorded drives show it: the bend at the end of
/// each step's line matches that step's own instruction, never the next one's.)
struct RouteStep: Equatable, Sendable {
    var instruction: String
    var distanceMeters: CLLocationDistance
    /// The junction this instruction describes: the last point of the step's line. Nil from providers without geometry.
    var maneuverLatitude: Double?
    var maneuverLongitude: Double?
    /// Signed bend at that junction, from this step's road onto the next one's, degrees, positive to the right.
    var turnAngle: Double?

    init(
        instruction: String,
        distanceMeters: CLLocationDistance,
        at maneuver: CLLocationCoordinate2D? = nil,
        turnAngle: Double? = nil
    ) {
        self.instruction = instruction
        self.distanceMeters = distanceMeters
        self.maneuverLatitude = maneuver?.latitude
        self.maneuverLongitude = maneuver?.longitude
        self.turnAngle = turnAngle
    }

    var maneuver: CLLocationCoordinate2D? {
        guard let maneuverLatitude, let maneuverLongitude else { return nil }
        return CLLocationCoordinate2D(latitude: maneuverLatitude, longitude: maneuverLongitude)
    }
}

/// A maneuver shortly after the next one ("Then keep left"), shown as a small chip.
struct FollowingManeuver: Equatable, Sendable {
    var kind: ManeuverKind
    /// From the next maneuver to this one.
    var gapMeters: CLLocationDistance

    /// Closer than this, the second junction arrives right after the first: it is shown louder and
    /// stays up through the turn moment so it is never a surprise.
    static let closeGapMeters: CLLocationDistance = 60

    var isClose: Bool { gapMeters < Self.closeGapMeters }
}

/// The next maneuver to show, and how far it is. Not a button.
struct UpcomingManeuver: Equatable, Sendable {
    var distanceMeters: CLLocationDistance
    var instruction: String
    var kind: ManeuverKind
    /// Index into the route's steps. Identifies the junction across fixes.
    var stepIndex: Int
    var latitude: Double?
    var longitude: Double?
    var then: FollowingManeuver?

    init(
        distanceMeters: CLLocationDistance,
        instruction: String,
        kind: ManeuverKind? = nil,
        stepIndex: Int = 0,
        coordinate: CLLocationCoordinate2D? = nil,
        then: FollowingManeuver? = nil
    ) {
        self.distanceMeters = distanceMeters
        self.instruction = instruction
        self.kind = kind ?? ManeuverClassifier.kind(for: instruction, turnAngle: nil)
        self.stepIndex = stepIndex
        self.latitude = coordinate?.latitude
        self.longitude = coordinate?.longitude
        self.then = then
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// SF Symbol for Apple's maneuver sentence. Kept for the legacy notices; the card draws `ManeuverGlyph`.
enum ManeuverIcon {
    static func systemImage(for instruction: String) -> String {
        ManeuverClassifier.kind(for: instruction, turnAngle: nil).systemImage
    }
}

/// Where the vehicle sits on the planned route, and when to ask MapKit again.
/// Pure geometry — no MapKit, no SwiftData.
enum PlannedRouteProgress {
    /// Farther than this from the line counts as off route.
    static let offRouteMeters: CLLocationDistance = 75
    /// Consecutive off-route fixes before another reroute. The first miss of a departure
    /// does not wait for this many.
    static let offRouteFixes = 2
    /// A moving car aimed this far from the road ahead has missed the turn, even while
    /// it is still close to the junction.
    static let missedTurnDegrees: CLLocationDirection = 55
    static let missedTurnMinSpeed: CLLocationSpeed = 4
    /// MapKit directions are throttled. A further miss waits this long, not half a minute.
    static let rerouteInterval: TimeInterval = 8
    /// Quiet refresh while still on the road, so a longer drive from traffic can replace the countdown.
    static let trafficRefresh: TimeInterval = 180
    /// Inside this radius the trip has reached the destination and the route clears.
    static let arrivalMeters: CLLocationDistance = 50

    struct Measure: Equatable {
        /// Shortest distance from the vehicle to the route line.
        var offRouteMeters: CLLocationDistance
        /// Route length still ahead of the vehicle's projection.
        var remainingMeters: CLLocationDistance
        /// Direction of the nearest route segment, degrees clockwise from north.
        var segmentBearing: CLLocationDirection
    }

    /// Running distance at every vertex. `result[0] == 0`, `result.last` is the route length.
    static func cumulativeDistances(_ coordinates: [CLLocationCoordinate2D]) -> [CLLocationDistance] {
        guard !coordinates.isEmpty else { return [] }
        var result: [CLLocationDistance] = [0]
        result.reserveCapacity(coordinates.count)
        for index in 1..<coordinates.count {
            result.append(result[index - 1] + meters(coordinates[index - 1], coordinates[index]))
        }
        return result
    }

    /// Projects the vehicle onto the closest route segment.
    /// Returns nil when the route has fewer than two valid vertices or the vehicle is invalid.
    static func measure(
        vehicle: CLLocationCoordinate2D,
        along coordinates: [CLLocationCoordinate2D],
        cumulative: [CLLocationDistance]
    ) -> Measure? {
        guard CLLocationCoordinate2DIsValid(vehicle),
              coordinates.count >= 2,
              cumulative.count == coordinates.count,
              let total = cumulative.last
        else { return nil }

        var bestDistance = CLLocationDistance.greatestFiniteMagnitude
        var bestAlong: CLLocationDistance = 0
        var bestBearing: CLLocationDirection = 0
        let metresPerDegreeLat = 111_320.0
        let metresPerDegreeLon = metresPerDegreeLat * cos(vehicle.latitude * .pi / 180)

        func local(_ coordinate: CLLocationCoordinate2D) -> (x: Double, y: Double) {
            (
                (coordinate.longitude - vehicle.longitude) * metresPerDegreeLon,
                (coordinate.latitude - vehicle.latitude) * metresPerDegreeLat
            )
        }

        for index in 0..<(coordinates.count - 1) {
            let a = local(coordinates[index])
            let b = local(coordinates[index + 1])
            let dx = b.x - a.x
            let dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            let t: Double
            if lengthSquared < 1e-9 {
                t = 0
            } else {
                t = min(1, max(0, -(a.x * dx + a.y * dy) / lengthSquared))
            }
            let px = a.x + dx * t
            let py = a.y + dy * t
            let distance = (px * px + py * py).squareRoot()
            if distance < bestDistance {
                bestDistance = distance
                let segment = cumulative[index + 1] - cumulative[index]
                bestAlong = cumulative[index] + segment * t
                bestBearing = bearing(coordinates[index], coordinates[index + 1])
            }
        }

        guard bestDistance.isFinite else { return nil }
        return Measure(
            offRouteMeters: bestDistance,
            remainingMeters: max(0, total - bestAlong),
            segmentBearing: bestBearing
        )
    }

    /// The car has left the road it was meant to follow. One noisy fix is not enough;
    /// two in a row is the miss, whether that is distance or a wrong heading.
    static func confirmedMiss(offRouteStreak: Int) -> Bool {
        offRouteStreak >= offRouteFixes
    }

    /// True when a moving car is pointed away from the segment it is nearest to.
    static func missedTheTurn(
        course: CLLocationDirection,
        speed: CLLocationSpeed,
        routeBearing: CLLocationDirection
    ) -> Bool {
        guard speed >= missedTurnMinSpeed, course >= 0, routeBearing >= 0 else { return false }
        return angleDelta(course, routeBearing) >= missedTurnDegrees
    }

    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDirection {
        let metresPerDegreeLat = 111_320.0
        let metresPerDegreeLon = metresPerDegreeLat * cos(a.latitude * .pi / 180)
        let east = (b.longitude - a.longitude) * metresPerDegreeLon
        let north = (b.latitude - a.latitude) * metresPerDegreeLat
        guard hypot(east, north) > 0.5 else { return -1 }
        var degrees = atan2(east, north) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        return degrees
    }

    static func angleDelta(_ a: CLLocationDirection, _ b: CLLocationDirection) -> CLLocationDirection {
        let raw = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(raw, 360 - raw)
    }

    /// MapKit's travel time scaled by the share of the route still ahead.
    static func remainingTravelTime(
        remainingMeters: CLLocationDistance,
        routeMeters: CLLocationDistance,
        expectedTravelTime: TimeInterval
    ) -> TimeInterval {
        guard routeMeters > 0, expectedTravelTime > 0, remainingMeters > 0 else { return 0 }
        let fraction = min(1, remainingMeters / routeMeters)
        return expectedTravelTime * fraction
    }

    static func shouldReroute(
        offRouteStreak: Int,
        lastRequestAt: Date?,
        now: Date
    ) -> Bool {
        guard offRouteStreak >= offRouteFixes else { return false }
        return canRequest(lastRequestAt: lastRequestAt, now: now)
    }

    /// The next spoken step, and the distance until it starts.
    /// The step the car is on describes the road it is already on, so the banner names the one after it.
    /// The last step names itself. Empty Apple text is skipped. Distance is rounded to 10 m.
    static func upcomingManeuver(traveledMeters: CLLocationDistance, steps: [RouteStep]) -> UpcomingManeuver? {
        guard !steps.isEmpty else { return nil }
        // Each instruction happens where its step ends.
        var ends: [CLLocationDistance] = []
        ends.reserveCapacity(steps.count)
        var cursor: CLLocationDistance = 0
        for step in steps {
            cursor += max(0, step.distanceMeters)
            ends.append(cursor)
        }
        let traveled = min(max(0, traveledMeters), cursor)
        func spoken(_ index: Int) -> Bool {
            !steps[index].instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        // The first spoken junction not yet reached; past the last one, the last spoken step (arrival).
        guard let chosen = steps.indices.first(where: { spoken($0) && ends[$0] >= traveled })
            ?? steps.indices.last(where: spoken)
        else { return nil }
        let text = steps[chosen].instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let distance = max(0, ends[chosen] - traveled)
        return maneuver(chosen: chosen, distance: distance, text: text, steps: steps) { ends[$0] }
    }

    /// Shared tail: classify the chosen step and attach a close follow-up.
    private static func maneuver(
        chosen: Int,
        distance: CLLocationDistance,
        text: String,
        steps: [RouteStep],
        position: (Int) -> CLLocationDistance
    ) -> UpcomingManeuver {
        var then: FollowingManeuver?
        if let after = steps.indices.dropFirst(chosen + 1).first(where: {
            !steps[$0].instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            let gap = position(after) - position(chosen)
            if gap <= followingManeuverWindow {
                then = FollowingManeuver(
                    kind: ManeuverClassifier.kind(
                        for: steps[after].instruction,
                        turnAngle: steps[after].turnAngle,
                        isLast: after == steps.count - 1
                    ),
                    gapMeters: (gap / 10).rounded() * 10
                )
            }
        }
        return UpcomingManeuver(
            distanceMeters: (distance / 10).rounded() * 10,
            instruction: text,
            kind: ManeuverClassifier.kind(for: text, turnAngle: steps[chosen].turnAngle, isLast: chosen == steps.count - 1),
            stepIndex: chosen,
            coordinate: steps[chosen].maneuver,
            then: then
        )
    }

    /// Anchored form: the car's place and every junction are on the same line, and the junction
    /// ahead is the first spoken one after `passed` (the last junction the car has confirmed leaving,
    /// -1 before the first). A fix that cuts a corner cannot skip ahead: only `passed` moves the card on.
    static func upcomingManeuver(
        along: CLLocationDistance,
        anchors: [RouteStepAnchors.Anchor],
        passed: Int,
        steps: [RouteStep]
    ) -> UpcomingManeuver? {
        guard !steps.isEmpty, anchors.count == steps.count else { return nil }
        guard let chosen = steps.indices.dropFirst(max(-1, passed) + 1).first(where: {
            !steps[$0].instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { return nil }
        let text = steps[chosen].instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let distance = max(0, anchors[chosen].along - along)
        return maneuver(chosen: chosen, distance: distance, text: text, steps: steps) { anchors[$0].along }
    }

    /// A second maneuver this close after the next one is announced with it.
    static let followingManeuverWindow: CLLocationDistance = 150

    static func canRequest(lastRequestAt: Date?, now: Date, interval: TimeInterval = rerouteInterval) -> Bool {
        guard let lastRequestAt else { return true }
        return now.timeIntervalSince(lastRequestAt) >= interval
    }

    static func hasArrived(
        vehicle: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D
    ) -> Bool {
        guard CLLocationCoordinate2DIsValid(vehicle), CLLocationCoordinate2DIsValid(destination) else {
            return false
        }
        return meters(vehicle, destination) <= arrivalMeters
    }

    static func meters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}

/// Destination entry while recording. Saved places and search stay available at any speed.
/// Typing is optional; the trip does not ask for it.
enum DestinationEntryPolicy {
    static let maxQueryLength = 120

    static func allowsSearch(speedMps _: Double, isPaused _: Bool) -> Bool {
        true
    }

    static func sanitizedQuery(_ raw: String) -> String {
        String(raw.prefix(maxQueryLength))
    }
}
