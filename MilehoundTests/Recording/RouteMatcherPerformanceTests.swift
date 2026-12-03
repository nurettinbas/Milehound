import CoreLocation
import Observation
import XCTest
@testable import Milehound

/// The matcher runs on every GPS fix while recording. These keep its cost visible next to the old
/// whole-route scan; Xcode stores the baselines, no thresholds are invented here.
@MainActor
final class RouteMatcherPerformanceTests: XCTestCase {
    /// A long winding route at the display budget (1 500 vertices, ~15 km).
    private lazy var route: (coords: [CLLocationCoordinate2D], cumulative: [Double]) = {
        let coords = (0..<PlannedRouteStore.maxDisplayPoints).map { i -> CLLocationCoordinate2D in
            let along = Double(i) * 10
            return TurnScenario.coordinate(60 * sin(along / 400), along)
        }
        return (coords, PlannedRouteProgress.cumulativeDistances(coords))
    }()

    /// 1 000 fixes driven along the route at 10 m/s.
    private var fixes: [CLLocationCoordinate2D] {
        (0..<1_000).map { i in
            let along = Double(i) * 10
            return TurnScenario.coordinate(60 * sin(along / 400) + 3, along)
        }
    }

    func testMatcherCostPerDrive() {
        let route = route
        let fixes = fixes
        measure(metrics: [XCTClockMetric(), XCTCPUMetric()]) {
            var matcher = RouteMatcher()
            var now = Date(timeIntervalSince1970: 0)
            for fix in fixes {
                _ = matcher.match(vehicle: fix, course: 0, speed: 10, now: now,
                                  coordinates: route.coords, cumulative: route.cumulative)
                now = now.addingTimeInterval(1)
            }
        }
    }

    func testWholeRouteScanCostPerDrive() {
        let route = route
        let fixes = fixes
        measure(metrics: [XCTClockMetric(), XCTCPUMetric()]) {
            for fix in fixes {
                _ = PlannedRouteProgress.measure(vehicle: fix, along: route.coords, cumulative: route.cumulative)
            }
        }
    }

    /// The window keeps the matcher from scanning the whole line on a normal fix.
    func testMatcherIsCheaperThanTheWholeRouteScan() {
        let route = route
        let fixes = fixes
        func time(_ body: () -> Void) -> TimeInterval {
            var best = TimeInterval.infinity
            for _ in 0..<3 {
                let start = CFAbsoluteTimeGetCurrent()
                body()
                best = min(best, CFAbsoluteTimeGetCurrent() - start)
            }
            return best
        }
        let windowed = time {
            var matcher = RouteMatcher()
            var now = Date(timeIntervalSince1970: 0)
            for fix in fixes {
                _ = matcher.match(vehicle: fix, course: 0, speed: 10, now: now,
                                  coordinates: route.coords, cumulative: route.cumulative)
                now = now.addingTimeInterval(1)
            }
        }
        let whole = time {
            for fix in fixes {
                _ = PlannedRouteProgress.measure(vehicle: fix, along: route.coords, cumulative: route.cumulative)
            }
        }
        XCTAssertLessThan(windowed, whole, "windowed \(windowed) s vs whole-route \(whole) s")
    }

    /// A repeated fix must not republish the card's inputs: SwiftUI would redraw for nothing.
    func testSameFixDoesNotRepublish() async {
        let scenario = TurnScenario(legs: [[(0, 0), (0, 600)], [(0, 600), (300, 600)]], instructions: ["Turn right"])
        final class Provider: DrivingRouteProviding, @unchecked Sendable {
            let route: DrivingRoute
            init(_ route: DrivingRoute) { self.route = route }
            func route(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async throws -> DrivingRoute { route }
        }
        let store = PlannedRouteStore(provider: Provider(scenario.route), isConnected: { true })
        let clock = Date(timeIntervalSince1970: 1_000)
        store.now = { clock }
        store.setDestination(
            PlannedRouteDestination(id: "p", name: "P", coordinate: scenario.route.coordinates.last!),
            origin: scenario.route.coordinates.first!
        )
        await store.requestTask?.value
        let fix = TurnScenario.coordinate(0, 200)
        store.noteVehicle(fix, course: 0, speed: 0)

        var changed = false
        withObservationTracking {
            _ = store.upcomingManeuver
            _ = store.turnApproach
            _ = store.remainingMeters
        } onChange: {
            changed = true
        }
        store.noteVehicle(fix, course: 0, speed: 0)
        XCTAssertFalse(changed, "an identical fix republished observed state")
    }
}
