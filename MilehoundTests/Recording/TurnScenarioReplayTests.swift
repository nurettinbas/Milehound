import CoreLocation
import XCTest
@testable import Milehound

/// Returns one canned route; counts requests so a false reroute shows up.
private final class ScenarioRouteProvider: DrivingRouteProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    let route: DrivingRoute

    init(route: DrivingRoute) {
        self.route = route
    }

    var callCount: Int { lock.withLock { calls } }

    func route(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) async throws -> DrivingRoute {
        lock.withLock { calls += 1 }
        return route
    }
}

/// A drive along a synthetic street plan, in local metres (east, north) around a fixed origin.
struct TurnScenario {
    struct Corner {
        var along: Double
        var side: ManeuverSide?
        var stepIndex: Int
    }

    static let origin = CLLocationCoordinate2D(latitude: 41.0, longitude: 29.0)
    static let metresPerDegreeLat = 111_320.0
    static var metresPerDegreeLon: Double { metresPerDegreeLat * cos(origin.latitude * .pi / 180) }

    static func coordinate(_ east: Double, _ north: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: origin.latitude + north / metresPerDegreeLat,
            longitude: origin.longitude + east / metresPerDegreeLon
        )
    }

    /// Dense true path (one vertex per `spacing` metres) and its cumulative length.
    var path: [(east: Double, north: Double)] = []
    var cumulative: [Double] = []
    var corners: [Corner] = []
    var route: DrivingRoute

    /// - Parameters:
    ///   - legs: polylines in metres; each leg starts where the previous ended.
    ///   - instructions: one per junction between legs (legs.count - 1), Apple-style.
    ///   - mergesUTurns: fold a split median U-turn like `PlannedRouteStore.steps(_:)` does for MapKit.
    ///     `corners` then follow the merged steps.
    init(legs: [[(Double, Double)]], instructions: [String], spacing: Double = 2, mergesUTurns: Bool = false) {
        precondition(instructions.count == legs.count - 1)
        var stepLines: [[CLLocationCoordinate2D]] = []
        var stepLengths: [Double] = []
        var cornerAlong: [Double] = []
        for leg in legs {
            var line: [(Double, Double)] = []
            for (a, b) in zip(leg, leg.dropFirst()) {
                let length = hypot(b.0 - a.0, b.1 - a.1)
                let count = max(1, Int((length / spacing).rounded()))
                for i in 0..<count {
                    let t = Double(i) / Double(count)
                    line.append((a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t))
                }
            }
            line.append(leg.last!)
            if !path.isEmpty { cornerAlong.append(cumulative.last!) }
            for point in line where path.isEmpty || path.last! != point {
                if let last = path.last {
                    cumulative.append(cumulative.last! + hypot(point.0 - last.east, point.1 - last.north))
                } else {
                    cumulative.append(0)
                }
                path.append((point.0, point.1))
            }
            let coords = line.map { Self.coordinate($0.0, $0.1) }
            stepLines.append(coords)
            stepLengths.append(PlannedRouteProgress.cumulativeDistances(coords).last ?? 0)
        }
        // MapKit's shape: step 0 is a silent zero-length start; step k + 1 drives leg k and its
        // instruction is the junction at the end of that leg (the last one is the arrival).
        var steps: [RouteStep] = [RouteStep(instruction: "", distanceMeters: 0, at: stepLines.first?.first)]
        for (index, line) in stepLines.enumerated() {
            let next = index + 1 < stepLines.count ? stepLines[index + 1] : []
            steps.append(RouteStep(
                instruction: index < instructions.count ? instructions[index] : "Arrive at the destination",
                distanceMeters: stepLengths[index],
                at: line.last,
                turnAngle: next.isEmpty ? nil : ManeuverGeometry.turnAngle(incoming: line, outgoing: next)
            ))
        }
        corners = zip(cornerAlong, instructions).enumerated().map { offset, pair in
            let words = ManeuverClassifier.folded(pair.1).split(separator: " ").map(String.init)
            return Corner(along: pair.0, side: ManeuverClassifier.side(in: words), stepIndex: offset + 1)
        }
        if mergesUTurns {
            var index = 1
            var cornerIndex = 0
            while index + 2 < steps.count {
                if let side = ManeuverMerge.uTurnSide(steps[index], steps[index + 1]) {
                    corners[cornerIndex].side = side
                    corners.remove(at: cornerIndex + 1)
                    for later in corners.indices.dropFirst(cornerIndex + 1) { corners[later].stepIndex -= 1 }
                    steps = Array(steps[..<index])
                        + ManeuverMerge.mergingUTurns(Array(steps[index...(index + 2)]))
                        + Array(steps[(index + 3)...])
                }
                index += 1
                cornerIndex += 1
            }
        }
        let coordinates = path.map { Self.coordinate($0.east, $0.north) }
        route = DrivingRoute(
            coordinates: coordinates,
            distanceMeters: stepLengths.reduce(0, +),
            expectedTravelTime: stepLengths.reduce(0, +) / 10
        )
        route.steps = steps
    }

    var length: Double { cumulative.last ?? 0 }

    /// Position and heading on the true path at `along`.
    func pose(at along: Double) -> (east: Double, north: Double, course: Double) {
        let s = min(max(0, along), length)
        var index = 0
        while index < cumulative.count - 2, cumulative[index + 1] < s { index += 1 }
        let a = path[index], b = path[index + 1]
        let span = max(0.0001, cumulative[index + 1] - cumulative[index])
        let t = (s - cumulative[index]) / span
        var course = atan2(b.east - a.east, b.north - a.north) * 180 / .pi
        if course < 0 { course += 360 }
        return (a.east + (b.east - a.east) * t, a.north + (b.north - a.north) * t, course)
    }

    /// The first junction strictly ahead of `along`.
    func nextCorner(after along: Double) -> Corner? {
        corners.first { $0.along > along }
    }
}

