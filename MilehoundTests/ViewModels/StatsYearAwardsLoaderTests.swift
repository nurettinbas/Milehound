import SwiftData
import XCTest
@testable import Milehound

@MainActor
final class StatsYearAwardsLoaderTests: XCTestCase {
    func testBuildsFromRollupsAndExpensesWithoutTrips() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let calendar = Calendar.current
        let day = calendar.date(from: DateComponents(year: 2026, month: 3, day: 12, hour: 12))!
        let otherDay = calendar.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 12))!
        let vehicle = VehicleProfile(name: "Year Car")
        context.insert(vehicle)

        let busy = TripDailyRollup(
            dayStart: calendar.startOfDay(for: day),
            categoryID: BuiltInCategory.personalID.uuidString,
            vehicleKey: vehicle.id.uuidString
        )
        busy.distanceMeters = 80_000
        busy.nightDistanceMeters = 20_000
        busy.trackedDistanceMeters = 80_000
        busy.tripCount = 2
        busy.duration = 5_400
        context.insert(busy)

        let quiet = TripDailyRollup(
            dayStart: calendar.startOfDay(for: otherDay),
            categoryID: BuiltInCategory.personalID.uuidString,
            vehicleKey: vehicle.id.uuidString
        )
        quiet.distanceMeters = 10_000
        quiet.nightDistanceMeters = 0
        quiet.trackedDistanceMeters = 10_000
        quiet.tripCount = 1
        quiet.duration = 1_800
        context.insert(quiet)

        context.insert(VehicleExpense(
            category: .fuel,
            amount: 400,
            occurredAt: day,
            vehicle: vehicle
        ))
        let marchStart = calendar.date(from: DateComponents(year: 2026, month: 3, day: 1))!
        context.insert(VehicleExpense(
            category: .service,
            amount: 900,
            occurredAt: marchStart.addingTimeInterval(5 * 86_400),
            vehicle: vehicle
        ))
        try context.save()

        let trips = try context.fetch(FetchDescriptor<Trip>())
        XCTAssertTrue(trips.isEmpty, "year awards must not require Trip rows")

        let loader = StatsYearAwardsLoader(modelContainer: container)
        let snap = await loader.snapshot(
            for: StatsYearAwardsRequest(storeVersion: 1, year: 2026)
        )

        XCTAssertEqual(snap.totalDistanceMeters, 90_000, accuracy: 0.1)
        XCTAssertEqual(snap.tripCount, 3)
        XCTAssertEqual(snap.duration, 7_200, accuracy: 0.1)
        XCTAssertEqual(snap.activeDays, 2)
        XCTAssertEqual(snap.averageTripMeters, 30_000, accuracy: 0.1)
        XCTAssertEqual(snap.busiestDayMeters, 80_000, accuracy: 0.1)
        XCTAssertEqual(snap.totalExpenses, 1_300, accuracy: 0.01)
        XCTAssertEqual(snap.monthlyDistances.count, 1)
    }

    func testIgnoresOtherYears() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let calendar = Calendar.current
        let lastYear = calendar.date(from: DateComponents(year: 2025, month: 6, day: 15, hour: 12))!
        let rollup = TripDailyRollup(
            dayStart: lastYear,
            categoryID: BuiltInCategory.personalID.uuidString,
            vehicleKey: ""
        )
        rollup.distanceMeters = 50_000
        rollup.trackedDistanceMeters = 50_000
        context.insert(rollup)
        try context.save()

        let loader = StatsYearAwardsLoader(modelContainer: container)
        let snap = await loader.snapshot(
            for: StatsYearAwardsRequest(storeVersion: 1, year: 2026)
        )
        XCTAssertEqual(snap.totalDistanceMeters, 0, accuracy: 0.1)
        XCTAssertFalse(snap.hasData)
    }

    /// Two vehicles on one day are one driven day, and that day's distances add up.
    func testSameDayRollupsCountAsOneDrivenDay() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        insertRollup(in: container.mainContext, year: 2026, month: 5, day: 4, meters: 30_000, vehicleKey: "a")
        insertRollup(in: container.mainContext, year: 2026, month: 5, day: 4, meters: 20_000, vehicleKey: "b")
        try container.mainContext.save()

        let snap = await snapshot(container, year: 2026)
        XCTAssertEqual(snap.activeDays, 1)
        XCTAssertEqual(snap.busiestDayMeters, 50_000, accuracy: 0.1)
    }

    func testNewYearsDayBelongsOnlyToItsOwnYear() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        insertRollup(in: container.mainContext, year: 2024, month: 12, day: 31, meters: 10_000)
        insertRollup(in: container.mainContext, year: 2025, month: 1, day: 1, meters: 70_000)
        try container.mainContext.save()

        let snap = await snapshot(container, year: 2024)
        XCTAssertEqual(snap.totalDistanceMeters, 10_000, accuracy: 0.1)
    }

    func testFinishedYearComparesWithTheWholeYearBefore() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        insertRollup(in: container.mainContext, year: 2023, month: 1, day: 1, meters: 80_000)
        insertRollup(in: container.mainContext, year: 2023, month: 12, day: 31, meters: 120_000)
        insertRollup(in: container.mainContext, year: 2024, month: 6, day: 1, meters: 250_000)
        try container.mainContext.save()

        let snap = await snapshot(container, year: 2024)
        XCTAssertEqual(snap.previousDistanceMeters, 200_000, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(snap.changeFromPreviousYear), 0.25, accuracy: 0.001)
    }

    /// The running year is compared up to the same calendar day, so January is not measured against a full year.
    func testRunningYearComparesUpToTheSameDay() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let calendar = Calendar.current
        let now = Date()
        let year = calendar.component(.year, from: now)
        let sameDay = try XCTUnwrap(calendar.date(byAdding: .year, value: -1, to: calendar.startOfDay(for: now)))
        let dayAfter = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: sameDay))
        insertRollup(in: container.mainContext, dayStart: sameDay, meters: 100_000)
        insertRollup(in: container.mainContext, dayStart: dayAfter, meters: 900_000)
        try container.mainContext.save()

        let snap = await snapshot(container, year: year)
        XCTAssertEqual(snap.previousDistanceMeters, 100_000, accuracy: 0.1)
    }

    func testChangeIsHiddenWhenItSaysNothing() {
        func change(_ current: Double, _ previous: Double) -> Double? {
            StatsYearAwardsSnapshot(year: 2026, totalDistanceMeters: current, previousDistanceMeters: previous)
                .changeFromPreviousYear
        }
        XCTAssertNil(change(500_000, 99_000), "last year too short")
        XCTAssertNil(change(0, 500_000), "nothing driven yet")
        XCTAssertNil(change(501_000, 500_000), "rounds to zero")
        XCTAssertNil(change(2_000_000, 100_000), "past tenfold")
        XCTAssertEqual(change(400_000, 500_000) ?? 0, -0.2, accuracy: 0.001)
    }

    private func snapshot(_ container: ModelContainer, year: Int) async -> StatsYearAwardsSnapshot {
        await StatsYearAwardsLoader(modelContainer: container)
            .snapshot(for: StatsYearAwardsRequest(storeVersion: 1, year: year))
    }

    private func insertRollup(
        in context: ModelContext, year: Int, month: Int, day: Int, meters: Double, vehicleKey: String = ""
    ) {
        let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!
        insertRollup(in: context, dayStart: date, meters: meters, vehicleKey: vehicleKey)
    }

    private func insertRollup(in context: ModelContext, dayStart: Date, meters: Double, vehicleKey: String = "") {
        let rollup = TripDailyRollup(
            dayStart: dayStart,
            categoryID: BuiltInCategory.personalID.uuidString,
            vehicleKey: vehicleKey
        )
        rollup.distanceMeters = meters
        rollup.trackedDistanceMeters = meters
        rollup.tripCount = 1
        context.insert(rollup)
    }

    func testAwardsTotalsStayTheSameWhenCategoryIsHgsParkingOrMtv() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let calendar = Calendar.current
        let day = calendar.date(from: DateComponents(year: 2026, month: 4, day: 8, hour: 12))!
        let vehicle = VehicleProfile(name: "Toll Awards")
        context.insert(vehicle)
        context.insert(VehicleExpense(category: .fuel, amount: 100, occurredAt: day, vehicle: vehicle))
        context.insert(VehicleExpense(category: .hgs, amount: 20, occurredAt: day.addingTimeInterval(60), vehicle: vehicle))
        context.insert(VehicleExpense(category: .parking, amount: 30, occurredAt: day.addingTimeInterval(120), vehicle: vehicle))
        context.insert(VehicleExpense(category: .mtv, amount: 50, occurredAt: day.addingTimeInterval(180), vehicle: vehicle))
        try context.save()

        let loader = StatsYearAwardsLoader(modelContainer: container)
        let snap = await loader.snapshot(for: StatsYearAwardsRequest(storeVersion: 1, year: 2026))
        XCTAssertEqual(snap.totalExpenses, 200, accuracy: 0.01)
    }
}

