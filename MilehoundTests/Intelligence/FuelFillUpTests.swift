import SwiftData
import XCTest
@testable import Milehound

final class FillUpIntervalCalibratorTests: XCTestCase {
    private let day: TimeInterval = 86_400
    private let origin = Date(timeIntervalSince1970: 1_790_000_000)

    private func fill(_ dayOffset: Double, _ litres: Double, full: Bool = true) -> FillUpRecord {
        FillUpRecord(date: origin.addingTimeInterval(dayOffset * day), volume: litres, isFull: full, amount: litres * 42)
    }

    private func trip(_ dayOffset: Double, km: Double, estimated: Double? = nil) -> TripFuelSlice {
        TripFuelSlice(date: origin.addingTimeInterval(dayOffset * day), distanceMeters: km * 1_000, estimatedVolume: estimated)
    }

    func testIntervalNeedsTwoFullFills() {
        let intervals = FillUpIntervalCalibrator.intervals(
            fills: [fill(0, 40), fill(5, 20, full: false)],
            trips: [trip(2, km: 300)]
        )
        XCTAssertTrue(intervals.isEmpty)
    }

    func testPartialFillsBetweenFullFillsAddUp() throws {
        let intervals = FillUpIntervalCalibrator.intervals(
            fills: [fill(0, 40), fill(3, 10, full: false), fill(6, 20)],
            trips: [trip(1, km: 200), trip(4, km: 200)]
        )
        let interval = try XCTUnwrap(intervals.first)
        XCTAssertEqual(interval.litres, 30, accuracy: 0.001)
        XCTAssertEqual(interval.km, 400, accuracy: 0.001)
        XCTAssertEqual(interval.measuredPer100, 7.5, accuracy: 0.001)
    }

    func testShortOrImplausibleIntervalsAreDropped() {
        XCTAssertTrue(FillUpIntervalCalibrator.intervals(
            fills: [fill(0, 40), fill(2, 3)],
            trips: [trip(1, km: 40)]
        ).isEmpty, "Under 50 km is noise")
        XCTAssertTrue(FillUpIntervalCalibrator.intervals(
            fills: [fill(0, 40), fill(2, 90)],
            trips: [trip(1, km: 100)]
        ).isEmpty, "90 L/100 km is a typo, not a car")
    }

    func testEstimateNeedsEightyPercentCoverage() throws {
        let covered = try XCTUnwrap(FillUpIntervalCalibrator.intervals(
            fills: [fill(0, 40), fill(6, 30)],
            trips: [trip(1, km: 300, estimated: 21), trip(3, km: 100)]
        ).first)
        XCTAssertNil(covered.estimatedLitres, "75 % coverage is not enough")

        let full = try XCTUnwrap(FillUpIntervalCalibrator.intervals(
            fills: [fill(0, 40), fill(6, 30)],
            trips: [trip(1, km: 300, estimated: 21), trip(3, km: 100, estimated: 7)]
        ).first)
        XCTAssertEqual(full.estimatedLitres ?? 0, 28, accuracy: 0.001)
        XCTAssertEqual(full.ratio ?? 0, 30.0 / 28.0, accuracy: 0.0001)
    }

    func testRecentDeviationNeedsTwoUsableIntervals() {
        let one = FillUpIntervalCalibrator.intervals(
            fills: [fill(0, 40), fill(6, 33)],
            trips: [trip(2, km: 450, estimated: 30)]
        )
        XCTAssertNil(FillUpIntervalCalibrator.recentDeviation(one))
    }

    func testRecentDeviationIsSignedPercentAcrossWindow() throws {
        let intervals = FillUpIntervalCalibrator.intervals(
            fills: [fill(0, 40), fill(6, 33), fill(12, 29)],
            trips: [trip(2, km: 450, estimated: 30), trip(8, km: 400, estimated: 26)]
        )
        let deviation = try XCTUnwrap(FillUpIntervalCalibrator.recentDeviation(intervals))
        XCTAssertEqual(deviation.intervalCount, 2)
        XCTAssertEqual(deviation.percent, (62.0 / 56.0 - 1) * 100, accuracy: 0.001)
    }

