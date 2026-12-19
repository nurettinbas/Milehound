import Foundation

/// Facts for generated sentences. Built from snapshots that already exist; never from raw trip points.
/// Labels are model input only and stay English; values use the user's locale.
enum IntelligenceFactsBuilder {
    static func recap(_ snapshot: YearRecapSnapshot) -> IntelligenceFacts {
        var lines = [
            "Year: \(snapshot.year)",
            "Total distance: \(DateFormatters.formatDistance(snapshot.distanceMeters))",
            "Trips: \(snapshot.tripCount)",
        ]
        if snapshot.duration > 0 { lines.append("Time driving: \(DateFormatters.formatDuration(snapshot.duration))") }
        if snapshot.cityCount > 0 { lines.append("Cities: \(snapshot.cityCount)") }
        if let month = snapshot.busiestMonth, (1...12).contains(month) {
            lines.append("Busiest month: \(DateFormatters.formatMonthName(month: month, year: snapshot.year))")
        }
        if snapshot.longestStreak > 1 { lines.append("Longest streak (days in a row): \(snapshot.longestStreak)") }
        if snapshot.nightDistanceMeters > 0 {
            lines.append("Night distance: \(DateFormatters.formatDistance(snapshot.nightDistanceMeters))")
        }
        return IntelligenceFacts.derived(from: lines)
    }

    static func statsWhy(_ input: StatsWhyInput) -> IntelligenceFacts? {
        guard let percent = input.distancePercent, abs(percent) >= 5 else { return nil }
        var lines = [
            "Period: \(input.periodLabel)",
            "Distance: \(DateFormatters.formatDistance(input.distanceMeters)) (previous \(DateFormatters.formatDistance(input.previousDistanceMeters)))",
            "Distance change: \(percentText(percent))",
            "Trips: \(input.tripCount) (previous \(input.previousTripCount))",
            "Driving days: \(input.drivingDays) (previous \(input.previousDrivingDays))",
        ]
        if input.nightDistanceMeters > 0 {
            lines.append("Night distance: \(DateFormatters.formatDistance(input.nightDistanceMeters))")
        }
        if !input.topFuelFactors.isEmpty {
            lines.append("Main fuel factors: \(input.topFuelFactors.map(factorName).joined(separator: ", "))")
        }
        return IntelligenceFacts.derived(from: lines)
    }

    static let purposePrefix = "Purpose: "

    /// Trip title facts. Words only: a number in a title is always rejected.
    static func tripTitle(_ input: TripTitleInput) -> IntelligenceFacts {
        var lines = [
            purposePrefix + input.purpose,
            "Day: \(input.isWeekend ? "weekend" : "weekday")",
            "Time of day: \(input.partOfDay)",
            "Length: \(input.lengthBand)",
        ]
        if let from = input.from { lines.append("From: \(from)") }
        if let to = input.to { lines.append("To: \(to)") }
        if let category = input.categoryName { lines.append("Category: \(category)") }
        return IntelligenceFacts(lines: lines, allowedNumbers: [])
    }

    static func tripNote(_ input: TripNoteInput) -> IntelligenceFacts {
        var lines = [
            "Distance: \(DateFormatters.formatDistance(input.distanceMeters))",
            "Duration: \(DateFormatters.formatDuration(input.duration))",
            "Time of day: \(input.partOfDay)",
        ]
        if let from = input.fromLocality { lines.append("From: \(from)") }
        if let to = input.toLocality { lines.append("To: \(to)") }
        if let category = input.categoryName { lines.append("Category: \(category)") }
        return IntelligenceFacts.derived(from: lines)
    }

    private static func factorName(_ kind: FuelFactorKind) -> String {
        switch kind {
        case .coldStart: "cold starts"
        case .idleTraffic: "idling in traffic"
        case .transientAcceleration: "frequent acceleration"
        case .highSpeed: "high speed"
        case .lowSpeed: "low speed"
        case .steadyEfficientSpeed: "steady efficient speed"
        }
    }

