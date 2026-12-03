import CoreLocation
import Foundation

enum ManeuverSide: String, Equatable, Sendable {
    case left
    case right

    var mirrored: ManeuverSide { self == .left ? .right : .left }
}

enum ManeuverSharpness: Equatable, Sendable {
    case slight
    case normal
    case sharp
}

/// What the driver does at the next maneuver. Drawn by `ManeuverGlyph`, named by `ManeuverKind.actionTitle`.
///
/// `keep` is a fork: the road splits and the car stays on one arm without turning.
/// It is not a turn, so it never draws a corner.
enum ManeuverKind: Equatable, Sendable {
    case turn(ManeuverSide, ManeuverSharpness)
    case keep(ManeuverSide)
    case exit(ManeuverSide)
    case merge(ManeuverSide?)
    case roundabout(exit: Int?)
    case uTurn(ManeuverSide)
    case straight
    case arrive

    var side: ManeuverSide? {
        switch self {
        case let .turn(side, _), let .keep(side), let .exit(side), let .uTurn(side): return side
        case let .merge(side): return side
        case .roundabout, .straight, .arrive: return nil
        }
    }

    /// No moment at the junction for these. Arrival has its own end; straight has nothing to do.
    var hasTurnMoment: Bool {
        switch self {
        case .arrive, .straight: return false
        default: return true
        }
    }

    /// Short verb for the big line of the approach card: "Keep right", "Turn left", "2nd exit".
    var actionTitle: String {
        switch self {
        case let .turn(side, sharpness):
            switch sharpness {
            case .slight: return L10n.string("recording.live_map.maneuver.slight_\(side.rawValue)")
            case .normal: return L10n.string("recording.live_map.maneuver.turn_\(side.rawValue)")
            case .sharp: return L10n.string("recording.live_map.maneuver.sharp_\(side.rawValue)")
            }
        case let .keep(side):
            return L10n.string("recording.live_map.maneuver.keep_\(side.rawValue)")
        case let .exit(side):
            return L10n.string("recording.live_map.maneuver.exit_\(side.rawValue)")
        case .merge:
            return L10n.string("recording.live_map.maneuver.merge")
        case let .roundabout(exit):
            guard let exit else { return L10n.string("recording.live_map.maneuver.roundabout") }
            return String(format: L10n.string("recording.live_map.maneuver.roundabout_exit"), exit)
        case let .uTurn(side):
            return L10n.string("recording.live_map.maneuver.uturn_\(side.rawValue)")
        case .straight:
            return L10n.string("recording.live_map.maneuver.straight")
        case .arrive:
            return L10n.string("recording.live_map.maneuver.arrive")
        }
    }

    /// SF Symbol fallback for places that cannot host the drawn glyph (legacy notices).
    var systemImage: String {
        switch self {
        case let .turn(side, sharpness):
            if sharpness == .slight { return side == .left ? "arrow.up.left" : "arrow.up.right" }
            return side == .left ? "arrow.turn.up.left" : "arrow.turn.up.right"
        case let .keep(side), let .exit(side):
            return side == .left ? "arrow.up.left" : "arrow.up.right"
        case .merge:
            return "arrow.triangle.merge"
        case .roundabout:
            return "arrow.triangle.turn.up.right.circle"
        case let .uTurn(side):
            return side == .left ? "arrow.uturn.left" : "arrow.uturn.right"
        case .straight:
            return "arrow.up"
        case .arrive:
            return "flag.checkered"
        }
    }
}

/// Reads Apple's localized step sentence, then checks it against the road's real angle.
///
/// Apple's Turkish text says "Sağdan devam edin" / "Sağda kalın" at a fork; the old matcher only
/// knew "sağa" and drew a straight arrow there. The angle settles what the words leave open.
enum ManeuverClassifier {
    /// Below this the road barely bends: a fork arm, not a corner.
    static let keepCeiling: Double = 25
    /// Text says turn but the road bends less than this: it is a fork.
    static let turnIsKeepBelow: Double = 20
    /// Text says keep but the road bends more than this: it is a slight turn.
    static let keepIsTurnAbove: Double = 60
    static let slightCeiling: Double = 60
    static let normalCeiling: Double = 135