@MainActor
final class VehicleCostCompareSnapshotTests: XCTestCase {
    func testPreviousTotalUsesCompareWindowNotCurrentMonth() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let vehicle = VehicleProfile(name: "MoM Car")
        context.insert(vehicle)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let currentStart = calendar.date(from: DateComponents(year: 2026, month: 9, day: 1))!
        let previousStart = calendar.date(from: DateComponents(year: 2026, month: 8, day: 1))!
        let compareEnd = calendar.date(from: DateComponents(year: 2026, month: 8, day: 5))!
        let periodEnd = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!

        context.insert(VehicleExpense(
            category: .fuel,
            amount: 100,
            occurredAt: currentStart.addingTimeInterval(86_400),
            vehicle: vehicle
        ))
        context.insert(VehicleExpense(
            category: .fuel,
            amount: 40,
            occurredAt: previousStart.addingTimeInterval(86_400),
            vehicle: vehicle
        ))
        context.insert(VehicleExpense(
            category: .fuel,
            amount: 999,
            occurredAt: calendar.date(from: DateComponents(year: 2026, month: 8, day: 20))!,
            vehicle: vehicle
        ))
        try context.save()

        let loader = VehicleCostSnapshotLoader(modelContainer: container)
        let snap = await loader.snapshot(
            for: VehicleCostSnapshotRequest(
                storeVersion: 1,
                periodStart: currentStart,
                periodEnd: periodEnd,
                selectedVehicleID: nil,
                compareStart: previousStart,
                compareEnd: compareEnd
            )
        )

