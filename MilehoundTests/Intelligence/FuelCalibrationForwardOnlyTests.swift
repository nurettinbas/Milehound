import SwiftData
import XCTest
@testable import Milehound

/// A fill-up teaches the vehicle's calibration. Finished trips keep the estimate they were saved with.
@MainActor
final class FuelCalibrationForwardOnlyTests: XCTestCase {
    private func setVolumes(_ litresPerKm: Double, bias: Double?, in context: ModelContext) throws -> [Trip] {
        let trips = try context.fetch(FetchDescriptor<Trip>(sortBy: [SortDescriptor(\.startedAt)]))
        for trip in trips {
            trip.dynamicFuelVolume = trip.distanceMeters / 1_000 * litresPerKm
            trip.dynamicFuelCost = 100
            trip.fuelCalibrationBias = bias
        }
        try context.save()
        return trips
    }

    private func calibration(_ vehicleID: UUID, in container: ModelContainer) throws -> VehicleFuelCalibration? {
        try ModelContext(container).fetch(FetchDescriptor<VehicleFuelCalibration>()).first { $0.vehicleID == vehicleID }
    }

    /// The test holds the main thread the whole time, so the work can only finish off it.
    func testScheduledRebuildFinishesWhileMainThreadIsBusyAndLeavesTripsAlone() throws {
        let (container, vehicle) = try InMemoryStoreFixtures.fillUps()
        let vehicleID = vehicle.id
        let trips = try setVolumes(0.06, bias: 1, in: container.mainContext)
        let before = trips.map(\.dynamicFuelVolume)

        TripFuelRecomputeScheduler(container: { container }).schedule(vehicleID: vehicleID)
        let deadline = Date().addingTimeInterval(20)
        var learned: VehicleFuelCalibration?
        while learned == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
            learned = try calibration(vehicleID, in: container)
        }

        XCTAssertGreaterThan(try XCTUnwrap(learned, "The rebuild waited for the main thread").bias, 1.1)
        let after = try ModelContext(container).fetch(FetchDescriptor<Trip>(sortBy: [SortDescriptor(\.startedAt)]))
        XCTAssertEqual(after.map(\.dynamicFuelVolume), before)
        XCTAssertTrue(after.allSatisfy { $0.dynamicFuelCost == 100 })
    }

    func testRequestDuringARunSchedulesOneMore() async throws {
        let (container, vehicle) = try InMemoryStoreFixtures.fillUps()
        let scheduler = TripFuelRecomputeScheduler(container: { container })
        let finished = expectation(description: "two runs")
        finished.expectedFulfillmentCount = 2
        scheduler.schedule(vehicleID: vehicle.id) { finished.fulfill() }
        scheduler.schedule(vehicleID: vehicle.id)
        scheduler.schedule(vehicleID: vehicle.id)
        await fulfillment(of: [finished], timeout: 20)
    }

    /// Trips saved under different biases describe the same raw estimate, so they teach the same bias.
    func testMixedTripBiasesTeachTheSameBias() throws {
        let (container, vehicle) = try InMemoryStoreFixtures.fillUps()
        let context = container.mainContext
        let trips = try setVolumes(0.06, bias: 1, in: context)
        TripFuelCalibrationService.rebuild(for: vehicle.id, in: context)
        let expected = try XCTUnwrap(context.fetch(FetchDescriptor<VehicleFuelCalibration>()).first).bias

        for trip in trips.suffix(3) {
            trip.dynamicFuelVolume = trip.distanceMeters / 1_000 * 0.06 * 1.2
            trip.fuelCalibrationBias = 1.2
        }
        TripFuelCalibrationService.rebuild(for: vehicle.id, in: context)
        TripFuelCalibrationService.rebuild(for: vehicle.id, in: context)
        let row = try XCTUnwrap(context.fetch(FetchDescriptor<VehicleFuelCalibration>()).first)
        XCTAssertEqual(row.bias, expected, accuracy: 0.0001)
    }

    /// Trips from before the field existed carry the bias the vehicle had at the first new rebuild.
    func testTripsWithoutStoredBiasUseTheBiasFromBeforeTheUpdate() throws {
        let (container, vehicle) = try InMemoryStoreFixtures.fillUps()
        let context = container.mainContext
        _ = try setVolumes(0.06 * 1.2, bias: nil, in: context)
        let row = VehicleFuelCalibration(vehicleID: vehicle.id)
        row.bias = 1.2
        row.acceptedCount = 6
        context.insert(row)
        try context.save()

        TripFuelCalibrationService.rebuild(for: vehicle.id, in: context)
        let first = row.bias
        XCTAssertEqual(row.legacyTripBias ?? 0, 1.2, accuracy: 0.0001)
        XCTAssertEqual(first, 62.0 / 51.0, accuracy: 0.01)
        TripFuelCalibrationService.rebuild(for: vehicle.id, in: context)
        XCTAssertEqual(row.bias, first, accuracy: 0.0001, "A second rebuild must not drift")
        XCTAssertEqual(row.legacyTripBias ?? 0, 1.2, accuracy: 0.0001)
    }

    func testNewEstimateStoresItsBiasAndOpeningTheTripLaterKeepsIt() throws {
        let container = try InMemoryStoreFixtures.empty()
        let context = container.mainContext
        let vehicle = VehicleProfile(name: "Forward", consumption: 7)
        context.insert(vehicle)
        let row = VehicleFuelCalibration(vehicleID: vehicle.id)
        row.bias = 1.2
        row.acceptedCount = 6
        context.insert(row)
        let start = InMemoryStoreFixtures.now
        let trip = Trip(startedAt: start, endedAt: start.addingTimeInterval(1_800), distanceMeters: 20_000,
                        fuelConsumptionPer100: 7, fuelUnitPrice: 50, vehicleID: vehicle.id, vehicle: vehicle)
        context.insert(trip)
        TripDerivedMetrics.recomputeFuel(for: trip, vehicle: vehicle)
        try context.save()
        XCTAssertEqual(trip.fuelCalibrationBias ?? 0, 1.2, accuracy: 0.0001)
        let volume = trip.dynamicFuelVolume

        row.bias = 0.8
        try context.save()
        XCTAssertFalse(TripDerivedMetrics.refreshPersistedFuel(for: trip, in: context))
        XCTAssertEqual(trip.dynamicFuelVolume, volume)
        XCTAssertEqual(trip.fuelCalibrationBias ?? 0, 1.2, accuracy: 0.0001)
    }

    func testBiasCountsOnlyAfterFiveAcceptedMeasurements() {
        XCTAssertEqual(FuelCalibrationSnapshot(bias: 1.2, acceptedCount: 4).appliedBias, 1)
        XCTAssertEqual(FuelCalibrationSnapshot(bias: 1.2, acceptedCount: 5).appliedBias, 1.2)
        XCTAssertEqual(FuelCalibrationSnapshot(bias: 2, acceptedCount: 5).appliedBias, 1.3)
    }
}
