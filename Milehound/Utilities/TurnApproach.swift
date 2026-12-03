import CoreLocation
import Foundation

/// What the route card shows for the next junction, and the one-shot beats around it.
///
/// Cruise → prepare (500 m) → expanded (100 m in town, more at speed) → turn moment → settling → cruise.
/// The expanded card fills in ten slices; the turn moment fires once per junction, just before it.
struct TurnApproachState: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case cruise
        case prepare
        case expanded
        case turnMoment
        case settling
    }

    var phase: Phase = .cruise
    /// 0…10. Only grows while the same junction is expanded.
    var slices: Int = 0
    /// Fixed for a junction once it expands, so a speed change does not resize the slices.
    var expandDistance: CLLocationDistance = TurnApproach.minExpandDistance
    /// The kind the turn moment draws. Kept after the junction changes, until the moment ends.
    var momentKind: ManeuverKind?
    /// Bumps each time a junction expands: one haptic, one VoiceOver line.
    var expansionToken = 0
    /// Bumps each time the turn moment starts.
    var momentToken = 0
    /// Last fix: distance to the junction (10 m steps) and speed, for the smooth countdown.
    var fixDistance: CLLocationDistance = 0
    var fixSpeed: CLLocationSpeed = 0
    var fixAt: Date?

    /// Card is the large plate (expanded, the moment, and its way back).
    var isExpanded: Bool {
        phase == .expanded || phase == .turnMoment
    }

    /// Distance between fixes, moved on by speed. Never more than 1.5 s ahead of the last fix,
    /// never below the next 10 m step the store would publish.
    func estimatedDistance(at now: Date) -> CLLocationDistance {
        guard let fixAt, fixSpeed > 0.5 else { return fixDistance }
        let elapsed = min(max(0, now.timeIntervalSince(fixAt)), TurnApproach.maxExtrapolation)
        return max(0, max(fixDistance - 10, fixDistance - fixSpeed * elapsed))
    }
}

enum TurnApproach {
    static let prepareDistance: CLLocationDistance = 500
    static let prepareExitDistance: CLLocationDistance = 540
    static let minExpandDistance: CLLocationDistance = 100
    static let maxExpandDistance: CLLocationDistance = 400
    /// At speed the card expands this many seconds before the junction.
    static let expandLeadSeconds: TimeInterval = 8
    static let expandExitMargin: CLLocationDistance = 20
    static let sliceCount = 10
    static let momentDistance: CLLocationDistance = 10
    static let momentLeadSeconds: TimeInterval = 1.5
    static let momentDuration: TimeInterval = 1.2
    static let settleDuration: TimeInterval = 0.5
    static let maxExtrapolation: TimeInterval = 1.5

    /// 100 m in town; at 120 km/h about 270 m, so a motorway exit is not squeezed into three seconds.
    static func expandDistance(speed: CLLocationSpeed) -> CLLocationDistance {
        let ahead = max(0, speed) * expandLeadSeconds
        return min(maxExpandDistance, max(minExpandDistance, ahead))
    }

    /// 0 at the expand distance, 10 at the junction.
    static func slices(distance: CLLocationDistance, expandDistance: CLLocationDistance) -> Int {
        guard expandDistance > 0 else { return sliceCount }
        let slice = expandDistance / Double(sliceCount)
        let left = Int((max(0, distance) / slice).rounded(.up))
        return min(sliceCount, max(0, sliceCount - left))
    }

    struct JunctionKey: Equatable, Sendable {
        var route: Int
        var step: Int
    }

    /// Pure state machine. `PlannedRouteStore` feeds it every fix and wakes it for the timed beats.
    struct Tracker: Sendable {
        private(set) var state = TurnApproachState()
        private var key: JunctionKey?
        private var completed: JunctionKey?
        /// The junction last seen while still ahead of its moment. A junction first met already at its
        /// moment (a fresh route or a reroute that starts on top of it) never gets "Now": the driver did
        /// not watch it approach, and the turn may already be under way.
        private var approached: JunctionKey?
        private var momentStartedAt: Date?
        private var settlingStartedAt: Date?
        private var last: (maneuver: UpcomingManeuver?, key: JunctionKey?, speed: CLLocationSpeed, blocked: Bool)?

        /// When `tick` should run next, if a timed beat is pending.
        var nextDeadline: Date? {
            switch state.phase {
            case .turnMoment: return momentStartedAt?.addingTimeInterval(TurnApproach.momentDuration)
            case .settling: return settlingStartedAt?.addingTimeInterval(TurnApproach.settleDuration)
            default: return nil
            }
        }