/// Small deterministic noise source so failures reproduce exactly.
private struct SeededNoise {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next(_ range: ClosedRange<Double>) -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let unit = Double(state >> 11) / Double(1 << 53)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }
}

/// One fix fed to the store and what the card showed after it.
struct ReplayFrame {
    var trueAlong: Double
    var stepIndex: Int?
    var side: ManeuverSide?
    var kind: ManeuverKind?
    var distance: Double?
    var missedTurn: Bool
    var phase: TurnApproachState.Phase
}

@MainActor
final class TurnScenarioReplayTests: XCTestCase {
    /// A fix this close to a junction can honestly belong to either side of it.
    private let junctionSlack = 25.0

    private func drive(
        _ scenario: TurnScenario,
        speed: Double = 8,
        offsets: (Int, Double, Double) -> (Double, Double) = { _, _, _ in (0, 0) },
        until stopAlong: Double? = nil
    ) async -> (frames: [ReplayFrame], provider: ScenarioRouteProvider, store: PlannedRouteStore) {
        let provider = ScenarioRouteProvider(route: scenario.route)
        let store = PlannedRouteStore(provider: provider, isConnected: { true })
        var clock = Date(timeIntervalSince1970: 10_000)
        store.now = { clock }
        let end = scenario.route.coordinates.last!
        store.setDestination(
            PlannedRouteDestination(id: "scenario", name: "Scenario", coordinate: end),
            origin: scenario.route.coordinates.first!
        )
        await store.requestTask?.value

        var frames: [ReplayFrame] = []
        var along = 0.0
        var tick = 0
        let stop = stopAlong ?? (scenario.length - 60)
        while along < stop {
            let pose = scenario.pose(at: along)
            let (dx, dy) = offsets(tick, along, pose.course)
            let fix = TurnScenario.coordinate(pose.east + dx, pose.north + dy)
            store.noteVehicle(fix, course: pose.course, speed: speed)
            let shown = store.upcomingManeuver
            frames.append(ReplayFrame(
                trueAlong: along,
                stepIndex: shown?.stepIndex,
                side: shown?.kind.side,
                kind: shown?.kind,
                distance: shown?.distanceMeters,
                missedTurn: store.missedTurn,
                phase: store.turnApproach.phase
            ))
            tick += 1
            along += speed
            clock = clock.addingTimeInterval(1)
        }
        return (frames, provider, store)
    }

