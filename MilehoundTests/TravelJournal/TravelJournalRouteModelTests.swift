import CoreLocation
import MapKit
import SwiftData
import SwiftUI
import XCTest
@testable import Milehound

/// Travel map data path: one background model per journal, colored buckets under the
/// vertex budget, and a selection that never rebuilds the background.
final class TravelJournalRouteModelTests: XCTestCase {
    private let journalID = UUID(uuidString: "BBBBBBBB-0000-4000-8000-000000000001")!

    private func routes(count: Int, points: Int = TravelJournalFixtures.pointsPerRoute) -> [TravelJournalRouteInput] {
        (0..<count).map { index in
            let full = TravelJournalFixtures.coordinates(for: index)
            return TravelJournalRouteInput(
                id: TravelJournalFixtures.tripID(journal: journalID, index: index),
                coordinates: Array(full.prefix(points))
            )
        }
    }

    func testLargeJournalFitsTheBudgetInOneOverlayPerColor() {
        let input = routes(count: 150)
        let model = TravelJournalMapBudget.buildModel(routes: input, colorCount: 8, keySuffix: "sky-dark")

        XCTAssertLessThanOrEqual(model.buckets.count, 8, "One multi-polyline per palette color, not per trip")
        XCTAssertLessThanOrEqual(model.totalPointCount, TravelJournalMapBudget.totalCap)
        XCTAssertEqual(model.buckets.reduce(0) { $0 + $1.paths.count }, 150, "Every trip is drawn")
        XCTAssertEqual(model.rects.count, 150)
        XCTAssertEqual(model.orderedIDs, input.map(\.id))
        for rect in model.rects.values {
            XCTAssertTrue(model.unionRect.contains(rect), "Union frames every route")
        }
    }

    func testThinnedPathsKeepEachTripsEndpoints() {
        let input = routes(count: 150)
        let model = TravelJournalMapBudget.buildModel(routes: input, colorCount: 8)
        let starts = Set(input.compactMap { $0.coordinates.first.map(Self.key) })
        let ends = Set(input.compactMap { $0.coordinates.last.map(Self.key) })
        for path in model.buckets.flatMap(\.paths) {
            XCTAssertGreaterThanOrEqual(path.count, 2)
            XCTAssertTrue(starts.contains(Self.key(path[0])))
            XCTAssertTrue(ends.contains(Self.key(path[path.count - 1])))
        }
    }

    func testBucketColorMatchesTheStatsSliceColor() {
        let ids = routes(count: 20).map(\.id)
        let colors = StatsChartTheme.sliceColors(durationStyle: false, palette: .sky, scheme: .dark)
        let indices = TravelJournalMapBudget.colorIndices(for: ids, colorCount: colors.count)
        for id in ids {
            let expected = StatsChartTheme.sliceColor(
                forStableKey: id.uuidString,
                durationStyle: false,
                domainKeys: ids.map(\.uuidString),
                palette: .sky,
                scheme: .dark
            )
            XCTAssertEqual(colors[indices[id] ?? -1], expected, "Trip keeps the color the old map gave it")
        }
    }

    func testShortAndEmptyRoutesAreSkippedSafely() {
        let input = [
            TravelJournalRouteInput(id: UUID(), coordinates: []),
            TravelJournalRouteInput(id: UUID(), coordinates: [TravelJournalFixtures.origin]),
        ]
        let model = TravelJournalMapBudget.buildModel(routes: input, colorCount: 8, keySuffix: "x")
        XCTAssertTrue(model.isEmpty)
        XCTAssertTrue(model.buckets.isEmpty)
        XCTAssertTrue(model.unionRect.isNull)
        XCTAssertEqual(model.key, "empty|x")
        XCTAssertTrue(TravelJournalMapBudget.corners(of: model.unionRect).isEmpty)
        XCTAssertTrue(TravelJournalMapBudget.boundingRect([]).isNull)
    }

    func testModelKeyFollowsMembersAndColorsOnly() {
        let input = routes(count: 30)
        let a = TravelJournalMapBudget.buildModel(routes: input, colorCount: 8, keySuffix: "sky-dark")
        let b = TravelJournalMapBudget.buildModel(routes: input, colorCount: 8, keySuffix: "sky-dark")
        let recolored = TravelJournalMapBudget.buildModel(routes: input, colorCount: 8, keySuffix: "sky-light")
        let grown = TravelJournalMapBudget.buildModel(routes: routes(count: 31), colorCount: 8, keySuffix: "sky-dark")
        XCTAssertEqual(a.key, b.key, "Same members, same background: the map keeps its overlays")
        XCTAssertNotEqual(a.key, recolored.key, "A scheme change redraws the colors")
        XCTAssertNotEqual(a.key, grown.key, "A new member redraws the background")
    }

    func testCornersRoundTripTheRect() {
        let coordinates = TravelJournalFixtures.coordinates(for: 3)
        let rect = TravelJournalMapBudget.boundingRect(coordinates)
        let corners = TravelJournalMapBudget.corners(of: rect)
        XCTAssertEqual(corners.count, 2)
        let back = TravelJournalMapBudget.boundingRect(corners)
        XCTAssertEqual(back.minX, rect.minX, accuracy: 1)
        XCTAssertEqual(back.maxY, rect.maxY, accuracy: 1)
    }

    func testBuildingTheModelFor150TripsStaysFast() {
        let input = routes(count: 150)
        measure {
            _ = TravelJournalMapBudget.buildModel(routes: input, colorCount: 8, keySuffix: "sky-dark")
        }
    }

