import XCTest
@testable import Milehound

@MainActor
final class StatsHabitsTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        // 1 June 2026 is a Monday.
        calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
    }

    private var june: DateInterval { DateInterval(start: date(1), end: date(31)) }

    private func trip(_ start: Date, minutes: Double, meters: Double = 1_000) -> Trip {
        Trip(startedAt: start, endedAt: start.addingTimeInterval(minutes * 60), distanceMeters: meters)
    }

    func testHeatmapSplitsATripAcrossSlots() throws {
        let map = try XCTUnwrap(StatsHabitsBuilder.heatmap(
            from: [trip(date(2, 7, 50), minutes: 40)], in: june, calendar: calendar
        ))
        XCTAssertEqual(map.weekdays, [2, 3, 4, 5, 6, 7, 1])
        XCTAssertEqual(map.seconds(row: 1, slot: 3), 600, accuracy: 0.01)
        XCTAssertEqual(map.seconds(row: 1, slot: 4), 1_800, accuracy: 0.01)
        XCTAssertEqual(map.seconds.reduce(0, +), 2_400, accuracy: 0.01)
        XCTAssertEqual(map.peakWeekday, 3)
        XCTAssertEqual(map.peakStartHour, 8)
    }

    func testHeatmapCrossesMidnightIntoTheNextWeekday() throws {
        let map = try XCTUnwrap(StatsHabitsBuilder.heatmap(
            from: [trip(date(7, 23, 30), minutes: 90)], in: june, calendar: calendar
        ))
        XCTAssertEqual(map.seconds(row: 6, slot: 11), 1_800, accuracy: 0.01)
        XCTAssertEqual(map.seconds(row: 0, slot: 0), 3_600, accuracy: 0.01)
    }

    func testHeatmapCountsOnlyTimeInsideThePeriod() throws {
        let map = try XCTUnwrap(StatsHabitsBuilder.heatmap(
            from: [trip(date(1).addingTimeInterval(-3_600), minutes: 90)], in: june, calendar: calendar
        ))
        XCTAssertEqual(map.seconds.reduce(0, +), 1_800, accuracy: 0.01)
        XCTAssertNil(StatsHabitsBuilder.heatmap(from: [Trip](), in: june, calendar: calendar))
    }

    func testHeatmapKeepsTheFullDurationWhenClocksChange() throws {
        var berlin = calendar
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        // Clocks go back at 03:00 on 25 October 2026.
        let start = berlin.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 1))!
        let map = try XCTUnwrap(StatsHabitsBuilder.heatmap(
            from: [trip(start, minutes: 240)],
            in: DateInterval(start: start, duration: 86_400),
            calendar: berlin
        ))
        XCTAssertEqual(map.seconds.reduce(0, +), 14_400, accuracy: 0.01)
    }

    private func days(_ meters: [Double]) -> [DailyDistance] {
        meters.enumerated().map { index, value in
            DailyDistance(id: date(index + 1), day: date(index + 1), distanceMeters: value)
        }
    }

    func testCumulativeComparesTheSameDayAndStopsToday() throws {
        let data = try XCTUnwrap(StatsHabitsBuilder.cumulative(
            current: days([1_000, 2_000, 3_000, 0, 0]),
            previous: days([500, 500, 500, 9_000]),
            now: date(3, 12)
        ))
        XCTAssertEqual(data.current.map(\.meters), [1_000, 3_000, 6_000])
        XCTAssertEqual(data.previous.count, 4)
        XCTAssertEqual(data.dayCount, 5)
        XCTAssertEqual(data.differenceMeters, 4_500, accuracy: 0.01)
    }

    func testCumulativeWithoutPreviousDrivingHasNoSecondLine() throws {
        let data = try XCTUnwrap(StatsHabitsBuilder.cumulative(
            current: days([1_000, 0]), previous: days([0, 0]), now: date(20)
        ))
        XCTAssertFalse(data.hasPrevious)
        XCTAssertNil(StatsHabitsBuilder.cumulative(current: days([0, 0]), previous: days([0, 0]), now: date(20)))
    }

    func testLongLinesAreThinnedButKeepBothEnds() throws {
        let year = days([Double](repeating: 1_000, count: 366))
        let data = try XCTUnwrap(StatsHabitsBuilder.cumulative(current: year, previous: year, now: .distantFuture))
        XCTAssertLessThanOrEqual(data.current.count, StatsHabitsBuilder.maxPointsPerLine + 1)
        XCTAssertEqual(data.current.first?.day, 1)
        XCTAssertEqual(data.current.last?.day, 366)
        XCTAssertEqual(data.current.last?.meters ?? 0, 366_000, accuracy: 0.01)
    }

    func testLengthBandsUseTheirLowerEdge() throws {
        let trips = [4_999, 5_000, 14_999, 15_000, 50_000].map { trip(date(2), minutes: 10, meters: $0) }
        let lengths = try XCTUnwrap(StatsHabitsBuilder.lengths(from: trips))
        XCTAssertEqual(lengths.counts, [1, 2, 1, 1])
        XCTAssertEqual(lengths.topBand, .upTo15)
        XCTAssertEqual(lengths.share(of: .upTo15), 0.4, accuracy: 0.001)
        XCTAssertNil(StatsHabitsBuilder.lengths(from: [Trip]()))
    }

    func testRollupRowsKeepOnlyTheCumulativeLine() {
        let row = TripStatsRow(trip: trip(date(2, 8), minutes: 30, meters: 4_000))
        func habits(rollups: Bool) -> StatsHabits {
            StatsDisplaySnapshotBuilder.build(
                completedTrips: [row],
                categoryNames: StatsNameMap(names: [:], fallback: ""),
                vehicleNames: StatsNameMap(names: [:], fallback: ""),
                vehicleCount: 0,
                selectedPeriod: .custom,
                customStart: date(1),
                customEnd: date(5),
                selectedMonth: date(1),
                selectedCategoryID: nil,
                selectedVehicleID: nil,
                goalMonth: date(1),
                rowsAreDailyRollups: rollups
            ).habits
        }
        XCTAssertNotNil(habits(rollups: false).heatmap)
        XCTAssertNotNil(habits(rollups: false).lengths)
        XCTAssertNil(habits(rollups: true).heatmap)
        XCTAssertNil(habits(rollups: true).lengths)
        XCTAssertNotNil(habits(rollups: true).cumulative)
    }

    /// 5,000 trips in one period is far beyond real use; the median keeps a busy machine from failing it.
    func testHabitsStayCheapOnALargePeriod() {
        let rows = (0..<5_000).map { index in
            TripStatsRow(trip: trip(date(1 + index % 30, index % 24), minutes: 35, meters: Double(index % 80) * 1_000))
        }
        let clock = ContinuousClock()
        let runs = (0..<5).map { _ in
            clock.measure {
                _ = StatsHabitsBuilder.heatmap(from: rows, in: june, calendar: calendar)
                _ = StatsHabitsBuilder.lengths(from: rows)
            }
        }.sorted()
        print("HABITS_5000_TRIPS_MEDIAN \(runs[2])")
        XCTAssertLessThan(runs[2], .milliseconds(250))
    }

    func testAnswersFillEveryPlaceholder() {
        let lengths = StatsTripLengths(counts: [1, 3, 0, 0])
        let answer = StatsHabitsText.topLength(lengths)
        XCTAssertTrue(answer.contains("5–15 km"), answer)
        XCTAssertTrue(answer.contains("75%") || answer.contains("%75"), answer)
        XCTAssertFalse(answer.contains("lld") || answer.contains("%%"), answer)
    }
}
