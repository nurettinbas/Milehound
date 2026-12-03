import CoreLocation
import Foundation

/// Places the car on the planned route the way a driver would: just ahead of where it was, on a
/// stretch heading the same way.
///
/// The old nearest-segment search scanned the whole line. Where the route passes near itself — out
/// and back on a divided road, parallel streets, an overpass — a fix pulled a few metres sideways
/// landed on another part of the route. The card then showed that part's turn (often the opposite
/// one) and the heading check called a missed turn.
struct RouteMatcher: Equatable {
    struct Match: Equatable {
        /// Metres along the route line where the car sits.
        var along: CLLocationDistance
        var segment: Int
        var measure: PlannedRouteProgress.Measure
    }

    /// The search window starts this far behind the last position (GPS jitter, a car stopped at lights).
    static let behindMeters: CLLocationDistance = 40
    /// …and reaches at least this far ahead; farther at speed or after a gap between fixes.
    static let minAheadMeters: CLLocationDistance = 200
    /// Position can slip back at most this much per fix.
    static let backtrackMeters: CLLocationDistance = 20
    /// A segment pointing this far from the car's heading is the other direction of travel.
    static let oppositeDegrees: CLLocationDirection = 100
    /// Below this speed Core Location's course is not trusted.
    static let headingMinSpeed: CLLocationSpeed = 2
    /// After this many fixes with nothing near in the window, search the whole route again.
    static let reacquireAfterFixes = 3

    private(set) var lastAlong: CLLocationDistance?
    private var lastFixAt: Date?
    private var lostFixes = 0

    mutating func reset() {
        self = RouteMatcher()
    }

    mutating func match(
        vehicle: CLLocationCoordinate2D,
        course: CLLocationDirection,
        speed: CLLocationSpeed,
        now: Date,
        coordinates: [CLLocationCoordinate2D],
        cumulative: [CLLocationDistance]
    ) -> Match? {
        guard CLLocationCoordinate2DIsValid(vehicle),
              coordinates.count >= 2,
              cumulative.count == coordinates.count
        else { return nil }
        let heading = (speed >= Self.headingMinSpeed && course >= 0) ? course : nil
        let elapsed = lastFixAt.map { max(1, now.timeIntervalSince($0)) } ?? 1
        lastFixAt = now

        let lastSegment = coordinates.count - 2
        var result: Match?
        if let lastAlong, lostFixes < Self.reacquireAfterFixes {
            let ahead = max(Self.minAheadMeters, max(0, speed) * elapsed * 3)
            let low = Self.segment(containing: lastAlong - Self.behindMeters, cumulative: cumulative)
            let high = Self.segment(containing: lastAlong + ahead, cumulative: cumulative)
            result = Self.best(vehicle: vehicle, heading: heading, range: low...high,
                               coordinates: coordinates, cumulative: cumulative)
            if var found = result {
                if found.along < lastAlong - Self.backtrackMeters {
                    found.along = lastAlong - Self.backtrackMeters
                    found.measure.remainingMeters = max(0, (cumulative.last ?? 0) - found.along)
                }
                result = found
            }
            if (result?.measure.offRouteMeters ?? .infinity) > PlannedRouteProgress.offRouteMeters {
                // Nothing near in the window: a GPS gap or a tunnel may have carried the car on.
                // Take the whole line only if it really has the car on it, heading the same way.
                let wide = Self.best(vehicle: vehicle, heading: heading, range: 0...lastSegment,
                                     coordinates: coordinates, cumulative: cumulative)
                if let wide, wide.measure.offRouteMeters <= PlannedRouteProgress.offRouteMeters,
                   heading == nil || wide.measure.segmentBearing < 0
                       || PlannedRouteProgress.angleDelta(heading!, wide.measure.segmentBearing) <= Self.oppositeDegrees {
                    result = wide
                    lostFixes = 0
                } else {
                    lostFixes += 1
                }
            } else {
                lostFixes = 0
            }
        } else {
            // First fix, a new route, or the car has been away: the whole line, still by heading.
            result = Self.best(vehicle: vehicle, heading: heading, range: 0...lastSegment,
                               coordinates: coordinates, cumulative: cumulative)
            if (result?.measure.offRouteMeters ?? .infinity) <= PlannedRouteProgress.offRouteMeters {
                lostFixes = 0
            }
        }
        if let result {
            lastAlong = result.along
        }
        return result
    }