        mutating func reset() {
            self = Tracker()
        }

        /// One fix. `blocked` is a missed turn or a reroute: the card empties and no moment fires.
        mutating func update(
            maneuver: UpcomingManeuver?,
            routeKey: Int,
            speed: CLLocationSpeed,
            blocked: Bool,
            now: Date
        ) {
            let junction = maneuver.map { JunctionKey(route: routeKey, step: $0.stepIndex) }
            let cleanSpeed = speed.isFinite ? max(0, speed) : 0
            last = (maneuver, junction, cleanSpeed, blocked)
            if let maneuver {
                state.fixDistance = maneuver.distanceMeters
                state.fixSpeed = cleanSpeed
                state.fixAt = now
            }
            // The moment and its settle run on their own clock.
            if state.phase == .turnMoment || state.phase == .settling {
                key = junction
                return
            }
            guard let maneuver, let junction, !blocked else {
                key = junction
                toCruise()
                return
            }
            if junction != key {
                let passedWithoutMoment = state.phase == .expanded && key != nil
                key = junction
                state.slices = 0
                if passedWithoutMoment {
                    // GPS lag: the car went through before the moment fired. "Turn now" after the
                    // turn would mislead, so the card only settles.
                    completed = nil
                    beginSettling(now: now)
                    return
                }
                state.phase = .cruise
            }
            evaluate(maneuver, junction: junction, speed: cleanSpeed, now: now)
        }

        /// Timed beats: the moment holds for 1.2 s, the card settles for 0.5 s. Returns true on a change.
        @discardableResult
        mutating func tick(now: Date) -> Bool {
            switch state.phase {
            case .turnMoment:
                guard let start = momentStartedAt, now.timeIntervalSince(start) >= TurnApproach.momentDuration - 0.001 else {
                    return false
                }
                beginSettling(now: now)
                return true
            case .settling:
                guard let start = settlingStartedAt, now.timeIntervalSince(start) >= TurnApproach.settleDuration - 0.001 else {
                    return false
                }
                settlingStartedAt = nil
                state.momentKind = nil
                state.slices = 0
                state.phase = .cruise
                if let last, let maneuver = last.maneuver, let junction = last.key, !last.blocked {
                    key = junction
                    evaluate(maneuver, junction: junction, speed: last.speed, now: now)
                }
                return true
            default:
                return false
            }
        }

        private mutating func beginSettling(now: Date) {
            momentStartedAt = nil
            settlingStartedAt = now
            state.phase = .settling
        }

        private mutating func toCruise() {
            state.phase = .cruise
            state.slices = 0
        }

        private mutating func evaluate(
            _ maneuver: UpcomingManeuver,
            junction: JunctionKey,
            speed: CLLocationSpeed,
            now: Date
        ) {
            // A junction already turned through, or one with nothing to do, stays quiet.
            if junction == completed || maneuver.kind == .straight {
                toCruise()
                return
            }
            let distance = maneuver.distanceMeters
            let secondsLeft = speed > 2 ? distance / speed : .infinity
            let due = distance <= TurnApproach.momentDistance || secondsLeft <= TurnApproach.momentLeadSeconds
            if !due {
                approached = junction
            }

            switch state.phase {
            case .cruise:
                if distance <= TurnApproach.prepareDistance { state.phase = .prepare }
            case .prepare:
                if distance >= TurnApproach.prepareExitDistance { state.phase = .cruise }
            case .expanded:
                if distance >= state.expandDistance + TurnApproach.expandExitMargin {
                    state.phase = .prepare
                    state.slices = 0
                }
            case .turnMoment, .settling:
                return
            }

            if state.phase != .expanded {
                let candidate = TurnApproach.expandDistance(speed: speed)
                if distance <= candidate {
                    state.phase = .expanded
                    state.expandDistance = candidate
                    state.slices = 0
                    state.expansionToken &+= 1
                }
            }

            guard state.phase == .expanded else { return }
            state.slices = max(state.slices, TurnApproach.slices(distance: distance, expandDistance: state.expandDistance))

            guard due, maneuver.kind.hasTurnMoment else { return }
            guard approached == junction else {
                // Full card, no moment.
                state.slices = TurnApproach.sliceCount
                return
            }
            completed = junction
            state.slices = TurnApproach.sliceCount
            state.momentKind = maneuver.kind
            state.momentToken &+= 1
            state.phase = .turnMoment
            momentStartedAt = now
        }
    }
}
