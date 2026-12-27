import ActivityKit
import CoreLocation
import Foundation

struct TripRecordingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var elapsedSeconds: Int
        var distanceMeters: Double
        var currentSpeedKmh: Int
        var isPaused: Bool
        /// Side-profile SF Symbol for Dynamic Island / lock banner (fallback `car.side.fill`).
        var vehicleSystemImage: String
        /// `scaleEffect(x:)` so the symbol faces right.
        var vehicleSymbolScaleX: Double
        /// App Group mark revision; omit when using the SF Symbol. Bytes are not in ContentState.
        var vehiclePhotoRevision: String?
        /// Wall-clock start for `Text(timerInterval:)` so duration ticks locally without ActivityKit pushes.
        var effectiveStartedAt: Date?
        /// Route silhouette for the Dynamic Island: flat `[x0, y0, x1, y1, …]`, each 0…255
        /// (`LiveActivityRouteShape`). `nil` until the trip has covered enough ground.
        var routeShape: [UInt8]?
        /// 0…1 share of the planned route already driven; `nil` without a destination.
        var routeProgress: Double?

        init(
            elapsedSeconds: Int,
            distanceMeters: Double,
            currentSpeedKmh: Int,
            isPaused: Bool,
            vehicleSystemImage: String = "car.side.fill",
            vehicleSymbolScaleX: Double = -1,
            vehiclePhotoRevision: String? = nil,
            effectiveStartedAt: Date? = nil,
            routeShape: [UInt8]? = nil,
            routeProgress: Double? = nil
        ) {
            self.elapsedSeconds = elapsedSeconds
            self.distanceMeters = distanceMeters
            self.currentSpeedKmh = currentSpeedKmh
            self.isPaused = isPaused
            self.vehicleSystemImage = vehicleSystemImage
            self.vehicleSymbolScaleX = vehicleSymbolScaleX
            self.vehiclePhotoRevision = vehiclePhotoRevision
            self.effectiveStartedAt = effectiveStartedAt
            self.routeShape = routeShape
            self.routeProgress = routeProgress
        }

        /// Anchor for a count-up timer. Pause-adjusted when `effectiveStartedAt` was published.
        func durationAnchor(fallbackStartedAt: Date? = nil) -> Date {
            if let effectiveStartedAt { return effectiveStartedAt }
            if let fallbackStartedAt { return fallbackStartedAt }
            return Date().addingTimeInterval(-TimeInterval(max(0, elapsedSeconds)))
        }
    }

    var startedAt: Date
}

/// Packs a recorded route into a few dozen bytes for `ContentState` (ActivityKit caps the
/// payload at 4 KB). Points are evenly sampled, projected with a cos(latitude) correction and
/// scaled uniformly into 0…255 so the widget can redraw the silhouette at any size.
enum LiveActivityRouteShape {
    static let maxPoints = 32
    /// Below this span GPS jitter would be blown up into a fake route.
    static let minimumSpanMeters: Double = 30

    static func encode(
        _ coordinates: [CLLocationCoordinate2D],
        maxPoints: Int = maxPoints
    ) -> [UInt8]? {
        guard coordinates.count >= 2, maxPoints >= 2 else { return nil }

        let lastIndex = coordinates.count - 1
        let sampleCount = min(coordinates.count, maxPoints)
        let sampled: [CLLocationCoordinate2D] = (0..<sampleCount).map { i in
            let index = Int((Double(i) * Double(lastIndex) / Double(sampleCount - 1)).rounded())
            return coordinates[index]
        }

        let latitudes = sampled.map(\.latitude)
        guard let minLat = latitudes.min(), let maxLat = latitudes.max() else { return nil }
        let lonScale = cos((minLat + maxLat) / 2 * .pi / 180)
        let projected = sampled.map { (x: $0.longitude * lonScale, y: -$0.latitude) }

        let xs = projected.map(\.x)
        let ys = projected.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return nil }
        let span = max(maxX - minX, maxY - minY)
        // ~111 km per degree.
        guard span * 111_000 >= minimumSpanMeters else { return nil }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(projected.count * 2)
        for point in projected {
            let x = UInt8(((point.x - minX) / span * 255).rounded())
            let y = UInt8(((point.y - minY) / span * 255).rounded())
            if bytes.count >= 2, bytes[bytes.count - 2] == x, bytes[bytes.count - 1] == y { continue }
            bytes.append(x)
            bytes.append(y)
        }
        return bytes.count >= 4 ? bytes : nil
    }

    /// Share of a planned route already driven, rounded to 1 % so tiny GPS steps do not
    /// trigger ActivityKit pushes. `nil` when there is no usable route.
    static func progress(totalMeters: Double?, remainingMeters: Double?) -> Double? {
        guard let totalMeters, let remainingMeters, totalMeters > 0 else { return nil }
        let driven = 1 - remainingMeters / totalMeters
        return (min(max(driven, 0), 1) * 100).rounded() / 100
    }

    /// Unpacks `encode` output into unit-space points (0…1 on the longer axis).
    static func points(_ shape: [UInt8]?) -> [CGPoint] {
        guard let shape, shape.count >= 4 else { return [] }
        return stride(from: 0, to: shape.count - 1, by: 2).map {
            CGPoint(x: CGFloat(shape[$0]) / 255, y: CGFloat(shape[$0 + 1]) / 255)
        }
    }
}
