import CoreLocation
import Foundation

/// One precomputed start→end pair. The live map reads these from `FrequentRouteAggregate`.
struct SavedPlaceVisit: Equatable, Sendable {
    var startLatitude: Double
    var startLongitude: Double
    var endLatitude: Double
    var endLongitude: Double
    var count: Int

    init(
        startLatitude: Double,
        startLongitude: Double,
        endLatitude: Double,
        endLongitude: Double,
        count: Int
    ) {
        self.startLatitude = startLatitude
        self.startLongitude = startLongitude
        self.endLatitude = endLatitude
        self.endLongitude = endLongitude
        self.count = count
    }
}

/// Destination-sheet order: most-driven places first, then newest added, then name.
enum SavedPlaceDestinationOrdering {
    static func visitCounts(places: [SavedPlace], visits: [SavedPlaceVisit]) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for place in places {
            let total = visitTotal(for: place, visits: visits)
            if total > 0 {
                counts[place.id] = total
            }
        }
        return counts
    }

    static func sorted(places: [SavedPlace], visits: [SavedPlaceVisit]) -> [SavedPlace] {
        let counts = visitCounts(places: places, visits: visits)
        return places.sorted { lhs, rhs in
            let leftVisits = counts[lhs.id] ?? 0
            let rightVisits = counts[rhs.id] ?? 0
            if (leftVisits > 0) != (rightVisits > 0) { return leftVisits > 0 }
            if leftVisits != rightVisits { return leftVisits > rightVisits }
            switch (lhs.createdAt, rhs.createdAt) {
            case let (left?, right?) where left != right:
                return left > right
            case (nil, .some):
                return false
            case (.some, nil):
                return true
            default:
                let order = lhs.name.localizedStandardCompare(rhs.name)
                if order == .orderedSame { return lhs.id.uuidString < rhs.id.uuidString }
                return order == .orderedAscending
            }
        }
    }

    /// Keeps the open sheet still. Dropped places leave; new places append in sorted order.
    static func mergedIDs(previous: [UUID], sorted: [SavedPlace]) -> [UUID] {
        let sortedIDs = sorted.map(\.id)
        if previous.isEmpty { return sortedIDs }
        let live = Set(sortedIDs)
        var kept = previous.filter { live.contains($0) }
        let known = Set(kept)
        for id in sortedIDs where !known.contains(id) {
            kept.append(id)
        }
        return kept
    }

    static func ordered(places: [SavedPlace], ids: [UUID]) -> [SavedPlace] {
        let byID = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
        return ids.compactMap { byID[$0] }
    }

    private static func visitTotal(for place: SavedPlace, visits: [SavedPlaceVisit]) -> Int {
        visits.reduce(0) { total, visit in
            guard visit.count > 0 else { return total }
            let start = coordinate(visit.startLatitude, visit.startLongitude)
            let end = coordinate(visit.endLatitude, visit.endLongitude)
            let startsHere = start.map { place.contains($0) } ?? false
            let endsHere = end.map { place.contains($0) } ?? false
            return (startsHere || endsHere) ? total + visit.count : total
        }
    }

    /// A stored 0,0 is "no coordinate", not a place in the ocean.
    private static func coordinate(_ latitude: Double, _ longitude: Double) -> CLLocationCoordinate2D? {
        guard abs(latitude) > 0.0001 || abs(longitude) > 0.0001 else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
