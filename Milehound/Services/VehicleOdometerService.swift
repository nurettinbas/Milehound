import Foundation
import SwiftData

/// Reading captured before a trip's distance, start, or vehicle changes.
struct TripOdometerSnapshot: Equatable, Sendable {
    var meters: Double
    var startedAt: Date
    var vehicleID: UUID?
    /// Metres this trip had put on the odometer. Nil = decide from `startedAt` alone.
    var countedMeters: Double?
}

/// Keeps `VehicleProfile.currentOdometerKm` equal to the last typed reading plus later trips.
/// A trip counts only when it has a vehicle. A trip already under way when the reading was typed
/// counts from that moment on.
enum VehicleOdometerService {
    static let readingRange = 0...2_000_000

    static func parseReading(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 7,
              trimmed.allSatisfy(\.isNumber),
              let value = Int(trimmed),
              readingRange.contains(value)
        else { return nil }
        return value
    }

    /// Copies an existing reading into the anchor once. Does not add trips that already happened.
    static func backfillAnchorsIfNeeded(in context: ModelContext, now: Date = Date()) {
        let vehicles = (try? context.fetch(FetchDescriptor<VehicleProfile>())) ?? []
        var changed = false
        for vehicle in vehicles where vehicle.odometerAnchorKm == nil && vehicle.currentOdometerKm != nil {
            vehicle.odometerAnchorKm = vehicle.currentOdometerKm
            vehicle.odometerAnchorAt = now
            vehicle.odometerTripMetersSinceAnchor = 0
            changed = true
        }
        guard changed else { return }
        try? context.save()
    }

    static func snapshot(of trip: Trip, in context: ModelContext) -> TripOdometerSnapshot {
        TripOdometerSnapshot(
            meters: trip.distanceMeters,
            startedAt: trip.startedAt,
            vehicleID: trip.vehicleID,
            countedMeters: vehicle(for: trip.vehicleID, in: context).map { countedMeters(of: trip, on: $0) }
        )
    }

    static func tripAdded(_ trip: Trip, in context: ModelContext) {
        guard let vehicle = vehicle(for: trip.vehicleID, in: context) else { return }
        apply(meters: countedMeters(of: trip, on: vehicle), to: vehicle)
    }

    /// The user deleted a trip that should not count. Automatic history cleanup must not call this:
    /// the car still drove those kilometres.
    static func tripRemoved(_ trip: Trip, in context: ModelContext) {
        guard let vehicle = vehicle(for: trip.vehicleID, in: context) else { return }
        apply(meters: -countedMeters(of: trip, on: vehicle), to: vehicle)
    }

    static func tripUpdated(_ trip: Trip, previous: TripOdometerSnapshot, in context: ModelContext) {
        let current = vehicle(for: trip.vehicleID, in: context)
        let added = current.map { countedMeters(of: trip, on: $0) } ?? 0
        guard let old = vehicle(for: previous.vehicleID, in: context) else {
            if let current { apply(meters: added, to: current) }
            return
        }
        let removed = previous.countedMeters ?? {
            guard let anchorAt = old.odometerAnchorAt, previous.startedAt >= anchorAt else { return 0 }
            return max(0, previous.meters)
        }()
        if let current, current.id == old.id {
            apply(meters: added - removed, to: current)
            return
        }
        apply(meters: -removed, to: old)
        if let current { apply(meters: added, to: current) }
    }

    /// Metres the given trips put on each vehicle. Read this before a merge deletes them.
    static func countedMetersByVehicle(_ trips: [Trip], in context: ModelContext) -> [UUID: Double] {
        var result: [UUID: Double] = [:]
        for (vehicleID, group) in Dictionary(grouping: trips, by: \.vehicleID) {
            guard let vehicleID, let vehicle = vehicle(for: vehicleID, in: context) else { continue }
            result[vehicleID] = group.reduce(0) { $0 + countedMeters(of: $1, on: vehicle) }
        }
        return result
    }