    func testRecentDeviationKeepsOnlyLastFiveIntervals() throws {
        var fills = [fill(0, 40)]
        var trips: [TripFuelSlice] = []
        for index in 1...7 {
            let offset = Double(index) * 6
            fills.append(fill(offset, index <= 2 ? 40 : 21))
            trips.append(trip(offset - 3, km: 300, estimated: 21))
        }
        let intervals = FillUpIntervalCalibrator.intervals(fills: fills, trips: trips)
        XCTAssertEqual(intervals.count, 7)
        let deviation = try XCTUnwrap(FillUpIntervalCalibrator.recentDeviation(intervals))
        XCTAssertEqual(deviation.intervalCount, FillUpIntervalCalibrator.deviationWindow)
        XCTAssertEqual(deviation.percent, 0, accuracy: 0.001, "Old 40 L outliers fall out of the window")
    }

    func testRatioOutsideRangeIsIgnoredForBias() {
        let intervals = FillUpIntervalCalibrator.intervals(
            fills: [fill(0, 40), fill(6, 30)],
            trips: [trip(2, km: 400, estimated: 5)]
        )
        XCTAssertTrue(FillUpIntervalCalibrator.calibrationIntervals(intervals).isEmpty)
        XCTAssertNil(FillUpIntervalCalibrator.combinedBiasLog(tripLogs: [], intervals: intervals))
    }

    @MainActor
    func testRecordsComeFromFuelExpensesWithVolumeOnly() throws {
        let (container, vehicle) = try InMemoryStoreFixtures.fillUps()
        let context = container.mainContext
        context.insert(VehicleExpense(category: .fuel, amount: 900, occurredAt: InMemoryStoreFixtures.now, vehicle: vehicle))
        context.insert(VehicleExpense(category: .service, amount: 3_000, occurredAt: InMemoryStoreFixtures.now, vehicle: vehicle, fuelVolume: 10))
        try context.save()

        let records = FillUpIntervalCalibrator.records(vehicleID: vehicle.id, in: context)
        XCTAssertEqual(records.fills.map(\.volume), [40, 33, 29])
        XCTAssertTrue(records.fills.allSatisfy(\.isFull))
        XCTAssertEqual(records.trips.count, 6)

        let intervals = FillUpIntervalCalibrator.intervals(fills: records.fills, trips: records.trips)
        XCTAssertEqual(intervals.map(\.km), [450, 400])
        XCTAssertEqual(intervals.map { ($0.measuredPer100 * 100).rounded() / 100 }, [7.33, 7.25])
    }

    @MainActor
    func testRecordsIgnoreOtherVehicles() throws {
        let (container, _) = try InMemoryStoreFixtures.fillUps()
        let records = FillUpIntervalCalibrator.records(vehicleID: UUID(), in: container.mainContext)
        XCTAssertTrue(records.fills.isEmpty)
        XCTAssertTrue(records.trips.isEmpty)
    }
}

final class FuelTankLevelEstimatorTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_790_000_000)

    private func fill(_ hours: Double, _ litres: Double, full: Bool = true) -> FillUpRecord {
        FillUpRecord(date: origin.addingTimeInterval(hours * 3_600), volume: litres, isFull: full, amount: 0)
    }

    private func trip(_ hours: Double, km: Double, estimated: Double? = nil) -> TripFuelSlice {
        TripFuelSlice(date: origin.addingTimeInterval(hours * 3_600), distanceMeters: km * 1_000, estimatedVolume: estimated)
    }

    func testNoCapacityOrNoFullFillHidesLevel() {
        XCTAssertNil(FuelTankLevelEstimator.estimate(capacity: nil, fills: [fill(0, 40)], trips: [], consumptionPer100: 7))
        XCTAssertNil(FuelTankLevelEstimator.estimate(capacity: 0, fills: [fill(0, 40)], trips: [], consumptionPer100: 7))
        XCTAssertNil(FuelTankLevelEstimator.estimate(capacity: 50, fills: [fill(0, 20, full: false)], trips: [], consumptionPer100: 7))
    }

    func testFullFillStartsAtCapacityAndSubtractsSettingConsumption() throws {
        let level = try XCTUnwrap(FuelTankLevelEstimator.estimate(
            capacity: 50,
            fills: [fill(0, 40)],
            trips: [trip(-5, km: 500), trip(2, km: 100), trip(4, km: 100)],
            consumptionPer100: 7
        ))
        XCTAssertEqual(level.litres, 36, accuracy: 0.001, "Trips before the full fill do not count")
        XCTAssertEqual(level.rangeKm ?? 0, 36 / 7 * 100, accuracy: 0.01)
        XCTAssertEqual(level.basis, .setting)
        XCTAssertEqual(level.fraction, 0.72, accuracy: 0.0001)
    }

    func testTripEstimateWinsOverConsumptionSetting() throws {
        let level = try XCTUnwrap(FuelTankLevelEstimator.estimate(
            capacity: 50,
            fills: [fill(0, 40)],
            trips: [trip(1, km: 100, estimated: 9)],
            consumptionPer100: 7
        ))
        XCTAssertEqual(level.litres, 41, accuracy: 0.001)
    }

    func testMeasuredIntervalSwitchesBasis() throws {
        let interval = FillUpInterval(start: origin.addingTimeInterval(-86_400 * 7), end: origin, litres: 30, km: 400, estimatedLitres: nil)
        let level = try XCTUnwrap(FuelTankLevelEstimator.estimate(
            capacity: 50,
            fills: [fill(0, 40)],
            trips: [trip(1, km: 200)],
            consumptionPer100: 5,
            intervals: [interval]
        ))
        XCTAssertEqual(level.basis, .measured)
        XCTAssertEqual(level.litres, 35, accuracy: 0.001)
    }

    func testPartialFillAfterFullIsClampedToCapacityAndFloorIsZero() throws {
        let topped = try XCTUnwrap(FuelTankLevelEstimator.estimate(
            capacity: 50,
            fills: [fill(0, 40), fill(2, 30, full: false)],
            trips: [trip(1, km: 100)],
            consumptionPer100: 7
        ))
        XCTAssertEqual(topped.litres, 50, accuracy: 0.001)

        let empty = try XCTUnwrap(FuelTankLevelEstimator.estimate(
            capacity: 50,
            fills: [fill(0, 40)],
            trips: [trip(1, km: 2_000)],
            consumptionPer100: 7
        ))
        XCTAssertEqual(empty.litres, 0)
        XCTAssertTrue(FuelTankLevelEstimator.isLow(empty))
    }

    func testLowFuelThreshold() {
        let low = FuelTankLevel(litres: 7, capacity: 50, rangeKm: 100, lastFullFill: origin, basis: .setting)
        let fine = FuelTankLevel(litres: 8, capacity: 50, rangeKm: 110, lastFullFill: origin, basis: .setting)
        XCTAssertTrue(FuelTankLevelEstimator.isLow(low))
        XCTAssertFalse(FuelTankLevelEstimator.isLow(fine))
    }

    func testConsumedSinceLastFullWithoutTankSize() throws {
        let consumed = try XCTUnwrap(FuelTankLevelEstimator.consumedSinceLastFull(
            fills: [fill(0, 40), fill(10, 30), fill(20, 10, full: false)],
            trips: [trip(5, km: 300), trip(12, km: 100), trip(22, km: 100, estimated: 8)],
            consumptionPer100: 6
        ))
        XCTAssertEqual(consumed.since, origin.addingTimeInterval(10 * 3_600))
        XCTAssertEqual(consumed.litres, 14, accuracy: 0.001)
        XCTAssertNil(FuelTankLevelEstimator.consumedSinceLastFull(fills: [fill(0, 10, full: false)], trips: [], consumptionPer100: 6))
    }

    @MainActor
    func testFixtureScenarioLevelAndRange() throws {
        let (container, vehicle) = try InMemoryStoreFixtures.fillUps()
        let records = FillUpIntervalCalibrator.records(vehicleID: vehicle.id, in: container.mainContext)
        let intervals = FillUpIntervalCalibrator.intervals(fills: records.fills, trips: records.trips)
        let level = try XCTUnwrap(FuelTankLevelEstimator.estimate(
            capacity: vehicle.fuelTankCapacityLitres,
            fills: records.fills,
            trips: records.trips,
            consumptionPer100: vehicle.consumption,
            intervals: intervals
        ))
        XCTAssertEqual(level.basis, .measured)
        XCTAssertEqual(level.litres, 50 - 120 * 7.25 / 100, accuracy: 0.01)
        XCTAssertEqual(level.rangeKm ?? 0, level.litres / 7.25 * 100, accuracy: 0.1)
        XCTAssertFalse(FuelTankLevelEstimator.isLow(level))
    }
}