    /// Index of the segment that covers `along`, clamped to the line.
    static func segment(containing along: CLLocationDistance, cumulative: [CLLocationDistance]) -> Int {
        let last = cumulative.count - 2
        guard last >= 0 else { return 0 }
        var low = 0
        var high = last
        while low < high {
            let mid = (low + high + 1) / 2
            if cumulative[mid] <= along { low = mid } else { high = mid - 1 }
        }
        return min(max(0, low), last)
    }

    /// Closest segment in `range`. Segments heading against the car are skipped while any other
    /// candidate exists; with none left, the closest one is returned so the store can call the miss.
    static func best(
        vehicle: CLLocationCoordinate2D,
        heading: CLLocationDirection?,
        range: ClosedRange<Int>,
        coordinates: [CLLocationCoordinate2D],
        cumulative: [CLLocationDistance]
    ) -> Match? {
        let metresPerDegreeLat = 111_320.0
        let metresPerDegreeLon = metresPerDegreeLat * cos(vehicle.latitude * .pi / 180)
        func local(_ c: CLLocationCoordinate2D) -> (x: Double, y: Double) {
            ((c.longitude - vehicle.longitude) * metresPerDegreeLon, (c.latitude - vehicle.latitude) * metresPerDegreeLat)
        }
        var aligned: (score: Double, match: Match)?
        var any: (score: Double, match: Match)?
        let total = cumulative.last ?? 0
        for index in range {
            let a = local(coordinates[index])
            let b = local(coordinates[index + 1])
            let dx = b.x - a.x
            let dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            let t = lengthSquared < 1e-9 ? 0 : min(1, max(0, -(a.x * dx + a.y * dy) / lengthSquared))
            let px = a.x + dx * t
            let py = a.y + dy * t
            let distance = (px * px + py * py).squareRoot()
            var bearing = atan2(dx, dy) * 180 / .pi
            if bearing < 0 { bearing += 360 }
            if lengthSquared < 0.25 { bearing = -1 }
            let along = cumulative[index] + (cumulative[index + 1] - cumulative[index]) * t
            let match = Match(
                along: along,
                segment: index,
                measure: PlannedRouteProgress.Measure(
                    offRouteMeters: distance,
                    remainingMeters: max(0, total - along),
                    segmentBearing: bearing
                )
            )
            if any == nil || distance < any!.score {
                any = (distance, match)
            }
            guard let heading else {
                continue
            }
            if bearing >= 0, PlannedRouteProgress.angleDelta(heading, bearing) > oppositeDegrees {
                continue
            }
            // Among same-direction candidates a small heading term breaks ties between parallel lanes.
            let score = distance + (bearing >= 0 ? PlannedRouteProgress.angleDelta(heading, bearing) * 0.05 : 0)
            if aligned == nil || score < aligned!.score {
                aligned = (score, match)
            }
        }
        return (heading == nil ? any : (aligned ?? any))?.match
    }
}

/// Junctions pinned onto the same line the car is matched on, and the rule for leaving one behind.
enum RouteStepAnchors {
    /// The car has left a junction behind once it is this far past it, heading onto the new road.
    static let passMeters: CLLocationDistance = 15
    /// Without a trusted heading it must be farther past.
    static let passMetersWithoutHeading: CLLocationDistance = 30
    /// Heading within this of the road after the junction counts as having turned.
    static let passDegrees: CLLocationDirection = 45
    /// A road that keeps bending after the junction: this far past, it is behind regardless.
    static let passMetersRegardless: CLLocationDistance = 80
    /// Direction of the road after a junction is read over this length.
    static let outgoingSampleMeters: CLLocationDistance = 20