    /// Outside the slack around each junction, the card must name the junction actually ahead.
    private func assertShowsTheRealNextTurn(
        _ scenario: TurnScenario,
        _ frames: [ReplayFrame],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var wrong: [String] = []
        for frame in frames {
            guard let truth = scenario.nextCorner(after: frame.trueAlong) else { continue }
            let previous = scenario.corners.last { $0.along <= frame.trueAlong }
            if truth.along - frame.trueAlong < junctionSlack { continue }
            if let previous, frame.trueAlong - previous.along < junctionSlack { continue }
            if frame.stepIndex != truth.stepIndex || frame.side != truth.side {
                wrong.append(
                    "at \(Int(frame.trueAlong)) m: showed step \(frame.stepIndex.map(String.init) ?? "nil") "
                        + "\(frame.side.map { "\($0)" } ?? "nil"), expected step \(truth.stepIndex) \(truth.side.map { "\($0)" } ?? "nil")"
                )
            }
        }
        XCTAssertTrue(wrong.isEmpty, "Wrong turn shown:\n" + wrong.prefix(8).joined(separator: "\n"), file: file, line: line)
    }

    private func assertStepsNeverGoBack(_ frames: [ReplayFrame], file: StaticString = #filePath, line: UInt = #line) {
        var highest = -1
        for frame in frames {
            guard let step = frame.stepIndex else { continue }
            XCTAssertGreaterThanOrEqual(step, highest, "step went back at \(Int(frame.trueAlong)) m", file: file, line: line)
            highest = max(highest, step)
        }
    }

    // MARK: - Scenarios

    /// The route goes up one side of a divided boulevard and comes back down the other, 18 m apart.
    /// A fix pulled toward the far carriageway must not jump to the return leg (opposite turn, false miss).
    func testDividedBoulevardOutAndBackStaysOnOwnCarriageway() async {
        let scenario = TurnScenario(
            legs: [
                [(0, 0), (0, 400)],
                [(0, 400), (18, 400)],
                [(18, 400), (18, 0)],
                [(18, 0), (218, 0)],
            ],
            instructions: ["Turn right", "Turn right", "Turn left"]
        )
        let lean = [3.0, -2.0, 10.0, 1.0, -3.0, 10.5, 4.0, 0.0, 9.5, -1.0]
        let run = await drive(scenario, offsets: { tick, along, _ in
            // Only on the way up: pull east, toward the return carriageway.
            along < 380 ? (lean[tick % lean.count], 0) : (0, 0)
        }, until: 370)
        assertShowsTheRealNextTurn(scenario, run.frames)
        XCTAssertFalse(run.frames.contains { $0.missedTurn }, "a fix near the return leg was taken as a missed turn")
        XCTAssertEqual(run.provider.callCount, 1, "no reroute on the correct road")
        assertStepsNeverGoBack(run.frames)
    }

