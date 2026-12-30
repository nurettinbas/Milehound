import Foundation

/// When the driving happens: seconds on the road per weekday and two-hour slot.
struct StatsHourHeatmap: Sendable, Equatable {
    static let slotHours = 2
    static let slotsPerDay = 24 / slotHours

    /// Calendar weekday numbers (1 = Sunday) in the user's `firstWeekday` order. One row each.
    let weekdays: [Int]
    /// Row-major seconds, `weekdays.count * slotsPerDay` values.
    let seconds: [TimeInterval]
    let peakIndex: Int

    var peakSeconds: TimeInterval { seconds[peakIndex] }
    var peakWeekday: Int { weekdays[peakIndex / Self.slotsPerDay] }
    var peakStartHour: Int { (peakIndex % Self.slotsPerDay) * Self.slotHours }

    func seconds(row: Int, slot: Int) -> TimeInterval {
        seconds[row * Self.slotsPerDay + slot]
    }
}

/// Running distance of the selected period next to the previous one, matched by day number.
struct StatsCumulativeDistance: Sendable, Equatable {
    struct Point: Sendable, Equatable, Identifiable {
        /// 1 = first day of the period.
        let day: Int
        let meters: Double

        var id: Int { day }
        var kilometers: Double { meters / 1000 }
    }

    let startDay: Date
    let dayCount: Int
    /// Stops at today while the period is still running.
    let current: [Point]
    /// Empty when nothing was driven in the previous period.
    let previous: [Point]
    let currentMeters: Double
    /// Previous total on the same day number as the last current point.
    let previousMetersAtSameDay: Double

    var hasPrevious: Bool { !previous.isEmpty }
    var differenceMeters: Double { currentMeters - previousMetersAtSameDay }
}

enum StatsTripLengthBand: Int, CaseIterable, Sendable, Identifiable {
    case upTo5
    case upTo15
    case upTo50
    case over50

    var id: Int { rawValue }

    init(meters: Double) {
        switch meters {
        case ..<5_000: self = .upTo5
        case ..<15_000: self = .upTo15
        case ..<50_000: self = .upTo50
        default: self = .over50
        }
    }
}

/// How many trips fall into each length band.
struct StatsTripLengths: Sendable, Equatable {
    /// One count per `StatsTripLengthBand`, in order.
    let counts: [Int]

    var total: Int { counts.reduce(0, +) }

    var topBand: StatsTripLengthBand {
        StatsTripLengthBand.allCases.max { counts[$0.rawValue] < counts[$1.rawValue] } ?? .upTo5
    }

    func share(of band: StatsTripLengthBand) -> Double {
        total > 0 ? Double(counts[band.rawValue]) / Double(total) : 0
    }
}

struct StatsHabits: Sendable, Equatable {
    /// `nil` when the period has no driving, or when the rows are daily rollups (no hour).
    var heatmap: StatsHourHeatmap?
    var cumulative: StatsCumulativeDistance?
    /// `nil` when the period has no trips, or when the rows are daily rollups (no single trip).
    var lengths: StatsTripLengths?

    static let empty = StatsHabits()

    var isEmpty: Bool { heatmap == nil && cumulative == nil && lengths == nil }
}

/// Pure aggregations over rows the Stats snapshot has already fetched.
enum StatsHabitsBuilder {
    /// A line does not get clearer past this many points, only slower to draw.
    static let maxPointsPerLine = 120

    static func heatmap<T: TripStatsAggregable>(
        from trips: [T],
        in interval: DateInterval,
        calendar: Calendar = .current
    ) -> StatsHourHeatmap? {
        let slots = StatsHourHeatmap.slotsPerDay
        let weekdays = StatsViewModel.orderedWeekdays(calendar: calendar)
        var rowByWeekday = [Int](repeating: 0, count: 8)
        for (row, weekday) in weekdays.enumerated() { rowByWeekday[weekday] = row }
        var seconds = [TimeInterval](repeating: 0, count: weekdays.count * slots)

        for trip in trips {
            guard let endedAt = trip.endedAt else { continue }
            var cursor = max(trip.startedAt, interval.start)
            let end = min(endedAt, interval.end)
            // A drive from 07:50 to 08:20 belongs to both slots, so walk it slot by slot.
            while cursor < end {
                let parts = calendar.dateComponents([.weekday, .hour, .minute, .second], from: cursor)
                guard let weekday = parts.weekday, let hour = parts.hour else { break }
                let slot = hour / StatsHourHeatmap.slotHours
                let intoSlot = (hour % StatsHourHeatmap.slotHours) * 3_600
                    + (parts.minute ?? 0) * 60 + (parts.second ?? 0)
                let untilNextSlot = max(1, StatsHourHeatmap.slotHours * 3_600 - intoSlot)
                let next = min(end, cursor.addingTimeInterval(TimeInterval(untilNextSlot)))
                seconds[rowByWeekday[weekday] * slots + slot] += next.timeIntervalSince(cursor)
                cursor = next
            }
        }

        guard let peak = seconds.indices.max(by: { seconds[$0] < seconds[$1] }), seconds[peak] > 0 else {
            return nil
        }
        return StatsHourHeatmap(weekdays: weekdays, seconds: seconds, peakIndex: peak)
    }

    /// `current` and `previous` are gap-free daily series, oldest first.
    static func cumulative(
        current: [DailyDistance],
        previous: [DailyDistance],
        now: Date = Date()
    ) -> StatsCumulativeDistance? {
        guard let startDay = current.first?.day, current.count > 1 else { return nil }
        let currentLine = runningTotals(current.filter { $0.day <= now })
        let previousLine = runningTotals(previous)
        let currentTotal = currentLine.last ?? 0
        let previousTotal = previousLine.last ?? 0
        guard !currentLine.isEmpty, currentTotal > 0 || previousTotal > 0 else { return nil }

        let sameDay = min(currentLine.count, previousLine.count) - 1
        return StatsCumulativeDistance(
            startDay: startDay,
            dayCount: max(current.count, previousTotal > 0 ? previous.count : 0),
            current: points(currentLine),
            previous: previousTotal > 0 ? points(previousLine) : [],
            currentMeters: currentTotal,
            previousMetersAtSameDay: sameDay >= 0 ? previousLine[sameDay] : 0
        )
    }

    static func lengths<T: TripStatsAggregable>(from trips: [T]) -> StatsTripLengths? {
        var counts = [Int](repeating: 0, count: StatsTripLengthBand.allCases.count)
        for trip in trips where trip.endedAt != nil && trip.distanceMeters > 0 {
            counts[StatsTripLengthBand(meters: trip.distanceMeters).rawValue] += 1
        }
        return counts.contains { $0 > 0 } ? StatsTripLengths(counts: counts) : nil
    }

    private static func runningTotals(_ days: [DailyDistance]) -> [Double] {
        var total = 0.0
        return days.map { day in
            total += day.distanceMeters
            return total
        }
    }

    /// Thins a long line evenly. The first and last day always stay.
    private static func points(_ totals: [Double]) -> [StatsCumulativeDistance.Point] {
        let step = max(1, Int((Double(totals.count) / Double(maxPointsPerLine)).rounded(.up)))
        return totals.indices.compactMap { index in
            guard index % step == 0 || index == totals.count - 1 else { return nil }
            return StatsCumulativeDistance.Point(day: index + 1, meters: totals[index])
        }
    }
}
