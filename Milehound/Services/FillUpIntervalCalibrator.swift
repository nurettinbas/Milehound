import Foundation
import SwiftData

/// One fuel purchase with a volume. Built from `VehicleExpense` rows that have `fuelVolume`.
struct FillUpRecord: Sendable, Equatable {
    var date: Date
    var volume: Double
    var isFull: Bool
    var amount: Double
}

/// The part of a finished trip the fuel math needs. `estimatedVolume` is the GPS estimate.
struct TripFuelSlice: Sendable, Equatable {
    var date: Date
    var distanceMeters: Double
    var estimatedVolume: Double?
    /// Vehicle bias already inside `estimatedVolume`. Nil on trips estimated before it was stored.
    var appliedBias: Double? = nil
}

/// Fuel actually bought between two full fills, against the distance driven in that window.
struct FillUpInterval: Sendable, Equatable {
    var start: Date
    var end: Date
    var litres: Double
    var km: Double
    /// GPS estimate over the same trips. Nil when fewer than 80% of the kilometres have one.
    var estimatedLitres: Double?

    var measuredPer100: Double { litres / km * 100 }

    var estimatedPer100: Double? {
        guard let estimatedLitres, estimatedLitres > 0 else { return nil }
        return estimatedLitres / km * 100
    }

    /// Measured ÷ estimated. >1 means the car burns more than the estimate.
    var ratio: Double? {
        guard let estimatedLitres, estimatedLitres > 0 else { return nil }
        return litres / estimatedLitres
    }
}

enum FillUpIntervalCalibrator {
    static let minimumIntervalKm = 50.0
    static let minimumEstimateCoverage = 0.8
    static let ratioRange = 0.5...2.0
    static let plausiblePer100 = 1.5...40.0
    /// One interval counts as this many single-trip samples per 100 km, capped.
    static let maxIntervalWeight = 5.0

    static func intervals(fills: [FillUpRecord], trips: [TripFuelSlice]) -> [FillUpInterval] {
        let sortedFills = fills.filter { $0.volume > 0 }.sorted { $0.date < $1.date }
        let sortedTrips = trips.sorted { $0.date < $1.date }
        var result: [FillUpInterval] = []
        var lastFull: FillUpRecord?
        var litresSinceFull = 0.0
        for fill in sortedFills {
            guard let start = lastFull else {
                if fill.isFull { lastFull = fill }
                continue
            }
            litresSinceFull += fill.volume
            guard fill.isFull else { continue }
            let window = sortedTrips.filter { $0.date > start.date && $0.date <= fill.date }
            let km = window.reduce(0) { $0 + $1.distanceMeters } / 1_000
            let estimatedKm = window.filter { $0.estimatedVolume != nil }.reduce(0) { $0 + $1.distanceMeters } / 1_000
            let estimated = window.compactMap(\.estimatedVolume).reduce(0, +)
            let interval = FillUpInterval(
                start: start.date,
                end: fill.date,
                litres: litresSinceFull,
                km: km,
                estimatedLitres: km > 0 && estimatedKm / km >= minimumEstimateCoverage ? estimated : nil
            )
            if km >= minimumIntervalKm, plausiblePer100.contains(interval.measuredPer100) {
                result.append(interval)
            }
            lastFull = fill
            litresSinceFull = 0
        }
        return result
    }

    /// Intervals whose ratio is usable for the bias.
    static func calibrationIntervals(_ intervals: [FillUpInterval]) -> [FillUpInterval] {
        intervals.filter { interval in
            guard let ratio = interval.ratio else { return false }
            return ratioRange.contains(ratio)
        }
    }

    static func weight(of interval: FillUpInterval) -> Double {
        min(maxIntervalWeight, max(1, interval.km / 100))
    }

    /// Weighted mean of log(measured ÷ estimated) across trip samples (weight 1) and intervals.
    static func combinedBiasLog(tripLogs: [Double], intervals: [FillUpInterval]) -> Double? {
        let usable = calibrationIntervals(intervals)
        var weightSum = Double(tripLogs.count)
        var total = tripLogs.reduce(0, +)
        for interval in usable {
            guard let ratio = interval.ratio else { continue }
            let weight = weight(of: interval)
            total += log(ratio) * weight
            weightSum += weight
        }
        guard weightSum > 0 else { return nil }
        return total / weightSum
    }

    static let deviationMinimumIntervals = 2
    static let deviationWindow = 5

    /// Signed gap over the last few measured intervals: positive when the car burned more than estimated.
    /// Needs two intervals (three full fills) so one odd tank does not drive the line.
    static func recentDeviation(_ intervals: [FillUpInterval]) -> (percent: Double, intervalCount: Int)? {
        let usable = calibrationIntervals(intervals).suffix(deviationWindow)
        guard usable.count >= deviationMinimumIntervals else { return nil }
        let measured = usable.reduce(0) { $0 + $1.litres }
        let estimated = usable.reduce(0) { $0 + ($1.estimatedLitres ?? 0) }
        guard estimated > 0 else { return nil }
        return ((measured / estimated - 1) * 100, usable.count)
    }

    static func records(vehicleID: UUID, in context: ModelContext) -> (fills: [FillUpRecord], trips: [TripFuelSlice]) {
        let fuelRaw = VehicleExpenseCategory.fuel.rawValue
        let expenseDescriptor = FetchDescriptor<VehicleExpense>(
            predicate: #Predicate { $0.categoryRaw == fuelRaw && $0.fuelVolume != nil },
            sortBy: [SortDescriptor(\.occurredAt, order: .forward)]
        )
        let fills = ((try? context.fetch(expenseDescriptor)) ?? [])
            .filter { $0.vehicle?.id == vehicleID }
            .compactMap { expense -> FillUpRecord? in
                guard let volume = expense.fuelVolume, volume > 0 else { return nil }
                return FillUpRecord(
                    date: expense.occurredAt,
                    volume: volume,
                    isFull: expense.isFullTank ?? false,
                    amount: expense.amount
                )
            }
        guard let first = fills.first?.date else { return ([], []) }
        let tripDescriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.vehicleID == vehicleID && $0.endedAt != nil && $0.startedAt >= first },
            sortBy: [SortDescriptor(\.startedAt, order: .forward)]
        )
        let trips = ((try? context.fetch(tripDescriptor)) ?? []).map {
            TripFuelSlice(
                date: $0.startedAt,
                distanceMeters: $0.distanceMeters,
                estimatedVolume: $0.dynamicFuelVolume,
                appliedBias: $0.fuelCalibrationBias
            )
        }
        return (fills, trips)
    }
}
