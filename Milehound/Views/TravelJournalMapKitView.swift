import CoreLocation
import MapKit
import SwiftUI
import UIKit

/// Speed-colored path of the selected trip, grouped by speed band so each band is one overlay.
struct TravelJournalSelectedRoute: Equatable, Sendable {
    let tripID: UUID
    /// `SpeedBand.rawValue` → paths in that band.
    let bands: [Int: [[CLLocationCoordinate2D]]]
    /// Drawn in the bucket color when the trip has no speed samples.
    let fallback: [CLLocationCoordinate2D]
    let key: String

    init(tripID: UUID, segments: [SpeedColoredSegment], fallback: [CLLocationCoordinate2D]) {
        self.tripID = tripID
        var bands: [Int: [[CLLocationCoordinate2D]]] = [:]
        for segment in segments where segment.coordinates.count >= 2 {
            bands[segment.band.rawValue, default: []].append(segment.coordinates)
        }
        self.bands = bands
        self.fallback = bands.isEmpty ? fallback : []
        let pointCount = bands.values.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } }
        self.key = "\(tripID.uuidString):\(segments.count):\(pointCount):\(fallback.count)"
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.key == rhs.key
    }
}

/// One camera move. The map applies each `version` once, so re-renders never re-frame it.
struct TravelJournalMapFitRequest: Equatable {
    let version: Int
    let region: MKCoordinateRegion
    let animated: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.version == rhs.version
    }
}

final class TravelJournalStyledMultiPolyline: MKMultiPolyline {
    var strokeColor: UIColor = .clear
    var lineWidth: CGFloat = 5
    var isSelectionLayer = false
}

final class TravelJournalMapViewHost: MKMapView {
    var onLayout: ((MKMapView) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(self)
    }
}

/// Travel journal map on MapKit. Every background route of one palette color is a single
/// `MKMultiPolyline`, so a journal of hundreds of trips draws a handful of overlays.
/// Inputs are compared by key: panel drags and parent re-renders never touch MapKit.
struct TravelJournalMapKitView: UIViewRepresentable, Equatable {
    static let backgroundLineWidth: CGFloat = 5
    static let backgroundAlpha: CGFloat = 0.4

    let style: TripDetailMapStyle
    let model: TravelJournalRouteModel
    /// Indexed by `TravelJournalRouteBucket.colorIndex`.
    let bucketColors: [UIColor]
    let colorsKey: String
    let selected: TravelJournalSelectedRoute?
    let selectedFallbackColor: UIColor
    let fit: TravelJournalMapFitRequest?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.style == rhs.style
            && lhs.model.key == rhs.model.key
            && lhs.colorsKey == rhs.colorsKey
            && lhs.selected == rhs.selected
            && lhs.fit == rhs.fit
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> TravelJournalMapViewHost {
        let map = TravelJournalMapViewHost(frame: .zero)
        map.delegate = context.coordinator
        map.pointOfInterestFilter = .excludingAll
        map.showsCompass = false
        map.showsScale = false
        map.showsUserLocation = false
        map.accessibilityIdentifier = "journal.map"
        map.onLayout = { [weak coordinator = context.coordinator] host in
            coordinator?.applyPendingFit(on: host)
        }
        return map
    }