    /// Right, then left 40 m later. A fix that cuts the first corner must not flip the card to "left"
    /// before the car has turned.
    func testCornerCuttingFixDoesNotSkipToTheNextTurn() async {
        let scenario = TurnScenario(
            legs: [
                [(0, 0), (0, 300)],
                [(0, 300), (40, 300)],
                [(40, 300), (40, 600)],
            ],
            instructions: ["Turn right onto Elm St", "Turn left onto Oak Ave"]
        )
        let provider = ScenarioRouteProvider(route: scenario.route)
        let store = PlannedRouteStore(provider: provider, isConnected: { true })
        var clock = Date(timeIntervalSince1970: 10_000)
        store.now = { clock }
        store.setDestination(
            PlannedRouteDestination(id: "s", name: "S", coordinate: scenario.route.coordinates.last!),
            origin: scenario.route.coordinates.first!
        )
        await store.requestTask?.value

        for north in stride(from: 200.0, through: 288, by: 8) {
            store.noteVehicle(TurnScenario.coordinate(0, north), course: 0, speed: 8)
            clock = clock.addingTimeInterval(1)
        }
        XCTAssertEqual(store.upcomingManeuver?.stepIndex, 1)
        // Still heading north, 4 m short of the corner, the fix lands inside the corner.
        store.noteVehicle(TurnScenario.coordinate(6, 297), course: 0, speed: 8)
        XCTAssertEqual(store.upcomingManeuver?.stepIndex, 1, "card skipped ahead before the turn")
        XCTAssertEqual(store.upcomingManeuver?.kind.side, .right)
    }

    /// Short city blocks with alternating turns and everyday GPS noise.
    func testGridCityAlternatingTurns() async {
        let scenario = TurnScenario(
            legs: [
                [(0, 0), (0, 200)],
                [(0, 200), (80, 200)],
                [(80, 200), (80, 280)],
                [(80, 280), (160, 280)],
                [(160, 280), (160, 360)],
                [(160, 360), (0, 360)],
                [(0, 360), (0, 600)],
            ],
            instructions: [
                "Sağa dönün", "Sola dönün", "Sağa dönün", "Sola dönün", "Sola dönün", "Sağa dönün",
            ]
        )
        var noise = SeededNoise(seed: 7)
        let run = await drive(scenario, offsets: { _, _, _ in (noise.next(-5...5), noise.next(-5...5)) })
        assertShowsTheRealNextTurn(scenario, run.frames)
        XCTAssertFalse(run.frames.contains { $0.missedTurn })
        assertStepsNeverGoBack(run.frames)
    }

    /// A winding road (many vertices, thinned for display) before a junction: the distance on the card
    /// must match the real distance to the junction.
    func testDistanceToTurnAfterWindingRoad() async {
        var winding: [(Double, Double)] = []
        for i in stride(from: 0.0, through: 2_000, by: 1) {
            winding.append((4 * sin(i / 6), i))
        }
        let scenario = TurnScenario(
            legs: [
                winding,
                [winding.last!, (winding.last!.0, 2_300)],
                [(winding.last!.0, 2_300), (winding.last!.0 + 600, 2_300)],
            ],
            instructions: ["Continue onto Main St", "Turn right onto Bay Rd"],
            spacing: 1
        )
        XCTAssertGreaterThan(scenario.route.coordinates.count, PlannedRouteStore.maxDisplayPoints, "route must be thinned")
        let turn = scenario.corners[1].along
        let run = await drive(scenario, speed: 10, until: turn - 20)
        let near = run.frames.filter { turn - $0.trueAlong <= 300 && $0.stepIndex == 2 }
        XCTAssertFalse(near.isEmpty)
        let worst = near.map { abs(($0.distance ?? 0) - (turn - $0.trueAlong)) }.max() ?? 0
        XCTAssertLessThanOrEqual(worst, 15, "card distance off by \(Int(worst)) m before the turn")
    }

    /// The turn moment fires at most once per junction, and never for a junction already behind.
    private func assertOneMomentPerJunction(_ frames: [ReplayFrame], file: StaticString = #filePath, line: UInt = #line) {
        var entries: [Int: Int] = [:]
        var previous: TurnApproachState.Phase = .cruise
        for frame in frames {
            if frame.phase == .turnMoment, previous != .turnMoment, let step = frame.stepIndex {
                entries[step, default: 0] += 1
            }
            previous = frame.phase
        }
        for (step, count) in entries where count > 1 {
            XCTFail("turn moment fired \(count) times for step \(step)", file: file, line: line)
        }
    }

