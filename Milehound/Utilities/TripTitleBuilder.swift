import CoreLocation
import Foundation

/// Who wrote `Trip.label`. Stored in `Trip.labelOriginRaw`.
enum TripLabelOrigin: Equatable, Sendable {
    case user
    /// On-device model title, for one app language and one set of trip facts.
    case model(language: String, fingerprint: String)

    init?(raw: String?) {
        guard let raw, !raw.isEmpty else { return nil }
        if raw == "user" { self = .user; return }
        let parts = raw.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, parts[0] == "model" else { return nil }
        self = .model(language: parts[1], fingerprint: parts[2])
    }

    var raw: String {
        switch self {
        case .user: "user"
        case .model(let language, let fingerprint): "model:\(language):\(fingerprint)"
        }
    }
}

/// The one place a trip title comes from: list row, detail, Siri, Spotlight, onscreen activity,
/// and export all ask here. Titles say what the trip was for; the route line stays separate.
/// Reads stored fields only, never route points.
enum TripTitleBuilder {
    /// "Long drive" from this distance. One constant so tests and copy agree.
    static let longDriveMeters: Double = 100_000
    /// Start and end this close make a loop.
    static let loopRadiusMeters: Double = 300
    /// Shorter loops are errands, not drives.
    static let loopMinimumMeters: Double = 2_000
    static let maxLength = 60

    /// Rule-based title kinds, in the order they are tried.
    enum Kind: String, CaseIterable, Sendable {
        case toWork = "to_work"
        case toHome = "to_home"
        case business
        case longDrive = "long_drive"
        case loop
        case weekend
        case morning
        case afternoon
        case evening
        case night

        var title: String { L10n.string("trip.title.\(rawValue)") }
    }

    /// What a title is built from, copied out of a `Trip` so it can cross actors.
    struct Facts: Sendable, Equatable {
        var startedAt: Date
        var distanceMeters: Double
        var isBusiness: Bool
        var start: CommuteAnchors.Endpoint
        var end: CommuteAnchors.Endpoint
        var label: String?
        var labelOrigin: TripLabelOrigin?

        init(
            startedAt: Date,
            distanceMeters: Double,
            isBusiness: Bool = false,
            start: CommuteAnchors.Endpoint = .init(),
            end: CommuteAnchors.Endpoint = .init(),
            label: String? = nil,
            labelOrigin: TripLabelOrigin? = nil
        ) {
            self.startedAt = startedAt
            self.distanceMeters = distanceMeters
            self.isBusiness = isBusiness
            self.start = start
            self.end = end
            self.label = label
            self.labelOrigin = labelOrigin
        }

        init(trip: Trip) {
            self.init(
                startedAt: trip.startedAt,
                distanceMeters: trip.distanceMeters,
                isBusiness: trip.categoryID == BuiltInCategory.businessID.uuidString,
                start: .init(latitude: trip.startLatitude, longitude: trip.startLongitude, placeName: trip.startPlaceName),
                end: .init(latitude: trip.endLatitude, longitude: trip.endLongitude, placeName: trip.endPlaceName),
                label: trip.label,
                labelOrigin: TripLabelOrigin(raw: trip.labelOriginRaw)
            )
        }
    }

    // MARK: Title

    static func ruleKind(for facts: Facts, anchors: CommuteAnchors?, calendar: Calendar = .current) -> Kind {
        if let anchors {
            switch (anchors.kind(of: facts.start), anchors.kind(of: facts.end)) {
            case (.home?, .work?): return .toWork
            case (.work?, .home?): return .toHome
            default: break
            }
        }
        if facts.isBusiness { return .business }
        if facts.distanceMeters >= longDriveMeters { return .longDrive }
        if isLoop(facts) { return .loop }
        if calendar.isDateInWeekend(facts.startedAt) { return .weekend }
        switch PartOfDay(date: facts.startedAt, calendar: calendar) {
        case .morning: return .morning
        case .afternoon: return .afternoon
        case .evening: return .evening
        case .night: return .night
        }
    }

