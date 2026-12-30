import Foundation
import SwiftData

@MainActor
enum TripStore {
    static func all(from context: ModelContext) -> [Trip] {
        (try? context.fetch(FetchDescriptor<Trip>())) ?? []
    }

    static func completed(from context: ModelContext) -> [Trip] {
        all(from: context).filter(isCompleted)
    }

    /// Every finished trip, newest first. For one-off reads such as an export, never a view body.
    static func completedNewestFirst(from context: ModelContext) throws -> [Trip] {
        try context.fetch(FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        ))
    }

    static func completedSince(_ date: Date, from context: ModelContext) -> [Trip] {
        let descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && $0.startedAt >= date }
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    static func completedBefore(_ date: Date, from context: ModelContext) -> [Trip] {
        let descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && $0.startedAt < date }
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Finished trips whose addresses still need a lookup.
    static func completedAwaitingGeocode(from context: ModelContext) -> [Trip] {
        let complete = GeocodeStatus.complete.rawValue
        let descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && $0.geocodeStatusRaw != complete }
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Unfinished trips are rare. Cap the read so a tab refresh never materializes the library.
    static let orphanFetchLimit = 8

    static func orphans(from context: ModelContext) -> [Trip] {
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = orphanFetchLimit
        return (try? context.fetch(descriptor)) ?? []
    }

    static func orphansNewestFirst(from context: ModelContext) -> [Trip] {
        orphans(from: context)
    }

    static func trip(id: UUID, from context: ModelContext) -> Trip? {
        var descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// Prefer persisted App Group trip ID; fall back to startedAt match, then newest orphan.
    static func orphanMatchingRecordingSession(
        tripID: UUID?,
        startedAt: Date?,
        from context: ModelContext
    ) -> Trip? {
        if let tripID, let trip = trip(id: tripID, from: context), trip.duration == nil {
            return trip
        }
        let orphans = orphansNewestFirst(from: context)
        guard !orphans.isEmpty else { return nil }
        if let startedAt {
            let tolerance: TimeInterval = 2
            if let match = orphans.first(where: {
                abs($0.startedAt.timeIntervalSince(startedAt)) <= tolerance
            }) {
                return match
            }
            return orphans.first
        }
        return nil
    }

    static func syncWidgetWeekDistance(in context: ModelContext) {
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        let monthInterval = StatsViewModel.calendarMonthInterval(containing: Date())
        // One bounded read feeds the week, month, and today figures.
        let recentTrips = completedSince(min(weekAgo, monthInterval.start), from: context)
        let weekTrips = StatsViewModel.trips(
            in: DateInterval(start: weekAgo, end: Date()),
            from: recentTrips
        )
        let stats = StatsViewModel.stats(for: weekTrips, includeNightRatio: false)
        let defaults = UserDefaults(suiteName: "group.com.milehound.app")
        defaults?.set(stats.totalDistanceMeters, forKey: "stats.weekDistance")

        let monthTrips = StatsViewModel.trips(in: monthInterval, from: recentTrips)
        defaults?.set(
            StatsViewModel.stats(for: monthTrips, includeNightRatio: false).totalDistanceMeters,
            forKey: "stats.monthDistance"
        )

        let startOfDay = Calendar.current.startOfDay(for: Date())
        let todayTrips = recentTrips.filter { $0.startedAt >= startOfDay }
        let todayDistance = todayTrips.reduce(0) { $0 + $1.distanceMeters }
        TodayKmProvider.syncTodayDistance(todayDistance)
        PremiumWidgetBridge.sync(in: context)
    }

    private static func isCompleted(_ trip: Trip) -> Bool {
        trip.duration != nil
    }
}
