import CoreLocation
import Foundation
import MapKit

/// Caps how many polyline vertices a travel-journal map may draw.
enum TravelJournalMapBudget {
    static let totalCap = 4000

    /// Allocates a per-trip vertex budget that sums to at most `totalCap`.
    /// Endpoints are preserved: a path with at least two points never drops below 2.
    static func allocate(pointCounts: [Int], totalCap: Int = totalCap) -> [Int] {
        let counts = pointCounts.map { max(0, $0) }
        let sum = counts.reduce(0, +)
        guard sum > totalCap else { return counts }

        var allocated = counts.map { count -> Int in
            guard count >= 2 else { return count }
            let share = Int((Double(count) / Double(sum) * Double(totalCap)).rounded(.down))
            return max(2, min(count, share))
        }

        let used = allocated.reduce(0, +)
        if used > totalCap {
            var overflow = used - totalCap
            for index in allocated.indices.reversed() where overflow > 0 {
                let reducible = allocated[index] - (counts[index] >= 2 ? 2 : 0)
                let cut = min(reducible, overflow)
                allocated[index] -= cut
                overflow -= cut
            }
            return allocated
        }

        var remainder = totalCap - used
        let order = allocated.indices.sorted { counts[$0] > counts[$1] }
        while remainder > 0 {
            var granted = false
            for index in order where remainder > 0 {
                guard allocated[index] < counts[index] else { continue }
                allocated[index] += 1
                remainder -= 1
                granted = true
            }
            if !granted { break }
        }
        return allocated
    }

    /// Evenly samples `coordinates` down to `maxCount`, always keeping both ends.
    static func downsample(
        _ coordinates: [CLLocationCoordinate2D],
        to maxCount: Int
    ) -> [CLLocationCoordinate2D] {
        guard coordinates.count > maxCount, maxCount >= 2 else { return coordinates }
        if maxCount == 2 {
            return [coordinates[0], coordinates[coordinates.count - 1]]
        }
        let last = coordinates.count - 1
        return (0..<maxCount).map { step in
            let index = step == maxCount - 1
                ? last
                : Int((Double(step) * Double(last) / Double(maxCount - 1)).rounded())
            return coordinates[index]
        }
    }
}

/// One trip's full display path, ready to be thinned for the travel map.
struct TravelJournalRouteInput: Sendable {
    let id: UUID
    let coordinates: [CLLocationCoordinate2D]
}

/// Every trip that shares a palette color, drawn as one multi-polyline.
struct TravelJournalRouteBucket: Sendable {
    let colorIndex: Int
    let paths: [[CLLocationCoordinate2D]]

    var pointCount: Int { paths.reduce(0) { $0 + $1.count } }
}

/// Background routes of one travel journal. Built once per journal, palette, and
/// member count. Changing the selected trip never rebuilds it.
struct TravelJournalRouteModel: Sendable {
    /// Changes whenever the drawn background changes. The map compares this, not the paths.
    let key: String
    let buckets: [TravelJournalRouteBucket]
    /// Full-resolution bounds per trip, for framing the selected route.
    let rects: [UUID: MKMapRect]
    /// Bounds of every member route.
    let unionRect: MKMapRect
    /// Trip ids that have a drawable path, newest first.
    let orderedIDs: [UUID]

    static let empty = TravelJournalRouteModel(key: "", buckets: [], rects: [:], unionRect: .null, orderedIDs: [])

    var isEmpty: Bool { orderedIDs.isEmpty }
    var totalPointCount: Int { buckets.reduce(0) { $0 + $1.pointCount } }
}

extension TravelJournalMapBudget {
    /// Same order `StatsChartTheme.sliceColor` uses, so each trip keeps its color.
    static func colorIndices(for ids: [UUID], colorCount: Int) -> [UUID: Int] {
        guard colorCount > 0 else { return [:] }
        let ordered = Array(Set(ids.map(\.uuidString)))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var result: [UUID: Int] = [:]
        for (index, key) in ordered.enumerated() {
            if let id = UUID(uuidString: key) {
                result[id] = index % colorCount
            }
        }
        return result
    }

    static func boundingRect(_ coordinates: [CLLocationCoordinate2D]) -> MKMapRect {
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        var any = false
        for coordinate in coordinates where CLLocationCoordinate2DIsValid(coordinate) {
            let point = MKMapPoint(coordinate)
            minX = min(minX, point.x)
            minY = min(minY, point.y)
            maxX = max(maxX, point.x)
            maxY = max(maxY, point.y)
            any = true
        }
        guard any else { return .null }
        return MKMapRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
    }

    /// Thins every route to the shared vertex budget and groups the routes by color.
    /// Pure and `Sendable`, so it runs off the main actor.
    static func buildModel(
        routes: [TravelJournalRouteInput],
        colorCount: Int,
        keySuffix: String = "",
        totalCap: Int = totalCap
    ) -> TravelJournalRouteModel {
        let drawable = routes.filter { $0.coordinates.count >= 2 }
        guard !drawable.isEmpty, colorCount > 0 else {
            return TravelJournalRouteModel(
                key: "empty|\(keySuffix)",
                buckets: [],
                rects: [:],
                unionRect: .null,
                orderedIDs: []
            )
        }
        let allocated = allocate(pointCounts: drawable.map(\.coordinates.count), totalCap: totalCap)
        let colors = colorIndices(for: drawable.map(\.id), colorCount: colorCount)

        var pathsByColor: [Int: [[CLLocationCoordinate2D]]] = [:]
        var rects: [UUID: MKMapRect] = [:]
        var union = MKMapRect.null
        for (index, route) in drawable.enumerated() {
            let rect = boundingRect(route.coordinates)
            rects[route.id] = rect
            if !rect.isNull {
                union = union.isNull ? rect : union.union(rect)
            }
            let sampled = downsample(route.coordinates, to: allocated[index])
            pathsByColor[colors[route.id] ?? 0, default: []].append(sampled)
        }
        let buckets = pathsByColor.keys.sorted().map {
            TravelJournalRouteBucket(colorIndex: $0, paths: pathsByColor[$0] ?? [])
        }
        let key = drawable.map { "\($0.id.uuidString):\($0.coordinates.count)" }.joined(separator: ",")
            + "|\(keySuffix)"
        return TravelJournalRouteModel(
            key: key,
            buckets: buckets,
            rects: rects,
            unionRect: union,
            orderedIDs: drawable.map(\.id)
        )
    }

    /// Corners of `rect`, for the coordinate-based framing helpers.
    static func corners(of rect: MKMapRect) -> [CLLocationCoordinate2D] {
        guard !rect.isNull else { return [] }
        return [
            MKMapPoint(x: rect.minX, y: rect.minY).coordinate,
            MKMapPoint(x: rect.maxX, y: rect.maxY).coordinate,
        ]
    }
}