    func testGridCityFiresEachMomentOnce() async {
        let scenario = TurnScenario(
            legs: [
                [(0, 0), (0, 200)],
                [(0, 200), (80, 200)],
                [(80, 200), (80, 280)],
                [(80, 280), (160, 280)],
                [(160, 280), (160, 600)],
            ],
            instructions: ["Turn right", "Turn left", "Turn right", "Turn left"]
        )
        var noise = SeededNoise(seed: 21)
        let run = await drive(scenario, speed: 6, offsets: { _, _, _ in (noise.next(-4...4), noise.next(-4...4)) })
        assertOneMomentPerJunction(run.frames)
        assertStepsNeverGoBack(run.frames)
        let momentSteps = Set(run.frames.filter { $0.phase == .turnMoment }.compactMap(\.stepIndex))
        XCTAssertGreaterThanOrEqual(momentSteps.count, 3, "the moment should fire at the junctions, got \(momentSteps.sorted())")
    }

    /// Waiting at a red light just before a right turn: the fix wanders and the course swings while
    /// stopped. The card must keep the right turn and must not call a miss.
    func testStoppedAtTheJunctionKeepsTheTurn() async {
        let scenario = TurnScenario(
            legs: [
                [(0, 0), (0, 300)],
                [(0, 300), (300, 300)],
            ],
            instructions: ["Sağa dönün"]
        )
        let provider = ScenarioRouteProvider(route: scenario.route)
        let store = PlannedRouteStore(provider: provider, isConnected: { true })
        var clock = Date(timeIntervalSince1970: 10_000)
        store.now = { clock }
        store.setDestination(
            PlannedRouteDestination(id: "s", name: "S", coordinate: scenario.route.coordinates.last!),
            origin: scenario.route.coordinates.first!
        )
        await store.requestTask?.value
        for north in stride(from: 150.0, through: 290, by: 10) {
            store.noteVehicle(TurnScenario.coordinate(0, north), course: 0, speed: 10)
            clock = clock.addingTimeInterval(1)
        }
        var noise = SeededNoise(seed: 3)
        for _ in 0..<40 {
            let fix = TurnScenario.coordinate(noise.next(-6...6), 292 + noise.next(-6...6))
            store.noteVehicle(fix, course: noise.next(0...359), speed: noise.next(0...0.8))
            clock = clock.addingTimeInterval(1)
            XCTAssertEqual(store.upcomingManeuver?.stepIndex, 1)
            XCTAssertEqual(store.upcomingManeuver?.kind.side, .right)
            XCTAssertFalse(store.missedTurn)
        }
        XCTAssertEqual(provider.callCount, 1)
    }

    /// A motorway fork: keep right onto the exit at a shallow angle, the main road carrying on.
    func testMotorwayForkShowsKeepRightUntilTaken() async {
        let scenario = TurnScenario(
            legs: [
                [(0, 0), (0, 1_500)],
                [(0, 1_500), (60, 1_800), (200, 2_100)],
            ],
            instructions: ["Keep right at the fork"]
        )
        var noise = SeededNoise(seed: 11)
        let run = await drive(scenario, speed: 30, offsets: { _, _, _ in (noise.next(-6...6), noise.next(-6...6)) })
        let approaching = run.frames.filter { $0.trueAlong < 1_480 && $0.trueAlong > 900 }
        XCTAssertFalse(approaching.isEmpty)
        for frame in approaching {
            XCTAssertEqual(frame.kind, .keep(.right), "at \(Int(frame.trueAlong)) m")
        }
        XCTAssertFalse(run.frames.contains { $0.missedTurn })
    }

