#if DEBUG
import Foundation
import SwiftData

/// Shared records for the fuel and expense scenarios. UI test seeds (`-UITesting.fillUpSeed`,
/// `-UITesting.expenseQASeed`) and unit tests build the same store from here.
enum IntelligenceFixtures {
    static let expenseSeedVehicleID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000f2")!

    /// Three full fills with trips between them, then one more trip. 50 L tank, 7 L/100 km setting.
    /// Measured intervals: 40 L→33 L over 450 km and 29 L over 400 km.
    @MainActor
    @discardableResult
    static func insertFillUpScenario(
        in context: ModelContext,
        vehicleID: UUID = IntelligenceUITestSupport.fillUpSeedVehicleID,
        now: Date = Date()
    ) -> VehicleProfile {
        let day: TimeInterval = 86_400
        let vehicle = VehicleProfile(id: vehicleID, name: "Fuel Seed", consumption: 7, isDefault: true)
        vehicle.fuelTankCapacityLitres = 50
        context.insert(vehicle)

        let fills: [(daysAgo: Double, litres: Double, amount: Double)] = [(20, 40, 1_600), (12, 33, 1_350), (5, 29, 1_200)]
        for fill in fills {
            context.insert(VehicleExpense(
                category: .fuel,
                amount: fill.amount,
                occurredAt: now.addingTimeInterval(-fill.daysAgo * day),
                vehicle: vehicle,
                fuelVolume: fill.litres,
                isFullTank: true
            ))
        }

        let trips: [(daysAgo: Double, km: Double)] = [(18, 150), (16, 150), (14, 150), (10, 200), (7, 200), (2, 120)]
        for trip in trips {
            let start = now.addingTimeInterval(-trip.daysAgo * day)
            context.insert(Trip(
                startedAt: start,
                endedAt: start.addingTimeInterval(3_600),
                distanceMeters: trip.km * 1_000,
                vehicleID: vehicleID
            ))
        }
        return vehicle
    }

    static let commuteHomeID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000c1")!
    static let commuteWorkID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000c2")!

    /// Figures the commute scenario produces, so tests read them instead of repeating sums.
    struct CommuteScenario: Equatable {
        var march: MilehoundQueryMonth
        var february: MilehoundQueryMonth
        /// Home ↔ Work in March: 6 trips, 72 km, 360 cost.
        var marchCommuteTrips = 6
        var marchCommuteMeters: Double = 72_000
        var marchCommuteCost: Double = 360
        /// Home ↔ Work in February: 2 trips, 24 km, 110 cost.
        var februaryCommuteTrips = 2
        var februaryCommuteCost: Double = 110
        /// Business category in March (one trip, not between Home and Work).
        var marchBusinessTrips = 1
        var marchBusinessCost: Double = 150
        /// Every trip in March.
        var marchAllTrips = 8
        var marchAllCost: Double = 710
    }

    /// Home (a privacy zone) and Work, with commutes in the latest March and the February before
    /// it, one weekend trip, and one business trip. Rollups are written like the app writes them.
    @MainActor
    @discardableResult
    static func insertCommuteScenario(
        in context: ModelContext,
        now: Date = Date(),
        calendar: Calendar = .current,
        savesPlaces: Bool = true
    ) -> CommuteScenario {
        let home = (lat: 41.0000, lon: 29.0000)
        let work = (lat: 41.0500, lon: 29.0500)
        let beach = (lat: 41.2000, lon: 29.6000)
        if savesPlaces {
            context.insert(SavedPlace(id: commuteHomeID, name: "Home", latitude: home.lat, longitude: home.lon, kind: .home, isPrivacyZone: true))
            context.insert(SavedPlace(id: commuteWorkID, name: "Office", latitude: work.lat, longitude: work.lon, kind: .work))
        }
        let marchYear = NaturalDateVocabulary.latestYear(month: 3, now: now, calendar: calendar)
        let scenario = CommuteScenario(
            march: MilehoundQueryMonth(year: marchYear, month: 3),
            february: MilehoundQueryMonth(year: marchYear, month: 2)
        )

        func at(_ month: Int, _ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: marchYear, month: month, day: day, hour: hour)) ?? now
        }
        func insert(
            _ start: Date,
            from: (lat: Double, lon: Double),
            to: (lat: Double, lon: Double),
            km: Double,
            cost: Double,
            category: TripCategory = .personal
        ) {
            let trip = Trip(
                startedAt: start,
                endedAt: start.addingTimeInterval(1_800),
                distanceMeters: km * 1_000,
                category: category,
                estimatedFuelCost: cost
            )
            trip.startLatitude = from.lat
            trip.startLongitude = from.lon
            trip.endLatitude = to.lat
            trip.endLongitude = to.lon
            context.insert(trip)
            TripRollupService.add(trip, in: context)
        }

        for day in [2, 3, 4] {
            insert(at(3, day, 8), from: home, to: work, km: 12, cost: 60)
            insert(at(3, day, 18), from: work, to: home, km: 12, cost: 60)
        }
        insert(at(3, 7, 10), from: home, to: beach, km: 40, cost: 200)
        insert(at(3, 10, 14), from: work, to: beach, km: 30, cost: 150, category: .business)
        insert(at(2, 10, 8), from: home, to: work, km: 12, cost: 55)
        insert(at(2, 10, 18), from: work, to: home, km: 12, cost: 55)
        return scenario
    }

    /// This month: fuel, service, parking, accessory. Last month: fuel only.
    @MainActor
    @discardableResult
    static func insertExpenseScenario(
        in context: ModelContext,
        vehicleID: UUID = expenseSeedVehicleID,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> VehicleProfile {
        let vehicle = VehicleProfile(id: vehicleID, name: "Expense QA")
        context.insert(vehicle)
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let thisMonth = min(now, monthStart.addingTimeInterval(3_600))
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart

        let rows: [(VehicleExpenseCategory, Double, Date, Double?)] = [
            (.fuel, 2_000, thisMonth, 40),
            (.service, 3_500, thisMonth, nil),
            (.parking, 150, thisMonth, nil),
            (.accessory, 600, thisMonth, nil),
            (.fuel, 1_800, lastMonth.addingTimeInterval(86_400), 36),
        ]
        for (category, amount, date, litres) in rows {
            context.insert(VehicleExpense(
                category: category,
                amount: amount,
                occurredAt: date,
                vehicle: vehicle,
                fuelVolume: litres
            ))
        }
        return vehicle
    }
}
#endif
