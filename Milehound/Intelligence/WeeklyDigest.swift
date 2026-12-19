import Foundation
import SwiftData

/// Seven days of driving next to the seven days before, counted the way Stats counts them
/// (`StatsViewModel.fuelCost`). One source for the Trips row and the Monday notification.
struct WeeklyDigest: Hashable, Sendable {
    var start: Date
    var end: Date
    var tripCount: Int
    var distanceMeters: Double
    var fuelCost: Double
    var previousTripCount: Int
    var previousDistanceMeters: Double

    var hasTrips: Bool { tripCount > 0 }
}

@MainActor
enum WeeklyDigestBuilder {
    static let windowDays = 7

    /// Window `[end - 7 days, end)` and the one before it, from one fetch.
    static func digest(endingAt end: Date, in context: ModelContext, calendar: Calendar = .current) -> WeeklyDigest {
        let start = calendar.date(byAdding: .day, value: -windowDays, to: end) ?? end
        let previousStart = calendar.date(byAdding: .day, value: -windowDays, to: start) ?? start
        let trips = (try? context.fetch(TripListPage.completedInDescriptor(from: previousStart))) ?? []
        return digest(trips: trips, start: start, end: end, previousStart: previousStart)
    }

    /// Trips may extend beyond both windows; anything outside `[previousStart, end)` is ignored.
    static func digest(trips: [Trip], start: Date, end: Date, previousStart: Date) -> WeeklyDigest {
        var result = WeeklyDigest(
            start: start, end: end,
            tripCount: 0, distanceMeters: 0, fuelCost: 0,
            previousTripCount: 0, previousDistanceMeters: 0
        )
        for trip in trips where trip.endedAt != nil {
            let started = trip.startedAt
            if started >= start, started < end {
                result.tripCount += 1
                result.distanceMeters += trip.distanceMeters
                result.fuelCost += StatsViewModel.fuelCost(for: trip)
            } else if started >= previousStart, started < start {
                result.previousTripCount += 1
                result.previousDistanceMeters += trip.distanceMeters
            }
        }
        return result
    }

    /// Model input. Every number in it is allowed back; nothing else is.
    static func facts(_ digest: WeeklyDigest) -> IntelligenceFacts {
        var lines = [
            "Period: the last 7 days, compared with the 7 days before",
            "Trips: \(digest.tripCount) (previous \(digest.previousTripCount))",
            "Distance: \(DateFormatters.formatDistance(digest.distanceMeters)) (previous \(DateFormatters.formatDistance(digest.previousDistanceMeters)))",
        ]
        if digest.fuelCost > 0 {
            lines.append("Estimated fuel cost: \(FuelCostCalculator.formatCost(digest.fuelCost))")
        }
        return IntelligenceFacts.derived(from: lines)
    }

    /// Rule line under "Last 7 days": trips against the week before, then fuel.
    static func template(_ digest: WeeklyDigest) -> String {
        let trips = String(
            format: L10n.string("trips.digest.trips"),
            count(digest.tripCount),
            count(digest.previousTripCount)
        )
        guard digest.fuelCost > 0 else { return trips }
        return trips + " · " + String(format: L10n.string("trips.digest.fuel"), FuelCostCalculator.formatCost(digest.fuelCost))
    }

    /// Notification fallback: no "Last 7 days" row above it, so the distance leads.
    static func notificationTemplate(_ digest: WeeklyDigest) -> String {
        DateFormatters.formatDistance(digest.distanceMeters) + " · " + template(digest)
    }

    private static func count(_ value: Int) -> String {
        value.formatted(.number.locale(DateFormatters.currentLocale))
    }
}

/// Generated digest sentences, one record per slot, kept until the facts change.
@MainActor
enum WeeklyDigestNarrative {
    enum Slot: String {
        /// Rolling seven days on the Trips tab.
        case row
        /// Monday-to-Sunday week the notification reports.
        case notification
    }

    private struct Record: Codable {
        var fingerprint: String
        var sentence: String
    }

    /// Fingerprint of the last facts, so the list's frequent refreshes do not re-format them.
    private static var lastFingerprint: (digest: WeeklyDigest, fingerprint: String)?

    static var isEnabled: Bool {
        IntelligenceGate.shared.isModelReady && AppSettings.shared.intelligenceSuggestionsEnabled
    }

    /// `enabled` defaults to the app's gate and setting; tests pass their own.
    static func cachedSentence(
        for digest: WeeklyDigest,
        slot: Slot,
        store: IntelligenceTextStore = .shared,
        enabled: Bool? = nil
    ) -> String? {
        guard enabled ?? isEnabled, digest.hasTrips else { return nil }
        guard let record = store.value(Record.self, for: key(slot)),
              record.fingerprint == fingerprint(for: digest) else { return nil }
        return record.sentence
    }

    /// Background priority: a question in the Ask panel goes first.
    static func prepare(
        for digest: WeeklyDigest,
        slot: Slot,
        service: IntelligenceService = .shared,
        store: IntelligenceTextStore = .shared
    ) async -> String? {
        guard digest.hasTrips, service.mayRun(.background) else { return nil }
        if let cached = cachedSentence(for: digest, slot: slot, store: store, enabled: true) { return cached }
        let facts = WeeklyDigestBuilder.facts(digest)
        guard let sentence = await service.text(for: .weeklyDigest, facts: facts, priority: .background) else {
            return nil
        }
        store.store(Record(fingerprint: facts.fingerprint, sentence: sentence), for: key(slot))
        return sentence
    }

    private static func fingerprint(for digest: WeeklyDigest) -> String {
        if let lastFingerprint, lastFingerprint.digest == digest { return lastFingerprint.fingerprint }
        let value = WeeklyDigestBuilder.facts(digest).fingerprint
        lastFingerprint = (digest, value)
        return value
    }

    private static func key(_ slot: Slot) -> String {
        "weekly-\(slot.rawValue)"
    }
}
