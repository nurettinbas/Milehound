import CoreLocation
import Foundation

/// A recorded drive: the route(s) MapKit gave and every fix, so a confusing junction can be replayed
/// in a test exactly as it happened.
///
/// The recorder exists only in DEBUG builds. It writes to the app's own Documents/route-traces folder,
/// never to `DevLog` (which leaves the device in support mails and must not hold coordinates).
struct RouteTraceFixture: Codable, Equatable {
    struct Step: Codable, Equatable {
        var instruction: String
        var distanceMeters: Double
        /// The junction the instruction describes (end of the step's line).
        var at: [Double]?
        var turnAngle: Double?

        init(_ step: RouteStep) {
            instruction = step.instruction
            distanceMeters = step.distanceMeters
            at = step.maneuver.map { [$0.latitude, $0.longitude] }
            turnAngle = step.turnAngle
        }

        var routeStep: RouteStep {
            RouteStep(
                instruction: instruction,
                distanceMeters: distanceMeters,
                at: at.flatMap { $0.count == 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil },
                turnAngle: turnAngle
            )
        }
    }

    struct Route: Codable, Equatable {
        /// Fix index from which this route was in use (0 for the first).
        var fromFix: Int
        var coordinates: [[Double]]
        var distanceMeters: Double
        var expectedTravelTime: Double
        var steps: [Step]

        var drivingRoute: DrivingRoute {
            DrivingRoute(
                coordinates: coordinates.compactMap { $0.count == 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil },
                distanceMeters: distanceMeters,
                expectedTravelTime: expectedTravelTime,
                steps: steps.map(\.routeStep)
            )
        }
    }

    struct Fix: Codable, Equatable {
        /// Seconds since the first fix.
        var t: Double
        var lat: Double
        var lon: Double
        var course: Double
        var speed: Double
        /// What the app showed after this fix when it was recorded. Not used by the replay checks.
        var shownStep: Int?
        var shownSide: String?
    }

    /// "Between these seconds the card should have said this side", added by hand for a drive where
    /// the card was wrong.
    struct Expectation: Codable, Equatable {
        var from: Double
        var to: Double
        var side: String
    }

    var destination: [Double]
    var routes: [Route]
    var fixes: [Fix]
    var expectations: [Expectation] = []
}

#if DEBUG
/// Appends one JSON object per line: a `route` line whenever a route is applied, a `fix` line per GPS fix.
final class RouteTraceRecorder: @unchecked Sendable {
    static let shared = RouteTraceRecorder()
    /// Older traces beyond this many are removed when a new one starts.
    static let keepFiles = 20

    private let queue = DispatchQueue(label: "com.milehound.routetrace", qos: .utility)
    private var handle: FileHandle?
    private var startedAt: Date?
    private var fixCount = 0
    private let enabled: Bool

    private init() {
        // Unit and UI tests never write traces.
        let environment = ProcessInfo.processInfo.environment
        enabled = environment["XCTestConfigurationFilePath"] == nil && !UITestSupport.isEnabled
    }

    static var directory: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("route-traces", isDirectory: true)
    }

    func begin(destination: CLLocationCoordinate2D, now: Date) {
        guard enabled else { return }
        queue.async { [self] in
            try? handle?.close()
            handle = nil
            guard let directory = Self.directory else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            prune(directory)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let url = directory.appendingPathComponent("trace-\(formatter.string(from: now)).jsonl")
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handle = try? FileHandle(forWritingTo: url)
            startedAt = now
            fixCount = 0
            write(["type": "destination", "coordinate": [destination.latitude, destination.longitude]])
        }
    }

    func route(_ route: DrivingRoute) {
        guard enabled else { return }
        let steps = route.steps.map(RouteTraceFixture.Step.init)
        let coordinates = route.coordinates.map { [$0.latitude, $0.longitude] }
        queue.async { [self] in
            guard handle != nil else { return }
            let encodedSteps = (try? JSONEncoder().encode(steps)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? []
            write([
                "type": "route",
                "fromFix": fixCount,
                "coordinates": coordinates,
                "distanceMeters": route.distanceMeters,
                "expectedTravelTime": route.expectedTravelTime,
                "steps": encodedSteps,
            ])
        }
    }

    // swiftlint:disable:next function_parameter_count
    func fix(
        vehicle: CLLocationCoordinate2D,
        course: CLLocationDirection,
        speed: CLLocationSpeed,
        now: Date,
        along: CLLocationDistance?,
        offRoute: CLLocationDistance?,
        passed: Int,
        shown: UpcomingManeuver?,
        phase: TurnApproachState.Phase,
        missedTurn: Bool
    ) {
        guard enabled else { return }
        queue.async { [self] in
            guard handle != nil, let startedAt else { return }
            var line: [String: Any] = [
                "type": "fix",
                "t": (now.timeIntervalSince(startedAt) * 10).rounded() / 10,
                "lat": vehicle.latitude,
                "lon": vehicle.longitude,
                "course": (course * 10).rounded() / 10,
                "speed": (speed * 10).rounded() / 10,
                "passed": passed,
                "phase": "\(phase)",
                "missed": missedTurn,
            ]
            if let along { line["along"] = along.rounded() }
            if let offRoute { line["off"] = (offRoute * 10).rounded() / 10 }
            if let shown {
                line["shownStep"] = shown.stepIndex
                line["shownSide"] = shown.kind.side.map { "\($0)" } ?? "none"
                line["kind"] = "\(shown.kind)"
                line["dist"] = shown.distanceMeters
            }
            fixCount += 1
            write(line)
        }
    }

    func end() {
        guard enabled else { return }
        queue.async { [self] in
            try? handle?.close()
            handle = nil
            startedAt = nil
        }
    }

    private func write(_ object: [String: Any]) {
        guard let handle,
              var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        else { return }
        data.append(0x0A)
        try? handle.write(contentsOf: data)
    }

    private func prune(_ directory: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let traces = files.filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in traces.dropFirst(Self.keepFiles - 1) {
            try? FileManager.default.removeItem(at: old)
        }
    }
}
#endif
