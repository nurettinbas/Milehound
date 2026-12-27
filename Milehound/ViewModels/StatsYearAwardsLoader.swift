import Foundation
import SwiftData

/// Year totals for the first Recap card. Rollups + expenses only — never fetches `Trip`.
@ModelActor
actor StatsYearAwardsLoader {
    private static let maxCacheEntries = 4

    private var cache: [StatsYearAwardsRequest: StatsYearAwardsSnapshot] = [:]
    private var cacheOrder: [StatsYearAwardsRequest] = []
    private var cachedStoreVersion: Int?

    func snapshot(for request: StatsYearAwardsRequest) -> StatsYearAwardsSnapshot {
        if cachedStoreVersion != request.storeVersion {
            cache.removeAll(keepingCapacity: true)
            cacheOrder.removeAll(keepingCapacity: true)
            cachedStoreVersion = request.storeVersion
        }
        if let cached = cache[request] { return cached }
        let built = PerformanceSignposts.measure("StatsYearAwardsBuild") {
            build(request)
        }
        insertCache(request, snapshot: built)
        return built
    }

    func clearCache() {
        cache.removeAll(keepingCapacity: true)
        cacheOrder.removeAll(keepingCapacity: true)
        cachedStoreVersion = nil
    }

    private func insertCache(_ request: StatsYearAwardsRequest, snapshot: StatsYearAwardsSnapshot) {
        if cache[request] == nil {
            cacheOrder.append(request)
        }
        cache[request] = snapshot
        while cacheOrder.count > Self.maxCacheEntries {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }

    private func build(_ request: StatsYearAwardsRequest, now: Date = Date()) -> StatsYearAwardsSnapshot {
        let calendar = Calendar.current
        let interval = StatsViewModel.calendarYearInterval(year: request.year, calendar: calendar)
        var dayDistance: [Date: Double] = [:]
        var monthDistance: [Date: Double] = [:]
        var snapshot = StatsYearAwardsSnapshot(year: request.year)

        for rollup in fetchRollups(from: interval.start, to: interval.end) {
            snapshot.totalDistanceMeters += rollup.distanceMeters
            snapshot.tripCount += rollup.tripCount
            snapshot.duration += rollup.duration
            guard rollup.distanceMeters > 0 else { continue }
            dayDistance[calendar.startOfDay(for: rollup.dayStart), default: 0] += rollup.distanceMeters
            let month = calendar.dateInterval(of: .month, for: rollup.dayStart)?.start ?? rollup.dayStart
            monthDistance[month, default: 0] += rollup.distanceMeters
        }
        snapshot.activeDays = dayDistance.count
        snapshot.busiestDayMeters = dayDistance.values.max() ?? 0
        snapshot.monthlyDistances = monthDistance.keys.sorted().map { month in
            StatsYearMonthlyDistance(monthStart: month, distanceMeters: monthDistance[month] ?? 0)
        }
        snapshot.totalExpenses = fetchExpenses(from: interval.start, to: interval.end).reduce(0) { $0 + $1.amount }

        let previous = StatsViewModel.calendarYearInterval(year: request.year - 1, calendar: calendar)
        var previousEnd = previous.end
        if interval.contains(now),
           let sameDay = calendar.date(byAdding: .year, value: -1, to: calendar.startOfDay(for: now)),
           let dayAfter = calendar.date(byAdding: .day, value: 1, to: sameDay) {
            previousEnd = min(previous.end, dayAfter)
        }
        snapshot.previousDistanceMeters = fetchRollups(from: previous.start, to: previousEnd)
            .reduce(0) { $0 + $1.distanceMeters }
        return snapshot
    }

    private func fetchRollups(from lowerBound: Date, to upperBound: Date) -> [TripDailyRollup] {
        let descriptor = FetchDescriptor<TripDailyRollup>(
            predicate: #Predicate { $0.dayStart >= lowerBound && $0.dayStart < upperBound },
            sortBy: [SortDescriptor(\.dayStart, order: .forward)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private func fetchExpenses(from lowerBound: Date, to upperBound: Date) -> [VehicleExpense] {
        let descriptor = FetchDescriptor<VehicleExpense>(
            predicate: #Predicate { expense in
                expense.occurredAt >= lowerBound && expense.occurredAt < upperBound
            }
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }
}