    /// Swaps the merged legs' share for the merged trip's share. Not a full recompute: trips that
    /// history cleanup already deleted would drop out of the sum.
    static func tripsMerged(into merged: Trip, previouslyCounted: [UUID: Double], in context: ModelContext) {
        var affected = Set(previouslyCounted.keys)
        if let mergedVehicleID = merged.vehicleID { affected.insert(mergedVehicleID) }
        for id in affected {
            guard let vehicle = vehicle(for: id, in: context) else { continue }
            let added = merged.vehicleID == id ? countedMeters(of: merged, on: vehicle) : 0
            apply(meters: added - (previouslyCounted[id] ?? 0), to: vehicle)
        }
    }

    /// Manual reading wins. Kilometres driven before it are left out; later ones add on top.
    static func setReading(km: Int, at date: Date = Date(), vehicle: VehicleProfile, in context: ModelContext) {
        guard readingRange.contains(km) else { return }
        vehicle.odometerAnchorKm = km
        vehicle.odometerAnchorAt = date
        recompute(vehicle, in: context)
    }

    static func clearReading(_ vehicle: VehicleProfile) {
        vehicle.odometerAnchorKm = nil
        vehicle.odometerAnchorAt = nil
        vehicle.odometerTripMetersSinceAnchor = nil
        vehicle.currentOdometerKm = nil
    }

    /// Full sum of this vehicle's finished trips. Used when the anchor changes.
    /// A trip still recording is added once, when it is saved.
    static func recompute(_ vehicle: VehicleProfile, in context: ModelContext) {
        guard vehicle.odometerAnchorAt != nil, vehicle.odometerAnchorKm != nil else {
            vehicle.odometerTripMetersSinceAnchor = nil
            return
        }
        let vehicleID = vehicle.id
        let trips = (try? context.fetch(FetchDescriptor<Trip>(
            predicate: #Predicate { $0.vehicleID == vehicleID && $0.endedAt != nil }
        ))) ?? []
        var meters = 0.0
        for trip in trips {
            meters += countedMeters(of: trip, on: vehicle)
        }
        vehicle.odometerTripMetersSinceAnchor = meters
        publish(vehicle)
    }

    /// All of a trip that started after the reading, none of one that ended before it. For a trip
    /// in between, the share of its GPS path driven after the reading.
    private static func countedMeters(of trip: Trip, on vehicle: VehicleProfile) -> Double {
        guard let anchorAt = vehicle.odometerAnchorAt, vehicle.odometerAnchorKm != nil else { return 0 }
        let total = max(0, trip.distanceMeters)
        if trip.startedAt >= anchorAt { return total }
        if let endedAt = trip.endedAt, endedAt <= anchorAt { return 0 }
        guard total > 0 else { return 0 }

        let points = trip.sortedPoints
        var path = 0.0
        var pathAfterReading = 0.0
        for (previous, point) in zip(points, points.dropFirst()) {
            let step = point.location.distance(from: previous.location)
            path += step
            if previous.timestamp >= anchorAt { pathAfterReading += step }
        }
        guard path > 0 else { return 0 }
        return total * pathAfterReading / path
    }

    private static func apply(meters: Double, to vehicle: VehicleProfile) {
        guard vehicle.odometerAnchorAt != nil, vehicle.odometerAnchorKm != nil, meters != 0 else { return }
        let next = max(0, (vehicle.odometerTripMetersSinceAnchor ?? 0) + meters)
        vehicle.odometerTripMetersSinceAnchor = next
        publish(vehicle)
    }

    private static func publish(_ vehicle: VehicleProfile) {
        guard let anchor = vehicle.odometerAnchorKm else {
            vehicle.currentOdometerKm = nil
            return
        }
        let meters = max(0, vehicle.odometerTripMetersSinceAnchor ?? 0)
        vehicle.odometerTripMetersSinceAnchor = meters
        vehicle.currentOdometerKm = anchor + Int((meters / 1000).rounded(.down))
    }

    private static func vehicle(for id: UUID?, in context: ModelContext) -> VehicleProfile? {
        guard let id else { return nil }
        return VehicleResolver.vehicle(withID: id, in: context)
    }
}
