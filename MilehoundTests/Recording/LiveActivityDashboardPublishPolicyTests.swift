import CoreLocation
import XCTest
@testable import Milehound

final class LiveActivityDashboardPublishPolicyTests: XCTestCase {
    func testCarPlayCallOcclusionRequiresBothCallAndCarAudio() {
        XCTAssertFalse(
            LiveActivityDashboardPublishPolicy.isCarPlayCallOcclusion(
                hasActiveCall: false,
                isCarAudioRoute: false
            )
        )
        XCTAssertFalse(
            LiveActivityDashboardPublishPolicy.isCarPlayCallOcclusion(
                hasActiveCall: true,
                isCarAudioRoute: false
            )
        )
        XCTAssertFalse(
            LiveActivityDashboardPublishPolicy.isCarPlayCallOcclusion(
                hasActiveCall: false,
                isCarAudioRoute: true
            )
        )
        XCTAssertTrue(
            LiveActivityDashboardPublishPolicy.isCarPlayCallOcclusion(
                hasActiveCall: true,
                isCarAudioRoute: true
            )
        )
    }

    func testSkipsRegularTicksWhileDashboardIsOccluded() {
        XCTAssertFalse(
            LiveActivityDashboardPublishPolicy.shouldPublish(
                dashboardOccluded: true,
                force: false,
                pauseStateChanged: false,
                secondsSinceLastUpdate: 10
            )
        )
    }

    func testForceAndPauseStillPublishWhileOccluded() {
        XCTAssertTrue(
            LiveActivityDashboardPublishPolicy.shouldPublish(
                dashboardOccluded: true,
                force: true,
                pauseStateChanged: false,
                secondsSinceLastUpdate: 0
            )
        )
        XCTAssertTrue(
            LiveActivityDashboardPublishPolicy.shouldPublish(
                dashboardOccluded: true,
                force: false,
                pauseStateChanged: true,
                secondsSinceLastUpdate: 0
            )
        )
    }

    func testThrottleMatchesPreviousThreeSecondFloor() {
        XCTAssertTrue(
            LiveActivityDashboardPublishPolicy.shouldPublish(
                dashboardOccluded: false,
                force: false,
                pauseStateChanged: false,
                secondsSinceLastUpdate: nil
            )
        )
        XCTAssertFalse(
            LiveActivityDashboardPublishPolicy.shouldPublish(
                dashboardOccluded: false,
                force: false,
                pauseStateChanged: false,
                secondsSinceLastUpdate: 2.9
            )
        )
        XCTAssertTrue(
            LiveActivityDashboardPublishPolicy.shouldPublish(
                dashboardOccluded: false,
                force: false,
                pauseStateChanged: false,
                secondsSinceLastUpdate: 3
            )
        )
    }
}

final class LiveActivityRouteShapeTests: XCTestCase {
    private func ride(points: Int, spanDegrees: Double) -> [CLLocationCoordinate2D] {
        (0..<points).map { i in
            let t = Double(i) / Double(max(points - 1, 1))
            return CLLocationCoordinate2D(latitude: 41.0 + spanDegrees * 0.3 * t, longitude: 28.9 + spanDegrees * t)
        }
    }

    func testTooFewPointsOrTooShortRideHasNoShape() {
        XCTAssertNil(LiveActivityRouteShape.encode([]))
        XCTAssertNil(LiveActivityRouteShape.encode(ride(points: 1, spanDegrees: 0.1)))
        // ~11 m of GPS jitter must not be blown up into a fake route.
        XCTAssertNil(LiveActivityRouteShape.encode(ride(points: 50, spanDegrees: 0.0001)))
    }

    func testLongRideIsCappedAndKeepsEndpoints() throws {
        let shape = try XCTUnwrap(LiveActivityRouteShape.encode(ride(points: 5_000, spanDegrees: 0.2)))
        XCTAssertEqual(shape.count % 2, 0)
        XCTAssertLessThanOrEqual(shape.count, LiveActivityRouteShape.maxPoints * 2)

        let points = LiveActivityRouteShape.points(shape)
        // West → east: starts at the left edge, ends at the right edge (longer axis = 255).
        XCTAssertEqual(try XCTUnwrap(points.first).x, 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(points.last).x, 1, accuracy: 0.001)
        // North is up: heading north-east means the last point sits higher (smaller y).
        XCTAssertLessThan(try XCTUnwrap(points.last).y, try XCTUnwrap(points.first).y)
    }

    func testShapeFitsActivityPayloadBudget() throws {
        let shape = try XCTUnwrap(LiveActivityRouteShape.encode(ride(points: 20_000, spanDegrees: 1)))
        let state = TripRecordingAttributes.ContentState(
            elapsedSeconds: 36_000,
            distanceMeters: 999_999,
            currentSpeedKmh: 180,
            isPaused: false,
            vehiclePhotoRevision: String(repeating: "r", count: 64),
            effectiveStartedAt: .now,
            routeShape: shape
        )
        XCTAssertLessThan(try JSONEncoder().encode(state).count, 1_024)
    }

    func testPlannedRouteProgress() {
        XCTAssertNil(LiveActivityRouteShape.progress(totalMeters: nil, remainingMeters: 100))
        XCTAssertNil(LiveActivityRouteShape.progress(totalMeters: 1_000, remainingMeters: nil))
        XCTAssertNil(LiveActivityRouteShape.progress(totalMeters: 0, remainingMeters: 0))
        XCTAssertEqual(LiveActivityRouteShape.progress(totalMeters: 10_000, remainingMeters: 4_000), 0.6)
        XCTAssertEqual(LiveActivityRouteShape.progress(totalMeters: 10_000, remainingMeters: 3_996), 0.6)
        // Remaining can exceed the original route after a detour; never go below empty.
        XCTAssertEqual(LiveActivityRouteShape.progress(totalMeters: 10_000, remainingMeters: 12_000), 0)
        XCTAssertEqual(LiveActivityRouteShape.progress(totalMeters: 10_000, remainingMeters: 0), 1)
    }

    func testStateWithoutRouteShapeStillDecodes() throws {
        let legacy = #"{"elapsedSeconds":3,"distanceMeters":0,"currentSpeedKmh":0,"isPaused":false,"vehicleSystemImage":"car.side.fill","vehicleSymbolScaleX":-1}"#
        let state = try JSONDecoder().decode(TripRecordingAttributes.ContentState.self, from: Data(legacy.utf8))
        XCTAssertNil(state.routeShape)
        XCTAssertNil(state.routeProgress)
    }
}