    static func ruleTitle(for facts: Facts, anchors: CommuteAnchors?, calendar: Calendar = .current) -> String {
        ruleKind(for: facts, anchors: anchors, calendar: calendar).title
    }

    /// User title, else a model title in the app language, else the rule title. A model title
    /// in another language is skipped until the next pass rewrites it.
    static func displayTitle(
        for facts: Facts,
        anchors: CommuteAnchors?,
        language: String = IntelligenceFacts.currentLanguageCode,
        calendar: Calendar = .current
    ) -> String {
        if case .model(let titleLanguage, _)? = facts.labelOrigin, titleLanguage != language {
            return ruleTitle(for: facts, anchors: anchors, calendar: calendar)
        }
        return storedTitle(facts) ?? ruleTitle(for: facts, anchors: anchors, calendar: calendar)
    }

    static func displayTitle(for trip: Trip, anchors: CommuteAnchors?, calendar: Calendar = .current) -> String {
        displayTitle(for: Facts(trip: trip), anchors: anchors, calendar: calendar)
    }

    /// Siri, Spotlight, and onscreen activity, where saved places are not at hand.
    static func displayTitle(for trip: Trip) -> String {
        displayTitle(for: trip, anchors: nil)
    }

    /// A non-empty stored label, whoever wrote it. A label without an origin predates origins
    /// and counts as the user's.
    static func storedTitle(_ facts: Facts) -> String? {
        guard let label = facts.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else { return nil }
        return label
    }

    static func isUserTitle(_ facts: Facts) -> Bool {
        storedTitle(facts) != nil && (facts.labelOrigin == nil || facts.labelOrigin == .user)
    }

    // MARK: Revision

    private static let revisionKey = "trip.title.revision"

    /// Bumped whenever stored titles change, so Spotlight re-indexes older trips too.
    static var revision: Int { UserDefaults.standard.integer(forKey: revisionKey) }

    static func noteTitlesChanged() {
        UserDefaults.standard.set(revision &+ 1, forKey: revisionKey)
    }

    // MARK: Editing

    /// The title field: text keeps the user's title (trimmed, at most `maxLength`); an empty
    /// field hands the trip back to automatic titles.
    static func applyUserTitle(_ text: String, to trip: Trip) {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLength))
        if trimmed.isEmpty {
            trip.label = nil
            trip.labelOriginRaw = nil
        } else {
            trip.label = trimmed
            trip.labelOriginRaw = TripLabelOrigin.user.raw
        }
        noteTitlesChanged()
    }

    /// Text the title field starts with: only a title the user wrote.
    static func editableTitle(for trip: Trip) -> String {
        let facts = Facts(trip: trip)
        return isUserTitle(facts) ? storedTitle(facts) ?? "" : ""
    }

    /// Drops a model title so the next pass writes one from current facts. User titles stay.
    @discardableResult
    static func clearModelTitle(of trip: Trip) -> Bool {
        guard case .model? = TripLabelOrigin(raw: trip.labelOriginRaw) else { return false }
        trip.label = nil
        trip.labelOriginRaw = nil
        return true
    }

    /// A model title is stale when the app language or the facts it was written from changed.
    static func isModelTitleStale(_ facts: Facts, language: String, fingerprint: String) -> Bool {
        guard case .model(let titleLanguage, let titleFingerprint)? = facts.labelOrigin else { return false }
        return titleLanguage != language || titleFingerprint != fingerprint
    }

    // MARK: Model facts

    /// Short stable hash of what a model title is written from (FNV-1a, hex).
    static func fingerprint(_ parts: [String]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in parts.joined(separator: "\u{1F}").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    // MARK: Private

    private static func isLoop(_ facts: Facts) -> Bool {
        guard facts.distanceMeters >= loopMinimumMeters,
              let startLat = facts.start.latitude, let startLon = facts.start.longitude,
              let endLat = facts.end.latitude, let endLon = facts.end.longitude else { return false }
        let start = CLLocation(latitude: startLat, longitude: startLon)
        return start.distance(from: CLLocation(latitude: endLat, longitude: endLon)) <= loopRadiusMeters
    }
}