        XCTAssertEqual(snap.total, 100, accuracy: 0.01)
        XCTAssertEqual(snap.previousTotal, 40, accuracy: 0.01)
        XCTAssertEqual(snap.compareSeeds.count, 1)
        XCTAssertEqual(snap.compareSeeds.first?.amount ?? 0, 100, accuracy: 0.01)
    }

    func testCompareSeedsSplitFuelAndServiceBuckets() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let vehicle = VehicleProfile(name: "Bucket Car")
        context.insert(vehicle)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let periodStart = calendar.date(from: DateComponents(year: 2026, month: 9, day: 1))!
        let periodEnd = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!

        context.insert(VehicleExpense(
            category: .fuel,
            amount: 80,
            occurredAt: periodStart.addingTimeInterval(86_400),
            vehicle: vehicle
        ))
        context.insert(VehicleExpense(
            category: .service,
            amount: 120,
            occurredAt: periodStart.addingTimeInterval(2 * 86_400),
            vehicle: vehicle
        ))
        try context.save()

        let loader = VehicleCostSnapshotLoader(modelContainer: container)
        let snap = await loader.snapshot(
            for: VehicleCostSnapshotRequest(
                storeVersion: 1,
                periodStart: periodStart,
                periodEnd: periodEnd,
                selectedVehicleID: nil
            )
        )

        let seed = try XCTUnwrap(snap.compareSeeds.first)
        XCTAssertEqual(seed.fuel, 80, accuracy: 0.01)
        XCTAssertEqual(seed.service, 120, accuracy: 0.01)
        XCTAssertEqual(seed.amount, 200, accuracy: 0.01)
        XCTAssertEqual(snap.fuelTotal, 80, accuracy: 0.01)
        XCTAssertEqual(snap.serviceTotal, 120, accuracy: 0.01)
    }

    func testCurrentWindowIsHalfOpenAtPeriodEnd() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let vehicle = VehicleProfile(name: "Boundary Car")
        context.insert(vehicle)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let periodStart = calendar.date(from: DateComponents(year: 2026, month: 9, day: 1))!
        let periodEnd = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!

        context.insert(VehicleExpense(
            category: .fuel,
            amount: 50,
            occurredAt: periodStart,
            vehicle: vehicle
        ))
        context.insert(VehicleExpense(
            category: .fuel,
            amount: 999,
            occurredAt: periodEnd,
            vehicle: vehicle
        ))
        try context.save()

        let loader = VehicleCostSnapshotLoader(modelContainer: container)
        let snap = await loader.snapshot(
            for: VehicleCostSnapshotRequest(
                storeVersion: 1,
                periodStart: periodStart,
                periodEnd: periodEnd,
                selectedVehicleID: nil
            )
        )

        XCTAssertEqual(snap.total, 50, accuracy: 0.01)
        XCTAssertEqual(snap.fuelTotal, 50, accuracy: 0.01)
    }
}