    private static func percentText(_ percent: Double) -> String {
        let rounded = Int(percent.rounded())
        return rounded > 0 ? "+\(rounded)%" : "\(rounded)%"
    }
}

struct StatsWhyInput: Hashable, Sendable {
    var periodLabel: String
    var distanceMeters: Double
    var previousDistanceMeters: Double
    var distancePercent: Double?
    var tripCount: Int
    var previousTripCount: Int
    var drivingDays: Int
    var previousDrivingDays: Int
    var nightDistanceMeters: Double
    var topFuelFactors: [FuelFactorKind]
}

/// Locality names only: never street addresses, never privacy-zone places.
/// What a trip title is written from. No numbers and no addresses; privacy-zone names never appear.
struct TripTitleInput: Hashable, Sendable {
    /// Rule title in the app language ("To work"), so the model knows the purpose.
    var purpose: String
    var isWeekend: Bool
    var partOfDay: String
    /// short, medium, or long; never a distance.
    var lengthBand: String
    var from: String?
    var to: String?
    var categoryName: String?
}

struct TripNoteInput: Hashable, Sendable {
    var distanceMeters: Double
    var duration: TimeInterval
    var partOfDay: String
    var fromLocality: String?
    var toLocality: String?
    var categoryName: String?
}

/// Year recap sentence, generated while the Recap hub is on screen and kept on disk per year.
/// The story reads it once when it opens, so text never changes on a page that is showing.
@MainActor
enum YearRecapNarrative {
    private struct Record: Codable {
        var fingerprint: String
        var narrative: String?
        var notification: String?
    }

    /// Story pages re-render every motion tick; the fingerprint is formatted once per snapshot.
    private static var lastFingerprint: (snapshot: YearRecapSnapshot, fingerprint: String)?

    static func cachedText(for snapshot: YearRecapSnapshot) -> String? {
        guard IntelligenceGate.shared.isModelReady, AppSettings.shared.intelligenceSuggestionsEnabled else { return nil }
        guard let record = record(year: snapshot.year), record.fingerprint == fingerprint(for: snapshot) else { return nil }
        return record.narrative
    }

    private static func fingerprint(for snapshot: YearRecapSnapshot) -> String {
        if let lastFingerprint, lastFingerprint.snapshot == snapshot { return lastFingerprint.fingerprint }
        let value = IntelligenceFactsBuilder.recap(snapshot).fingerprint
        lastFingerprint = (snapshot, value)
        return value
    }

    /// Latest generated notification body for the year, or nil to use the fixed text.
    /// Lock-screen text: with App Lock on, the fixed body keeps distances off the lock screen.
    static func cachedNotificationBody(year: Int) -> String? {
        guard AppSettings.shared.intelligenceSuggestionsEnabled, AppDataAccessPolicy.mayIndexPrivateEntities else { return nil }
        return record(year: year)?.notification
    }

    static func prepare(for snapshot: YearRecapSnapshot) async {
        guard snapshot.hasData, IntelligenceService.shared.mayRun(.background) else { return }
        let facts = IntelligenceFactsBuilder.recap(snapshot)
        if let existing = record(year: snapshot.year), existing.fingerprint == facts.fingerprint, existing.narrative != nil { return }
        let narrative = await IntelligenceService.shared.text(for: .recapNarrative, facts: facts, priority: .background)
        let notification = await IntelligenceService.shared.text(for: .summaryNotification, facts: facts, priority: .background)
        guard narrative != nil || notification != nil else { return }
        let record = Record(fingerprint: facts.fingerprint, narrative: narrative, notification: notification)
        save(record, year: snapshot.year)
    }

    /// Removes every stored generated text (recap and weekly digest share the folder).
    static func clearAll() {
        IntelligenceTextStore.shared.removeAll()
    }

    private static func key(year: Int) -> String {
        "recap-\(year)"
    }

    private static func record(year: Int) -> Record? {
        IntelligenceTextStore.shared.value(Record.self, for: key(year: year))
    }

    private static func save(_ record: Record, year: Int) {
        IntelligenceTextStore.shared.store(record, for: key(year: year))
    }
}
