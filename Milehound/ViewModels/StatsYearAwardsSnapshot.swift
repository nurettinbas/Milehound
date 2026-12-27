import Foundation

struct StatsYearAwardsRequest: Sendable, Hashable {
    let storeVersion: Int
    let year: Int
}

struct StatsYearMonthlyDistance: Sendable, Equatable {
    let monthStart: Date
    let distanceMeters: Double
}

/// Year totals behind the first Recap card.
struct StatsYearAwardsSnapshot: Sendable, Equatable {
    let year: Int
    var totalDistanceMeters = 0.0
    var tripCount = 0
    var duration: TimeInterval = 0
    /// Days with at least one trip.
    var activeDays = 0
    var busiestDayMeters = 0.0
    var monthlyDistances: [StatsYearMonthlyDistance] = []
    var totalExpenses = 0.0
    /// The year before. For the running year, only up to the same calendar day.
    var previousDistanceMeters = 0.0

    /// Below this, a percentage against last year says nothing.
    static let minimumComparableMeters = 100_000.0

    var hasData: Bool { totalDistanceMeters > 0 || totalExpenses > 0 }
    var averageTripMeters: Double { tripCount > 0 ? totalDistanceMeters / Double(tripCount) : 0 }

    /// 0.12 = 12% more than the year before. Nil when last year is too short to compare,
    /// the change rounds to zero, or it is past tenfold.
    var changeFromPreviousYear: Double? {
        guard previousDistanceMeters >= Self.minimumComparableMeters, totalDistanceMeters > 0 else { return nil }
        let change = totalDistanceMeters / previousDistanceMeters - 1
        guard abs(change) >= 0.005, change < 10 else { return nil }
        return change
    }
}
