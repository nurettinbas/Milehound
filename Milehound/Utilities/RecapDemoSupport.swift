#if DEBUG
import Foundation
import SwiftData

/// `-milehound.recapDemo`: two deterministic years of trips and the Recap tab opened with real motion.
/// UI tests switch motion off, so the opening can only be watched here. Use a throwaway simulator:
/// the trips go into the app's normal store, and only when it is empty.
enum RecapDemoSupport {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-milehound.recapDemo")
    }

    @MainActor
    static func prepareIfNeeded(container: ModelContainer) {
        guard isEnabled else { return }
        let settings = AppSettings.shared
        settings.completeOnboarding()
        settings.skipCarSetup()
        DrivingSafetyNoticePolicy().markShown()
        let context = container.mainContext
        if ((try? context.fetchCount(FetchDescriptor<Trip>())) ?? 0) == 0 {
            insertYears(in: context)
            try? context.save()
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            restoreEndpoints(in: context)
            // Unlock celebrations would cover the opening.
            _ = AchievementEvaluator.replayUnlockCelebrationsIfNeeded(in: context)
            AchievementEvaluator.markSeen(AchievementEvaluator.displays(in: context).map(\.id), in: context)
            TabSelection.shared.selectedTab = .year
        }
    }

    /// Demo trips have no GPS points, so the launch backfill clears their endpoints.
    @MainActor
    private static func restoreEndpoints(in context: ModelContext) {
        let byName = Dictionary(uniqueKeysWithValues: cities.map { ($0.name, $0) })
        for trip in (try? context.fetch(FetchDescriptor<Trip>())) ?? [] {
            if let city = trip.startLocality.flatMap({ byName[$0] }) {
                (trip.startLatitude, trip.startLongitude) = (city.latitude, city.longitude)
            }
            if let city = trip.endLocality.flatMap({ byName[$0] }) {
                (trip.endLatitude, trip.endLongitude) = (city.latitude, city.longitude)
            }
        }
        try? context.save()
    }

    private struct City {
        let name: String
        let latitude: Double
        let longitude: Double
    }

    private static let cities = [
        City(name: "Istanbul", latitude: 41.01, longitude: 28.98),
        City(name: "Bursa", latitude: 40.19, longitude: 29.06),
        City(name: "Izmir", latitude: 38.42, longitude: 27.14),
        City(name: "Ankara", latitude: 39.93, longitude: 32.86),
        City(name: "Eskisehir", latitude: 39.77, longitude: 30.52),
        City(name: "Canakkale", latitude: 40.15, longitude: 26.41),
        City(name: "Antalya", latitude: 36.90, longitude: 30.70),
        City(name: "Bolu", latitude: 40.73, longitude: 31.61),
    ]

    @MainActor
    static func insertYears(in context: ModelContext, now: Date = Date(), calendar: Calendar = .current) {
        let vehicle = VehicleProfile(name: "Demo", consumption: 7, isDefault: true)
        context.insert(vehicle)
        let year = calendar.component(.year, from: now)
        for (offset, scale) in [(-1, 0.8), (0, 1.0)] {
            for month in 1...12 {
                for slot in 0..<6 {
                    let seed = month * 7 + slot * 5
                    guard let start = calendar.date(from: DateComponents(
                        year: year + offset, month: month, day: 2 + slot * 4, hour: 8 + seed % 11
                    )), start < now else { continue }
                    let from = cities[slot < 4 ? 0 : seed % cities.count]
                    let to = cities[slot < 3 ? 1 : (seed + 3) % cities.count]
                    let km = (18 + Double(seed % 9) * 14 + (month == 7 ? 120 : 0)) * scale
                    let trip = Trip(
                        startedAt: start,
                        endedAt: start.addingTimeInterval(km * 62),
                        distanceMeters: km * 1_000,
                        geocodeStatus: .complete,
                        maxSpeedMps: 24 + Double(seed % 10),
                        estimatedFuelCost: km * 3.6
                    )
                    trip.vehicleID = vehicle.id
                    (trip.startLocality, trip.startLatitude, trip.startLongitude) = (from.name, from.latitude, from.longitude)
                    (trip.endLocality, trip.endLatitude, trip.endLongitude) = (to.name, to.latitude, to.longitude)
                    (trip.startCountryCode, trip.endCountryCode) = ("TR", "TR")
                    trip.cruiseDurationSeconds = km * 50
                    trip.trackedDistanceMeters = trip.distanceMeters
                    trip.nightDistanceMeters = 0
                    let litres = km * (6.2 + Double(seed % 5) * 0.4) / 100
                    trip.dynamicFuelVolume = litres
                    trip.dynamicFuelRatePer100 = litres / km * 100
                    trip.dynamicFuelCost = litres * 50
                    trip.fuelEfficiencyScore = 70 + Double(seed % 20)
                    trip.fuelIdleVolume = litres * 0.06
                    trip.fuelTransientVolume = litres * 0.09
                    trip.fuelColdStartVolume = litres * 0.03
                    trip.fuelSpeedDeltaVolume = litres * 0.05
                    context.insert(trip)
                    TripRollupService.add(trip, in: context)
                }
                if let day = calendar.date(from: DateComponents(year: year + offset, month: month, day: 6, hour: 10)), day < now {
                    context.insert(VehicleExpense(category: .fuel, amount: (1_100 + Double(month * 5 % 7) * 130) * scale, occurredAt: day, vehicle: vehicle))
                }
            }
        }
    }
}
#endif