    /// - Parameters:
    ///   - turnAngle: signed degrees, positive to the right, from the incoming to the outgoing road. Nil when unknown.
    ///   - isLast: the final step of the route.
    static func kind(for instruction: String, turnAngle: Double?, isLast: Bool = false) -> ManeuverKind {
        let text = folded(instruction)
        let words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let wordSet = Set(words)
        let textSide = side(in: words)
        let angleSide: ManeuverSide? = turnAngle.flatMap { abs($0) >= 8 ? ($0 > 0 ? .right : .left) : nil }
        let anySide = textSide ?? angleSide

        if isUTurn(text, words: wordSet) {
            return .uTurn(textSide ?? angleSide ?? .left)
        }
        if isRoundabout(text, words: wordSet) {
            return .roundabout(exit: exitNumber(text: text, words: words))
        }
        if isArrival(text, words: wordSet) || (isLast && textSide == nil && !hasVerb(wordSet)) {
            return .arrive
        }
        // "Take exit 24B to merge onto US-101": the driver takes the exit; the merge comes later.
        if isExit(text, words: wordSet) {
            // Apple names a left exit ("…on the left"). Without a side word the exit is on the
            // traffic side: a ramp leaving a road that bends the other way can measure as the
            // opposite side, so the angle is not used here.
            return .exit(textSide ?? exitSideByTraffic)
        }

        if wordSet.contains("merge") || words.contains(where: { $0.hasPrefix("katil") }) {
            return .merge(anySide)
        }
        let textSharpness = sharpness(in: wordSet)
        // "Turn right and continue on…" is a turn; "devam" / "keep" alone is a fork arm.
        let saysKeep = isKeep(words: wordSet) && !hasVerb(wordSet)

        // A fork needs the words to name the arm; "Continue onto…" on a bent road is a turn by its angle.
        var kind: ManeuverKind
        if saysKeep, let side = textSide {
            kind = .keep(side)
        } else if let textSide {
            kind = .turn(textSide, textSharpness ?? angleSharpness(turnAngle) ?? .normal)
        } else if let angle = turnAngle, abs(angle) >= keepCeiling, let angleSide {
            kind = .turn(angleSide, angleSharpness(angle) ?? .normal)
        } else {
            return .straight
        }

        // The road's real bend wins over a misleading verb.
        guard let angle = turnAngle else { return kind }
        if case let .turn(side, _) = kind, abs(angle) < turnIsKeepBelow, textSharpness != .sharp {
            kind = .keep(side)
        } else if case let .keep(side) = kind, abs(angle) > keepIsTurnAbove {
            kind = .turn(side, .slight)
        }
        return kind
    }

    /// Exits leave on the traffic side unless the sentence says otherwise.
    static var exitSideByTraffic: ManeuverSide {
        ManeuverGlyph.drivesOnLeft(Locale.current) ? .left : .right
    }

    static func angleSharpness(_ angle: Double?) -> ManeuverSharpness? {
        guard let angle else { return nil }
        let magnitude = abs(angle)
        if magnitude < slightCeiling { return .slight }
        if magnitude <= normalCeiling { return .normal }
        return .sharp
    }

    // MARK: Text

