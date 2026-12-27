import Foundation
import SwiftData

// MARK: - Snapshot

/// Explore, personal records, and fuel efficiency for the Recap tab.
/// Built off the main actor from `Trip` scalar fields and `TripDailyRollup`. GPS `points` are never faulted.
struct RecapInsightsSnapshot: Sendable, Equatable {
    let year: Int
    let explore: RecapExploreSummary
    let records: [RecapPersonalRecord]
    let fuel: RecapFuelSummary

    var hasData: Bool { explore.hasData || !records.isEmpty || fuel.hasData }

    static func empty(year: Int) -> RecapInsightsSnapshot {
        RecapInsightsSnapshot(year: year, explore: .empty, records: [], fuel: .empty)
    }
}

struct RecapExplorePlace: Sendable, Equatable, Identifiable {
    var id: String { name }
    let name: String
    let visits: Int
    /// Mean of the trip endpoints that resolved to this city. `nil` when no endpoint had coordinates.
    let latitude: Double?
    let longitude: Double?
    let countryCode: String?
    let firstVisit: Date
    /// No completed trip touched this city before the year started.
    let isNew: Bool
}

struct RecapExploreSummary: Sendable, Equatable {
    /// Most visited first.
    let places: [RecapExplorePlace]
    let countryCodes: [String]
    let newPlaceCount: Int

    var hasData: Bool { !places.isEmpty }
    var placeCount: Int { places.count }

    /// Places with coordinates, in first-visit order: the constellation path.
    var mappedPlaces: [RecapExplorePlace] {
        places
            .filter { $0.latitude != nil && $0.longitude != nil }
            .sorted { $0.firstVisit < $1.firstVisit }
    }

    static let empty = RecapExploreSummary(places: [], countryCodes: [], newPlaceCount: 0)
}

enum RecapRecordKind: String, Sendable, CaseIterable {
    case longestTrip
    case biggestDay
    case topSpeed
    case longestDrive
    case longestStreak
    case mostEfficient

    var systemImage: String {
        switch self {
        case .longestTrip: "road.lanes"
        case .biggestDay: "calendar.badge.clock"
        case .topSpeed: "gauge.with.dots.needle.67percent"
        case .longestDrive: "steeringwheel"
        case .longestStreak: "flame.fill"
        case .mostEfficient: "leaf.fill"
        }
    }
}

struct RecapPersonalRecord: Sendable, Equatable, Identifiable {
    var id: RecapRecordKind { kind }
    let kind: RecapRecordKind
    /// Metres, m/s, seconds, days, or a per-100 km rate, by `kind`.
    let value: Double
    let date: Date
    /// Start → end place, when the record is one trip.
    let route: String?
    let isElectric: Bool
    /// The record was set in the snapshot year.
    let isThisYear: Bool
}

struct RecapFuelMonth: Sendable, Equatable, Identifiable {
    var id: Int { month }
    /// 1...12
    let month: Int
    let ratePer100: Double
    let distanceMeters: Double
}

struct RecapFuelSummary: Sendable, Equatable {
    let isElectric: Bool
    let totalVolume: Double
    let totalCost: Double
    let distanceMeters: Double
    /// Positive extra volume, by cause. `efficientVolume` is what is left.
    let idleVolume: Double
    let stopGoVolume: Double
    let coldStartVolume: Double
    let speedVolume: Double
    /// 0...100, distance-weighted. `nil` when no trip carried a score.
    let efficiencyScore: Double?
    let months: [RecapFuelMonth]

    var hasData: Bool { totalVolume > 0 && distanceMeters > 0 }
    var lossVolume: Double { idleVolume + stopGoVolume + coldStartVolume + speedVolume }
    var efficientVolume: Double { max(0, totalVolume - lossVolume) }
    var averageRatePer100: Double { distanceMeters > 0 ? totalVolume / (distanceMeters / 1_000) * 100 : 0 }
    var unitPrice: Double { totalVolume > 0 ? totalCost / totalVolume : 0 }
    var lossShare: Double { totalVolume > 0 ? min(1, lossVolume / totalVolume) : 0 }

    /// Months with enough driving to compare (50 km).
    var comparableMonths: [RecapFuelMonth] { months.filter { $0.distanceMeters >= 50_000 && $0.ratePer100 > 0 } }
    var bestMonth: RecapFuelMonth? { comparableMonths.min { $0.ratePer100 < $1.ratePer100 } }
    var worstMonth: RecapFuelMonth? { comparableMonths.max { $0.ratePer100 < $1.ratePer100 } }