    struct Anchor: Equatable {
        /// Metres along the line.
        var along: CLLocationDistance
        /// Road direction just after the junction, degrees clockwise from north; -1 when unknown.
        var outgoingBearing: CLLocationDirection
    }

    /// One anchor per step: where its instruction happens (the end of its line), increasing along the
    /// line. Each junction is projected forward from the previous anchor, inside the stretch the step's
    /// own length puts it in, so a route that passes the same corner twice pins each visit to its place.
    static func anchors(
        steps: [RouteStep],
        coordinates: [CLLocationCoordinate2D],
        cumulative: [CLLocationDistance],
        routeMeters: CLLocationDistance
    ) -> [Anchor] {
        guard !steps.isEmpty, coordinates.count >= 2, cumulative.count == coordinates.count,
              let total = cumulative.last, total > 0,
              steps.contains(where: { $0.maneuver != nil })
        else { return [] }
        let scale = routeMeters > 0 ? total / routeMeters : 1
        var result: [Anchor] = []
        var previous: CLLocationDistance = 0
        for (index, step) in steps.enumerated() {
            let expected = previous + max(0, step.distanceMeters) * scale
            var along = expected
            if index == steps.count - 1 {
                along = total
            } else if let junction = step.maneuver {
                let window = max(150, max(0, step.distanceMeters) * scale * 0.5)
                let low = RouteMatcher.segment(containing: previous, cumulative: cumulative)
                let high = RouteMatcher.segment(containing: expected + window, cumulative: cumulative)
                let match = RouteMatcher.best(vehicle: junction, heading: nil, range: low...max(low, high),
                                              coordinates: coordinates, cumulative: cumulative)
                along = match?.along ?? expected
            }
            along = min(total, max(previous, along))
            result.append(Anchor(along: along, outgoingBearing: bearing(after: along, coordinates: coordinates, cumulative: cumulative)))
            previous = along
        }
        return result
    }

    static func point(at along: CLLocationDistance, coordinates: [CLLocationCoordinate2D], cumulative: [CLLocationDistance]) -> CLLocationCoordinate2D {
        let index = RouteMatcher.segment(containing: along, cumulative: cumulative)
        let span = cumulative[index + 1] - cumulative[index]
        let t = span > 0 ? min(1, max(0, (along - cumulative[index]) / span)) : 0
        let a = coordinates[index]
        let b = coordinates[index + 1]
        return CLLocationCoordinate2D(
            latitude: a.latitude + (b.latitude - a.latitude) * t,
            longitude: a.longitude + (b.longitude - a.longitude) * t
        )
    }

    static func bearing(after along: CLLocationDistance, coordinates: [CLLocationCoordinate2D], cumulative: [CLLocationDistance]) -> CLLocationDirection {
        let total = cumulative.last ?? 0
        let end = min(total, along + outgoingSampleMeters)
        guard end - along > 2 else { return -1 }
        return PlannedRouteProgress.bearing(
            point(at: along, coordinates: coordinates, cumulative: cumulative),
            point(at: end, coordinates: coordinates, cumulative: cumulative)
        )
    }

    /// True once the car is past `anchor` and, when its heading is trusted, pointed down the new road.
    static func hasPassed(
        _ anchor: Anchor,
        along: CLLocationDistance,
        course: CLLocationDirection,
        speed: CLLocationSpeed
    ) -> Bool {
        let beyond = along - anchor.along
        if beyond >= passMetersRegardless { return true }
        let trusted = speed >= RouteMatcher.headingMinSpeed && course >= 0 && anchor.outgoingBearing >= 0
        guard trusted else { return beyond >= passMetersWithoutHeading }
        return beyond >= passMeters && PlannedRouteProgress.angleDelta(course, anchor.outgoingBearing) <= passDegrees
    }
}
