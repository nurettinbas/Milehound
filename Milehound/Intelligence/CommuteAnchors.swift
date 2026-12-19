import CoreLocation
import Foundation
import SwiftData

/// Saved Home and Work places, copied out of the store so a worker can match trip endpoints.
/// Privacy-zone places still count: matching runs on device and their names are never shown
/// or handed to the model.
struct CommuteAnchors: Sendable, Equatable {
    struct Anchor: Sendable, Equatable {
        var latitude: Double
        var longitude: Double
        var radiusMeters: Double
        var name: String
    }

    /// One trip end, from stored fields only (no route points).
    struct Endpoint: Sendable, Equatable {
        var latitude: Double?
        var longitude: Double?
        var placeName: String?
    }

    var homes: [Anchor]
    var works: [Anchor]

    /// Nil unless at least one Home and one Work place are saved.
    init?(places: [SavedPlace]) {
        func anchors(_ kind: SavedPlaceKind) -> [Anchor] {
            places.filter { $0.kind == kind }.map {
                Anchor(latitude: $0.latitude, longitude: $0.longitude, radiusMeters: $0.radiusMeters, name: $0.name)
            }
        }
        self.init(homes: anchors(.home), works: anchors(.work))
    }

    /// Saved places from the store; nil when Home or Work is missing.
    static func saved(in context: ModelContext) -> CommuteAnchors? {
        CommuteAnchors(places: (try? context.fetch(FetchDescriptor<SavedPlace>())) ?? [])
    }

    init?(homes: [Anchor], works: [Anchor]) {
        guard !homes.isEmpty, !works.isEmpty else { return nil }
        self.homes = homes
        self.works = works
    }

    /// Home → Work or Work → Home.
    func isCommute(start: Endpoint, end: Endpoint) -> Bool {
        (matches(start, homes) && matches(end, works)) || (matches(start, works) && matches(end, homes))
    }

    /// Which saved kind an endpoint sits in, Home first.
    func kind(of endpoint: Endpoint) -> SavedPlaceKind? {
        if matches(endpoint, homes) { return .home }
        if matches(endpoint, works) { return .work }
        return nil
    }

    private func matches(_ endpoint: Endpoint, _ anchors: [Anchor]) -> Bool {
        if let latitude = endpoint.latitude, let longitude = endpoint.longitude {
            let point = CLLocation(latitude: latitude, longitude: longitude)
            return anchors.contains {
                point.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) <= $0.radiusMeters
            }
        }
        guard let name = endpoint.placeName, !name.isEmpty else { return false }
        return anchors.contains { $0.name == name }
    }
}