    static let empty = RecapFuelSummary(
        isElectric: false,
        totalVolume: 0,
        totalCost: 0,
        distanceMeters: 0,
        idleVolume: 0,
        stopGoVolume: 0,
        coldStartVolume: 0,
        speedVolume: 0,
        efficiencyScore: nil,
        months: []
    )
}

struct RecapInsightsRequest: Sendable, Hashable {
    let storeVersion: Int
    let year: Int
}

// MARK: - Loader

/// One build per (store version, year). Never runs on the main actor.
@ModelActor
actor RecapInsightsLoader {
    private static let maxCacheEntries = 4
    private static let constellationLimit = 48

    private var cache: [RecapInsightsRequest: RecapInsightsSnapshot] = [:]
    private var cacheOrder: [RecapInsightsRequest] = []

    func snapshot(for request: RecapInsightsRequest) -> RecapInsightsSnapshot {
        if let cached = cache[request] { return cached }
        let built = PerformanceSignposts.measure("RecapInsightsBuild") {
            build(request)
        }
        cache[request] = built
        cacheOrder.append(request)
        while cacheOrder.count > Self.maxCacheEntries {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
        return built
    }

    private func build(_ request: RecapInsightsRequest) -> RecapInsightsSnapshot {
        let calendar = Calendar.current
        let interval = StatsViewModel.calendarYearInterval(year: request.year, calendar: calendar)
        return RecapInsightsSnapshot(
            year: request.year,
            explore: explore(in: interval),
            records: records(year: interval, calendar: calendar),
            fuel: fuel(in: interval, calendar: calendar)
        )
    }

    // MARK: Explore

    private struct PlaceAccumulator {
        var visits = 0
        var latitudeSum = 0.0
        var longitudeSum = 0.0
        var coordinateCount = 0
        var countryCode: String?
        var firstVisit: Date
    }

    private func explore(in interval: DateInterval) -> RecapExploreSummary {
        let lower = interval.start
        let upper = interval.end
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && $0.startedAt >= lower && $0.startedAt < upper },
            sortBy: [SortDescriptor(\.startedAt, order: .forward)]
        )
        descriptor.propertiesToFetch = [
            \.startedAt, \.startLocality, \.endLocality,
            \.startCountryCode, \.endCountryCode,
            \.startLatitude, \.startLongitude, \.endLatitude, \.endLongitude
        ]
        let trips = (try? modelContext.fetch(descriptor)) ?? []
        guard !trips.isEmpty else { return .empty }

        var places: [String: PlaceAccumulator] = [:]
        var countries = Set<String>()
        for trip in trips {
            let ends: [(String?, String?, Double?, Double?)] = [
                (trip.startLocality, trip.startCountryCode, trip.startLatitude, trip.startLongitude),
                (trip.endLocality, trip.endCountryCode, trip.endLatitude, trip.endLongitude)
            ]
            var touched = Set<String>()
            for (rawName, rawCountry, latitude, longitude) in ends {
                let country = Self.countryCode(rawCountry)
                if let country { countries.insert(country) }
                guard let name = Self.placeName(rawName) else { continue }
                var place = places[name] ?? PlaceAccumulator(firstVisit: trip.startedAt)
                if touched.insert(name).inserted {
                    place.visits += 1
                }
                if let latitude, let longitude, latitude != 0 || longitude != 0 {
                    place.latitudeSum += latitude
                    place.longitudeSum += longitude
                    place.coordinateCount += 1
                }
                if place.countryCode == nil { place.countryCode = country }
                places[name] = place
            }
        }

        let seenBefore = localitiesBefore(lower, among: Set(places.keys))
        let built = places.map { name, place in
            RecapExplorePlace(
                name: name,
                visits: place.visits,
                latitude: place.coordinateCount > 0 ? place.latitudeSum / Double(place.coordinateCount) : nil,
                longitude: place.coordinateCount > 0 ? place.longitudeSum / Double(place.coordinateCount) : nil,
                countryCode: place.countryCode,
                firstVisit: place.firstVisit,
                isNew: !seenBefore.contains(name)
            )
        }
        .sorted { lhs, rhs in
            if lhs.visits != rhs.visits { return lhs.visits > rhs.visits }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        return RecapExploreSummary(
            places: built,
            countryCodes: countries.sorted(),
            newPlaceCount: built.filter(\.isNew).count
        )
    }

    /// Only the two locality strings are fetched, so a long history stays cheap.
    private func localitiesBefore(_ date: Date, among names: Set<String>) -> Set<String> {
        guard !names.isEmpty else { return [] }
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && $0.startedAt < date }
        )
        descriptor.propertiesToFetch = [\.startLocality, \.endLocality]
        var seen = Set<String>()
        for trip in (try? modelContext.fetch(descriptor)) ?? [] {
            for raw in [trip.startLocality, trip.endLocality] {
                if let name = Self.placeName(raw), names.contains(name) {
                    seen.insert(name)
                }
            }
            if seen.count == names.count { break }
        }
        return seen
    }

    private static func placeName(_ raw: String?) -> String? {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func countryCode(_ raw: String?) -> String? {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        return trimmed.count == 2 ? trimmed : nil
    }

    // MARK: Records

    /// All-time bests. Each is one sorted fetch with a small limit, or one rollup pass.
    private func records(year: DateInterval, calendar: Calendar) -> [RecapPersonalRecord] {
        var result: [RecapPersonalRecord] = []
        func record(_ kind: RecapRecordKind, _ value: Double, _ date: Date, route: String? = nil, isElectric: Bool = false) {
            guard value > 0 else { return }
            result.append(RecapPersonalRecord(
                kind: kind,
                value: value,
                date: date,
                route: route,
                isElectric: isElectric,
                isThisYear: year.contains(date)
            ))
        }

        if let trip = topTrip(sortBy: SortDescriptor(\.distanceMeters, order: .reverse)) {
            record(.longestTrip, trip.distanceMeters, trip.startedAt, route: Self.route(of: trip))
        }

        let days = dailyDistances(calendar: calendar)
        if let best = days.max(by: { $0.value < $1.value }) {
            record(.biggestDay, best.value, best.key)
        }

        if let trip = fastestBelievableTrip(), let speed = TripSpeedSummary.believableStoredMaxSpeedMps(trip.maxSpeedMps) {
            record(.topSpeed, speed, trip.startedAt, route: Self.route(of: trip))
        }

        if let trip = topTrip(sortBy: SortDescriptor(\.cruiseDurationSeconds, order: .reverse)),
           let seconds = trip.cruiseDurationSeconds {
            record(.longestDrive, seconds, trip.startedAt, route: Self.route(of: trip))
        }

        if let streak = Self.longestStreak(days: days.keys, calendar: calendar), streak.days >= 2 {
            record(.longestStreak, Double(streak.days), streak.end)
        }

        if let trip = mostEfficientTrip(), let rate = trip.dynamicFuelRatePer100 {
            record(.mostEfficient, rate, trip.startedAt, route: Self.route(of: trip))
        }
        return result
    }

    private func topTrip(sortBy sort: SortDescriptor<Trip>) -> Trip? {
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && $0.distanceMeters > 0 },
            sortBy: [sort]
        )
        descriptor.fetchLimit = 1
        return (try? modelContext.fetch(descriptor))?.first
    }

    /// Stored maxima above the believable ceiling are skipped, the same rule as Stats.
    private func fastestBelievableTrip() -> Trip? {
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && ($0.maxSpeedMps ?? 0) > 0 },
            sortBy: [SortDescriptor(\.maxSpeedMps, order: .reverse)]
        )
        descriptor.fetchLimit = 40
        let rows = (try? modelContext.fetch(descriptor)) ?? []
        return rows.first { TripSpeedSummary.believableStoredMaxSpeedMps($0.maxSpeedMps) != nil }
    }

    /// Lowest GPS-estimated rate on a liquid-fuel trip of at least 10 km.
    private func mostEfficientTrip() -> Trip? {
        let electric = VehicleFuelType.electric.rawValue
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { trip in
                trip.endedAt != nil
                    && trip.distanceMeters >= 10_000
                    && (trip.dynamicFuelRatePer100 ?? 0) > 0.5
                    && (trip.fuelTypeSnapshotRaw ?? "") != electric
            },
            sortBy: [SortDescriptor(\.dynamicFuelRatePer100, order: .forward)]
        )
        descriptor.fetchLimit = 1
        return (try? modelContext.fetch(descriptor))?.first
    }

    private func dailyDistances(calendar: Calendar) -> [Date: Double] {
        let descriptor = FetchDescriptor<TripDailyRollup>()
        var days: [Date: Double] = [:]
        for rollup in (try? modelContext.fetch(descriptor)) ?? [] where rollup.distanceMeters > 0 {
            days[calendar.startOfDay(for: rollup.dayStart), default: 0] += rollup.distanceMeters
        }
        return days
    }

    static func longestStreak<S: Sequence>(days: S, calendar: Calendar) -> (days: Int, end: Date)? where S.Element == Date {
        let sorted = Set(days.map { calendar.startOfDay(for: $0) }).sorted()
        guard var runEnd = sorted.first else { return nil }
        var run = 1
        var best = (days: 1, end: runEnd)
        for day in sorted.dropFirst() {
            if let next = calendar.date(byAdding: .day, value: 1, to: runEnd),
               calendar.isDate(next, inSameDayAs: day) {
                run += 1
            } else {
                run = 1
            }
            runEnd = day
            if run > best.days { best = (run, day) }
        }
        return best
    }

    private static func route(of trip: Trip) -> String? {
        let start = placeName(trip.startPlaceName) ?? placeName(trip.startLocality)
        let end = placeName(trip.endPlaceName) ?? placeName(trip.endLocality)
        switch (start, end) {
        case let (start?, end?) where start != end: return "\(start) → \(end)"
        case let (start?, _): return start
        case let (nil, end?): return end
        default: return nil
        }
    }

    // MARK: Fuel

    /// Year rollups only. Litres and kWh never mix: the unit with more distance wins.
    private func fuel(in interval: DateInterval, calendar: Calendar) -> RecapFuelSummary {
        let lower = calendar.startOfDay(for: interval.start)
        let upper = interval.end
        let descriptor = FetchDescriptor<TripDailyRollup>(
            predicate: #Predicate { $0.dayStart >= lower && $0.dayStart < upper && $0.dynamicFuelVolume > 0 }
        )
        let rollups = (try? modelContext.fetch(descriptor)) ?? []
        guard !rollups.isEmpty else { return .empty }

        let electricDistance = rollups.filter { $0.fuelUnitKey == "electric" }
            .reduce(0) { $0 + $1.dynamicFuelVolumeDistanceMeters }
        let liquidDistance = rollups.filter { $0.fuelUnitKey != "electric" }
            .reduce(0) { $0 + $1.dynamicFuelVolumeDistanceMeters }
        let isElectric = electricDistance > liquidDistance
        let rows = rollups.filter { ($0.fuelUnitKey == "electric") == isElectric }

        var volume = 0.0, cost = 0.0, distance = 0.0
        var idle = 0.0, stopGo = 0.0, cold = 0.0, speed = 0.0
        var scoreProduct = 0.0, scoreWeight = 0.0
        var monthVolume: [Int: Double] = [:]
        var monthDistance: [Int: Double] = [:]
        for row in rows {
            volume += row.dynamicFuelVolume
            cost += row.dynamicFuelCost
            distance += row.dynamicFuelVolumeDistanceMeters
            idle += max(0, row.fuelIdleVolume)
            stopGo += max(0, row.fuelTransientVolume)
            cold += max(0, row.fuelColdStartVolume)
            speed += max(0, row.fuelSpeedDeltaVolume)
            scoreProduct += row.fuelEfficiencyProduct
            scoreWeight += row.fuelEfficiencyWeight
            let month = calendar.component(.month, from: row.dayStart)
            monthVolume[month, default: 0] += row.dynamicFuelVolume
            monthDistance[month, default: 0] += row.dynamicFuelVolumeDistanceMeters
        }
        // Rounding in the per-trip blend can leave the causes a hair above the total.
        let losses = idle + stopGo + cold + speed
        if losses > volume, losses > 0 {
            let scale = volume / losses
            idle *= scale; stopGo *= scale; cold *= scale; speed *= scale
        }
        let months = (1...12).compactMap { month -> RecapFuelMonth? in
            let km = (monthDistance[month] ?? 0) / 1_000
            guard km > 0 else { return nil }
            return RecapFuelMonth(
                month: month,
                ratePer100: (monthVolume[month] ?? 0) / km * 100,
                distanceMeters: monthDistance[month] ?? 0
            )
        }
        return RecapFuelSummary(
            isElectric: isElectric,
            totalVolume: volume,
            totalCost: cost,
            distanceMeters: distance,
            idleVolume: idle,
            stopGoVolume: stopGo,
            coldStartVolume: cold,
            speedVolume: speed,
            efficiencyScore: scoreWeight > 0 ? min(100, max(0, scoreProduct / scoreWeight)) : nil,
            months: months
        )
    }
}
