import Foundation

/// Estimated fuel left since the last full fill. Never shown without a tank size and a full fill.
struct FuelTankLevel: Sendable, Equatable {
    enum Basis: Sendable, Equatable {
        /// Consumption from measured fill-up intervals.
        case measured
        /// Vehicle consumption setting (no measured interval yet).
        case setting
    }

    var litres: Double
    var capacity: Double
    var rangeKm: Double?
    var lastFullFill: Date
    var basis: Basis

    var fraction: Double { capacity > 0 ? min(1, max(0, litres / capacity)) : 0 }
}

enum FuelTankLevelEstimator {
    static let lowFuelFraction = 0.15

    static func estimate(
        capacity: Double?,
        fills: [FillUpRecord],
        trips: [TripFuelSlice],
        consumptionPer100: Double,
        intervals: [FillUpInterval] = []
    ) -> FuelTankLevel? {
        guard let capacity, capacity > 0 else { return nil }
        let sortedFills = fills.sorted { $0.date < $1.date }
        guard let lastFull = sortedFills.last(where: \.isFull) else { return nil }

        let measuredPer100 = intervals.last?.measuredPer100
        let per100 = measuredPer100 ?? consumptionPer100
        enum Event { case fill(Double), drive(Double) }
        var events: [(Date, Event)] = sortedFills
            .filter { $0.date > lastFull.date }
            .map { ($0.date, .fill($0.volume)) }
        for trip in trips where trip.date > lastFull.date {
            let litres = trip.estimatedVolume ?? (per100 > 0 ? trip.distanceMeters / 1_000 * per100 / 100 : 0)
            events.append((trip.date, .drive(litres)))
        }
        events.sort { $0.0 < $1.0 }

        var level = capacity
        for (_, event) in events {
            switch event {
            case .fill(let volume): level = min(capacity, level + volume)
            case .drive(let litres): level = max(0, level - litres)
            }
        }
        let range: Double? = per100 > 0 ? level / per100 * 100 : nil
        return FuelTankLevel(
            litres: level,
            capacity: capacity,
            rangeKm: range,
            lastFullFill: lastFull.date,
            basis: measuredPer100 == nil ? .setting : .measured
        )
    }

    /// Litres burned since the last full fill, for vehicles without a tank size.
    static func consumedSinceLastFull(
        fills: [FillUpRecord],
        trips: [TripFuelSlice],
        consumptionPer100: Double,
        intervals: [FillUpInterval] = []
    ) -> (litres: Double, since: Date)? {
        guard let lastFull = fills.filter(\.isFull).max(by: { $0.date < $1.date }) else { return nil }
        let per100 = intervals.last?.measuredPer100 ?? consumptionPer100
        let litres = trips
            .filter { $0.date > lastFull.date }
            .reduce(0) { total, trip in
                total + (trip.estimatedVolume ?? (per100 > 0 ? trip.distanceMeters / 1_000 * per100 / 100 : 0))
            }
        return (litres, lastFull.date)
    }

    static func isLow(_ level: FuelTankLevel) -> Bool {
        level.fraction < lowFuelFraction
    }
}