    private static func key(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.7f,%.7f", coordinate.latitude, coordinate.longitude)
    }
}

/// Map inputs compare by key, so parent re-renders and drags never reach MapKit, while
/// palette, scheme, selection, and camera changes always do.
@MainActor
final class TravelJournalMapKitViewInputTests: XCTestCase {
    private func view(
        style: TripDetailMapStyle = .dark,
        model: TravelJournalRouteModel,
        colorsKey: String = "sky-dark",
        selected: TravelJournalSelectedRoute? = nil,
        fitVersion: Int? = nil
    ) -> TravelJournalMapKitView {
        TravelJournalMapKitView(
            style: style,
            model: model,
            bucketColors: [.systemBlue],
            colorsKey: colorsKey,
            selected: selected,
            selectedFallbackColor: .systemBlue,
            fit: fitVersion.map {
                TravelJournalMapFitRequest(
                    version: $0,
                    region: MKCoordinateRegion(
                        center: TravelJournalFixtures.origin,
                        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
                    ),
                    animated: false
                )
            }
        )
    }

    private func model() -> TravelJournalRouteModel {
        let input = (0..<12).map {
            TravelJournalRouteInput(id: UUID(), coordinates: TravelJournalFixtures.coordinates(for: $0))
        }
        return TravelJournalMapBudget.buildModel(routes: input, colorCount: 8, keySuffix: "sky-dark")
    }

    func testSameInputsSkipMapKit() {
        let shared = model()
        XCTAssertEqual(view(model: shared, fitVersion: 1), view(model: shared, fitVersion: 1))
    }

    func testPaletteOrSchemeChangeReachesMapKit() {
        let shared = model()
        XCTAssertNotEqual(view(model: shared), view(model: shared, colorsKey: "sky-light"))
        XCTAssertNotEqual(view(style: .dark, model: shared), view(style: .standard, model: shared))
    }

    func testSelectionAndCameraChangesReachMapKit() {
        let shared = model()
        let samples = TravelJournalFixtures.samples(for: 0, startedAt: Date(timeIntervalSince1970: 0))
        let segments = SpeedColoredSegmentBuilder.build(pieces: samples)
        let route = TravelJournalSelectedRoute(
            tripID: UUID(),
            segments: segments,
            fallback: samples.flatMap { $0.map(\.coordinate) }
        )
        XCTAssertNotEqual(view(model: shared), view(model: shared, selected: route))
        XCTAssertNotEqual(view(model: shared, fitVersion: 1), view(model: shared, fitVersion: 2))
    }

    func testSelectedRouteGroupsSegmentsBySpeedBand() {
        let samples = TravelJournalFixtures.samples(for: 2, startedAt: Date(timeIntervalSince1970: 0))
        let segments = SpeedColoredSegmentBuilder.build(pieces: samples)
        let route = TravelJournalSelectedRoute(
            tripID: UUID(),
            segments: segments,
            fallback: samples.flatMap { $0.map(\.coordinate) }
        )
        XCTAssertGreaterThanOrEqual(route.bands.count, 2, "Fixture drives slow, medium, and fast")
        XCTAssertLessThanOrEqual(route.bands.count, SpeedBand.allCases.count)
        XCTAssertTrue(route.fallback.isEmpty, "Fallback is only kept when no speed segments exist")
    }

    func testSelectedRouteWithoutSpeedsKeepsTheFallbackPath() {
        let path = TravelJournalFixtures.coordinates(for: 1)
        let route = TravelJournalSelectedRoute(tripID: UUID(), segments: [], fallback: path)
        XCTAssertTrue(route.bands.isEmpty)
        XCTAssertEqual(route.fallback.count, path.count)
    }
}

/// Sheet and card drag height and the precomputed day list.
@MainActor
final class TravelJournalSheetStateTests: XCTestCase {
    func testLiveHeightRubberBandsBetweenDetents() {
        let lower: CGFloat = 292 - TravelJournalPanelLayout.rubberBand
        let upper: CGFloat = 600 + TravelJournalPanelLayout.rubberBand
        XCTAssertEqual(TravelJournalLiveHeight<EmptyView>.height(base: 292, translation: 0, lower: lower, upper: upper), 292)
        XCTAssertEqual(TravelJournalLiveHeight<EmptyView>.height(base: 292, translation: -200, lower: lower, upper: upper), 492)
        XCTAssertEqual(TravelJournalLiveHeight<EmptyView>.height(base: 292, translation: -900, lower: lower, upper: upper), upper)
        XCTAssertEqual(TravelJournalLiveHeight<EmptyView>.height(base: 292, translation: 400, lower: lower, upper: upper), lower)
        XCTAssertEqual(TravelJournalLiveHeight<EmptyView>.height(base: 0, translation: 50, lower: -10, upper: 10), 1, "Never collapses to zero")
    }

    func testDayGroupsAreNewestFirstAndKeepEveryTrip() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = ModelContext(container)
        let journal = TravelJournalFixtures.makeJournal(
            id: UUID(),
            title: "Groups",
            note: nil,
            tripCount: 40,
            in: context
        )
        let groups = TravelJournalDayGroup.groups(for: journal.trips)
        XCTAssertEqual(groups.reduce(0) { $0 + $1.trips.count }, 40)
        XCTAssertEqual(groups.map(\.day), groups.map(\.day).sorted(by: >))
        for group in groups {
            XCTAssertEqual(group.trips.map(\.startedAt), group.trips.map(\.startedAt).sorted(by: >))
        }
    }

    func testDragBoxStartsAtRest() {
        XCTAssertEqual(TravelJournalDragBox().translation, 0)
    }
}