    /// A median gap: Apple says "Turn left", then "Bear left" 20 m on. Folded, the card shows one U-turn
    /// all the way in, fires one moment, never calls a miss, and then names the right turn after it.
    func testMedianUTurnShowsOneUTurn() async {
        let scenario = TurnScenario(
            legs: [
                [(0, 0), (0, 300)],
                [(0, 300), (-20, 300)],
                [(-20, 300), (-20, 100)],
                [(-20, 100), (-220, 100)],
            ],
            instructions: ["Turn left", "Bear left", "Turn right"],
            mergesUTurns: true
        )
        XCTAssertEqual(scenario.route.steps.count, 4, "silent start, U-turn, right turn, arrival")
        XCTAssertEqual(scenario.corners.map(\.side), [.left, .right])
        var noise = SeededNoise(seed: 17)
        let run = await drive(scenario, speed: 6, offsets: { _, _, _ in (noise.next(-3...3), noise.next(-3...3)) })
        let approaching = run.frames.filter { $0.trueAlong > 40 && $0.trueAlong < 280 }
        XCTAssertFalse(approaching.isEmpty)
        for frame in approaching {
            XCTAssertEqual(frame.kind, .uTurn(.left), "at \(Int(frame.trueAlong)) m")
        }
        assertShowsTheRealNextTurn(scenario, run.frames)
        assertOneMomentPerJunction(run.frames)
        assertStepsNeverGoBack(run.frames)
        XCTAssertFalse(run.frames.contains { $0.missedTurn }, "the U-turn was taken as a missed turn")
        XCTAssertEqual(run.provider.callCount, 1, "no reroute on the correct road")
    }

    // MARK: Recorded drives

    /// Recorded drives in MilehoundTests/Fixtures/RouteTraces replay with the same checks.
    func testRecordedTracesReplay() async throws {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/RouteTraces", isDirectory: true)
        let urls = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !urls.isEmpty else {
            throw XCTSkip("No recorded drives yet: see scripts/trace_to_fixture.py.")
        }
        for url in urls {
            let trace = try JSONDecoder().decode(RouteTraceFixture.self, from: Data(contentsOf: url))
            let failures = await RouteTraceReplay.run(trace)
            XCTAssertTrue(failures.isEmpty, "\(url.lastPathComponent):\n" + failures.prefix(10).joined(separator: "\n"))
        }
    }

    /// The replay harness itself: a scenario turned into a fixture, with a hand-written expectation.
    func testReplayHarnessOnASyntheticDrive() async {
        let scenario = TurnScenario(
            legs: [[(0, 0), (0, 400)], [(0, 400), (18, 400)], [(18, 400), (18, 0)], [(18, 0), (218, 0)]],
            instructions: ["Turn right", "Turn right", "Turn left"]
        )
        var fixes: [RouteTraceFixture.Fix] = []
        var noise = SeededNoise(seed: 5)
        for (tick, along) in stride(from: 0.0, through: 360, by: 8).enumerated() {
            let pose = scenario.pose(at: along)
            let fix = TurnScenario.coordinate(pose.east + noise.next(-2...10), pose.north)
            fixes.append(.init(t: Double(tick), lat: fix.latitude, lon: fix.longitude, course: pose.course, speed: 8))
        }
        let end = scenario.route.coordinates.last!
        let trace = RouteTraceFixture(
            destination: [end.latitude, end.longitude],
            routes: [.init(
                fromFix: 0,
                coordinates: scenario.route.coordinates.map { [$0.latitude, $0.longitude] },
                distanceMeters: scenario.route.distanceMeters,
                expectedTravelTime: scenario.route.expectedTravelTime,
                steps: scenario.route.steps.map(RouteTraceFixture.Step.init)
            )],
            fixes: fixes,
            expectations: [.init(from: 0, to: 40, side: "right")]
        )
        let failures = await RouteTraceReplay.run(trace)
        XCTAssertTrue(failures.isEmpty, failures.prefix(10).joined(separator: "\n"))
        // And it does flag a wrong expectation.
        var wrong = trace
        wrong.expectations = [.init(from: 0, to: 40, side: "left")]
        let flagged = await RouteTraceReplay.run(wrong)
        XCTAssertFalse(flagged.isEmpty)
    }
}