    func updateUIView(_ map: TravelJournalMapViewHost, context: Context) {
        let coordinator = context.coordinator
        coordinator.applyStyle(style, on: map)
        let backgroundKey = model.key + "|" + colorsKey
        if backgroundKey != coordinator.backgroundKey {
            coordinator.backgroundKey = backgroundKey
            coordinator.installBackground(model: model, colors: bucketColors, on: map)
            coordinator.selectionKey = nil
        }
        let selectionKey = selected.map { $0.key + "|" + colorsKey }
        if selectionKey != coordinator.selectionKey {
            coordinator.selectionKey = selectionKey
            coordinator.installSelection(selected, fallbackColor: selectedFallbackColor, on: map)
        }
        if let fit, fit.version != coordinator.fitVersion {
            coordinator.fitVersion = fit.version
            coordinator.request(fit, on: map)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var backgroundKey: String?
        var selectionKey: String?
        var fitVersion: Int?
        private var styleApplied: TripDetailMapStyle?
        private var backgroundOverlays: [MKOverlay] = []
        private var selectionOverlays: [MKOverlay] = []
        private var pendingFit: TravelJournalMapFitRequest?

        func applyStyle(_ style: TripDetailMapStyle, on map: MKMapView) {
            guard style != styleApplied else { return }
            styleApplied = style
            // Always flat: realistic elevation remeshes on camera and layout changes.
            map.preferredConfiguration = MKStandardMapConfiguration(
                elevationStyle: .flat,
                emphasisStyle: style == .dark ? .muted : .default
            )
            map.overrideUserInterfaceStyle = style == .dark ? .dark : .light
        }

        func installBackground(model: TravelJournalRouteModel, colors: [UIColor], on map: MKMapView) {
            map.removeOverlays(backgroundOverlays + selectionOverlays)
            backgroundOverlays = model.buckets.compactMap { bucket -> MKOverlay? in
                let lines = bucket.paths.compactMap(Self.polyline)
                guard !lines.isEmpty else { return nil }
                let overlay = TravelJournalStyledMultiPolyline(lines)
                let color = colors.isEmpty ? UIColor.systemBlue : colors[bucket.colorIndex % colors.count]
                overlay.strokeColor = color.withAlphaComponent(TravelJournalMapKitView.backgroundAlpha)
                overlay.lineWidth = TravelJournalMapKitView.backgroundLineWidth
                return overlay
            }
            selectionOverlays = []
            map.addOverlays(backgroundOverlays, level: .aboveRoads)
        }

        func installSelection(
            _ selected: TravelJournalSelectedRoute?,
            fallbackColor: UIColor,
            on map: MKMapView
        ) {
            map.removeOverlays(selectionOverlays)
            selectionOverlays = []
            guard let selected else { return }
            var overlays: [MKOverlay] = []
            for raw in selected.bands.keys.sorted() {
                let lines = (selected.bands[raw] ?? []).compactMap(Self.polyline)
                guard !lines.isEmpty, let band = SpeedBand(rawValue: raw) else { continue }
                let overlay = TravelJournalStyledMultiPolyline(lines)
                overlay.strokeColor = UIColor(band.color)
                overlay.lineWidth = TripRouteMapStroke.solidWidth
                overlay.isSelectionLayer = true
                overlays.append(overlay)
            }
            if overlays.isEmpty, let line = Self.polyline(selected.fallback) {
                let overlay = TravelJournalStyledMultiPolyline([line])
                overlay.strokeColor = fallbackColor
                overlay.lineWidth = TripRouteMapStroke.solidWidth
                overlay.isSelectionLayer = true
                overlays.append(overlay)
            }
            selectionOverlays = overlays
            // Same level, added after the background, so the selection draws on top.
            map.addOverlays(overlays, level: .aboveRoads)
        }

        func request(_ fit: TravelJournalMapFitRequest, on map: MKMapView) {
            pendingFit = fit
            applyPendingFit(on: map)
        }

        func applyPendingFit(on map: MKMapView) {
            guard let fit = pendingFit,
                  map.bounds.width > 1,
                  map.bounds.height > 1,
                  CLLocationCoordinate2DIsValid(fit.region.center)
            else { return }
            pendingFit = nil
            map.setRegion(fit.region, animated: fit.animated && !UIAccessibility.isReduceMotionEnabled)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? TravelJournalStyledMultiPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKMultiPolylineRenderer(multiPolyline: line)
            renderer.strokeColor = line.strokeColor
            renderer.lineWidth = line.lineWidth
            renderer.lineCap = TripRouteMapStroke.lineCap
            renderer.lineJoin = TripRouteMapStroke.lineJoin
            return renderer
        }

        private static func polyline(_ coordinates: [CLLocationCoordinate2D]) -> MKPolyline? {
            guard coordinates.count >= 2 else { return nil }
            return coordinates.withUnsafeBufferPointer { buffer in
                MKPolyline(coordinates: buffer.baseAddress!, count: buffer.count)
            }
        }
    }
}