    static func folded(_ instruction: String) -> String {
        instruction
            .lowercased(with: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
            .replacingOccurrences(of: "ğ", with: "g")
            .replacingOccurrences(of: "ü", with: "u")
            .replacingOccurrences(of: "ş", with: "s")
            .replacingOccurrences(of: "ö", with: "o")
            .replacingOccurrences(of: "ç", with: "c")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Turkish case endings on sağ / sol: sağa, sağda, sağdan, sağdaki, sağındaki…
    private static let rightWords: Set<String> = [
        "right", "rechts", "droite", "derecha", "destra",
        "sag", "saga", "sagda", "sagdan", "sagdaki", "sagi", "sagina", "saginda", "sagindan", "sagindaki",
    ]
    private static let leftWords: Set<String> = [
        "left", "links", "gauche", "izquierda", "sinistra",
        "sol", "sola", "solda", "soldan", "soldaki", "solu", "soluna", "solunda", "solundan", "solundaki",
    ]

    /// The side word that belongs to the verb. "Sağdaki şeritten sola dönün" names a lane with "sağ"
    /// and the turn with "sola": the word closest to a verb wins, the earlier one on a tie, so
    /// "Turn right, then keep left" still describes the first move. Without a verb, the first side word.
    static func side(in words: [String]) -> ManeuverSide? {
        let sides: [(index: Int, side: ManeuverSide)] = words.enumerated().compactMap { index, word in
            if rightWords.contains(word) { return (index, .right) }
            if leftWords.contains(word) { return (index, .left) }
            return nil
        }
        guard let first = sides.first else { return nil }
        let verbs = words.indices.filter { isVerbWord(words[$0]) }
        guard !verbs.isEmpty else { return first.side }
        var best = first
        var bestGap = Int.max
        for candidate in sides {
            let gap = verbs.map { abs($0 - candidate.index) }.min() ?? Int.max
            if gap < bestGap {
                best = candidate
                bestGap = gap
            }
        }
        return best.side
    }

    private static let verbWords: Set<String> = [
        "turn", "keep", "bear", "stay", "exit", "take", "merge", "continue", "make", "head",
    ]
    private static let verbPrefixes = ["don", "sap", "devam", "kal", "cik", "katil", "gir", "ilerle", "surun"]

    private static func isVerbWord(_ word: String) -> Bool {
        verbWords.contains(word) || verbPrefixes.contains { word.hasPrefix($0) }
    }

    private static func isUTurn(_ text: String, words: Set<String>) -> Bool {
        text.contains("u-turn") || text.contains("u turn") || words.contains("uturn")
            || text.contains("u donus") || text.contains("u don") || text.contains("geri don")
    }

    private static func isRoundabout(_ text: String, words: Set<String>) -> Bool {
        if words.contains("roundabout") || words.contains("rotary") || text.contains("traffic circle") {
            return true
        }
        // "Kavşak" alone is any junction ("Kavşakta sağa dönün"); a roundabout is "döner/dönel kavşak",
        // or a kavşak exit counted by number.
        if text.contains("doner kavsak") || text.contains("donel kavsak") || words.contains("gobek") {
            return true
        }
        let mentionsJunction = words.contains { $0.hasPrefix("kavsak") }
        let countsExit = words.contains { $0.hasPrefix("cikis") }
        return mentionsJunction && countsExit && exitNumber(text: text, words: Array(words)) != nil
    }

    private static func isArrival(_ text: String, words: Set<String>) -> Bool {
        text.contains("arrive") || text.contains("destination")
            || words.contains { $0.hasPrefix("varis") || $0.hasPrefix("hedef") || $0.hasPrefix("vardi") }
    }

    private static func isExit(_ text: String, words: Set<String>) -> Bool {
        words.contains("exit") || words.contains("ramp") || text.contains("off-ramp")
            || words.contains { $0.hasPrefix("cikis") || $0.hasPrefix("rampa") }
    }

    /// Stay on an arm of a split: keep / stay / fork, or Turkish "devam" / "kalın" with a side.
    private static func isKeep(words: Set<String>) -> Bool {
        words.contains("keep") || words.contains("stay") || words.contains("fork") || words.contains("continue")
            || words.contains { $0.hasPrefix("devam") || $0.hasPrefix("kalin") || $0.hasPrefix("kalarak") || $0.hasPrefix("catal") || $0.hasPrefix("ayrim") }
    }

    private static func hasVerb(_ words: Set<String>) -> Bool {
        words.contains("turn") || words.contains { $0.hasPrefix("don") || $0.hasPrefix("sap") }
    }

    private static func sharpness(in words: Set<String>) -> ManeuverSharpness? {
        if words.contains("slight") || words.contains("slightly") || words.contains("bear") || words.contains("hafif") || words.contains("hafifce") {
            return .slight
        }
        if words.contains("sharp") || words.contains("keskin") || words.contains("sert") {
            return .sharp
        }
        return nil
    }

    private static let ordinalWords: [String: Int] = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6,
        "birinci": 1, "ilk": 1, "ikinci": 2, "ucuncu": 3, "dorduncu": 4, "besinci": 5, "altinci": 6,
    ]

    /// "2." / "2nd" / "second" / "ikinci". Only small numbers count; "exit 12" on a motorway is a sign, not an order.
    static func exitNumber(text: String, words: [String]) -> Int? {
        for word in words {
            if let value = ordinalWords[word] { return value }
            let digits = word.prefix { $0.isNumber }
            guard !digits.isEmpty, let value = Int(digits), (1...8).contains(value) else { continue }
            let suffix = word.dropFirst(digits.count)
            if ["st", "nd", "rd", "th"].contains(String(suffix)) { return value }
            if suffix.isEmpty, text.contains("\(value).") { return value }
        }
        return nil
    }
}

/// Signed angle where one road meets the next, from step polylines.
enum ManeuverGeometry {
    /// How far back and ahead of the junction the direction is read. Short enough to see the junction,
    /// long enough to ignore one jittery vertex.
    static let sampleMeters: CLLocationDistance = 30
    /// A road piece shorter than this gives a noisy direction; the angle is left unknown instead.
    static let minimumArmMeters: CLLocationDistance = 8

    /// Degrees clockwise from north.
    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let degrees = atan2(y, x) * 180 / .pi
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Positive turns right. Nil when either side is shorter than one usable segment.
    static func turnAngle(
        incoming: [CLLocationCoordinate2D],
        outgoing: [CLLocationCoordinate2D]
    ) -> Double? {
        guard let junction = incoming.last ?? outgoing.first,
              let before = point(walking: incoming.reversed(), from: junction),
              let after = point(walking: outgoing, from: outgoing.first ?? junction),
              PlannedRouteProgress.meters(before, junction) >= minimumArmMeters,
              PlannedRouteProgress.meters(outgoing.first ?? junction, after) >= minimumArmMeters
        else { return nil }
        let inBearing = bearing(before, junction)
        let outBearing = bearing(outgoing.first ?? junction, after)
        var delta = outBearing - inBearing
        while delta > 180 { delta -= 360 }
        while delta < -180 { delta += 360 }
        return delta
    }

    /// The vertex about `sampleMeters` along `coordinates`, or the farthest one when the line is shorter.
    private static func point<S: Sequence>(
        walking coordinates: S,
        from origin: CLLocationCoordinate2D
    ) -> CLLocationCoordinate2D? where S.Element == CLLocationCoordinate2D {
        var farthest: CLLocationCoordinate2D?
        for coordinate in coordinates {
            let distance = PlannedRouteProgress.meters(origin, coordinate)
            if distance < 1 { continue }
            farthest = coordinate
            if distance >= sampleMeters { return coordinate }
        }
        return farthest
    }
}