/// Serves the recorded routes in order: the first request gets the first route, a reroute the next.
private final class RecordedRouteProvider: DrivingRouteProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var served = 0
    private let routes: [DrivingRoute]

    init(routes: [DrivingRoute]) { self.routes = routes }

    func route(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) async throws -> DrivingRoute {
        lock.withLock {
            defer { served += 1 }
            return routes[min(served, routes.count - 1)]
        }
    }
}

/// Drives a recorded trace through a real `PlannedRouteStore` and lists what looked wrong.
@MainActor
enum RouteTraceReplay {
    /// A car this close to its own road and heading along it is plainly on the route.
    static let onRouteMeters = 15.0
    static let onRouteDegrees = 45.0

    static func run(_ trace: RouteTraceFixture) async -> [String] {
        guard trace.destination.count == 2, let first = trace.fixes.first, !trace.routes.isEmpty else {
            return ["empty trace"]
        }
        let routes = trace.routes.map(\.drivingRoute)
        let provider = RecordedRouteProvider(routes: routes)
        let store = PlannedRouteStore(provider: provider, isConnected: { true })
        let origin = Date(timeIntervalSince1970: 50_000)
        var clock = origin
        store.now = { clock }
        store.setDestination(
            PlannedRouteDestination(
                id: "trace", name: "Trace",
                coordinate: CLLocationCoordinate2D(latitude: trace.destination[0], longitude: trace.destination[1])
            ),
            origin: CLLocationCoordinate2D(latitude: first.lat, longitude: first.lon)
        )
        await store.requestTask?.value

        var failures: [String] = []
        var highestStep = -1
        var routeKey = store.route
        var moments: [Int: Int] = [:]
        var previousPhase: TurnApproachState.Phase = .cruise
        for fix in trace.fixes {
            clock = origin.addingTimeInterval(fix.t)
            let vehicle = CLLocationCoordinate2D(latitude: fix.lat, longitude: fix.lon)
            store.noteVehicle(vehicle, course: fix.course, speed: fix.speed)
            if store.requestTask != nil {
                await store.requestTask?.value
            }
            if store.route != routeKey {
                routeKey = store.route
                highestStep = -1
                moments = [:]
            }
            let shown = store.upcomingManeuver
            let label = "t=\(fix.t)s"
            if let step = shown?.stepIndex {
                if step < highestStep { failures.append("\(label): step went back \(highestStep) → \(step)") }
                highestStep = max(highestStep, step)
            }
            let phase = store.turnApproach.phase
            if phase == .turnMoment, previousPhase != .turnMoment, let step = shown?.stepIndex {
                moments[step, default: 0] += 1
                if moments[step]! > 1 { failures.append("\(label): turn moment again for step \(step)") }
            }
            previousPhase = phase
            if store.missedTurn, let route = store.route, plainlyOnRoute(vehicle, course: fix.course, speed: fix.speed, route: route) {
                failures.append("\(label): missed turn while on the route")
            }
            for expectation in trace.expectations where fix.t >= expectation.from && fix.t <= expectation.to {
                let side = shown?.kind.side.map { "\($0)" } ?? "none"
                if side != expectation.side {
                    failures.append("\(label): showed \(side), expected \(expectation.side)")
                }
            }
        }
        return failures
    }

    private static func plainlyOnRoute(
        _ vehicle: CLLocationCoordinate2D,
        course: Double,
        speed: Double,
        route: DrivingRoute
    ) -> Bool {
        guard speed >= 3, course >= 0 else { return false }
        let cumulative = PlannedRouteProgress.cumulativeDistances(route.coordinates)
        guard let nearest = RouteMatcher.best(
            vehicle: vehicle, heading: course, range: 0...max(0, route.coordinates.count - 2),
            coordinates: route.coordinates, cumulative: cumulative
        ) else { return false }
        return nearest.measure.offRouteMeters <= onRouteMeters
            && nearest.measure.segmentBearing >= 0
            && PlannedRouteProgress.angleDelta(course, nearest.measure.segmentBearing) <= onRouteDegrees
    }
}
