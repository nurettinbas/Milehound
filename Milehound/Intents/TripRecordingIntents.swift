import AppIntents
import Foundation

@MainActor
private func performRecordingShortcut(_ request: () -> Void) {
    AppServices.bootstrapRecordingIfNeeded()
    request()
    AppServices.runtime.processPendingRecordingRequests()
}

/// `LiveActivityIntent` is required so Siri/Shortcuts can start a Live Activity /
/// Dynamic Island presentation while the app stays in the background
/// (`openAppWhenRun = false`). Plain `AppIntent` hits ActivityKit `visibility`.
struct StartTripRecordingIntent: LiveActivityIntent {
    nonisolated static var title: LocalizedStringResource { "shortcut.start.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("shortcut.start.description")
    }
    // AppIntent requires a Bool literal (not a runtime value). Always silent like
    // stop/pause/resume so Siri/Shortcuts/CarPlay don't force Face ID via App Lock.
    // If confirmExternalRecordingStart is on, awaitingExternalStartConfirmation waits
    // until the user next opens the app (ContentView alert).
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var isDiscoverable: Bool { true }

    /// Required (non-optional): optional `AppEntity` params often fail App Intents
    /// metadata export, so Shortcuts shows a bare "Start trip" with no Vehicle field.
    @Parameter(title: "shortcut.start.vehicle")
    var vehicle: VehicleEntity

    init() {}

    init(vehicle: VehicleEntity) {
        self.vehicle = vehicle
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Start trip \(\.$vehicle)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        performRecordingShortcut {
            ShortcutStartVehicleSelection.apply(
                vehicleID: vehicle.id,
                using: AppServices.runtime.tripRecordingService
            )
            RecordingControlBridge.requestStartFromControlSurface()
        }
        let recording = AppServices.runtime.tripRecordingService
        if recording.state.isActiveSession, let startedAt = recording.recordingStartedAt {
            let mark = RecordingVehicleMarkSnapshot.makeCached(
                for: recording.activeRecordingVehicleForLiveActivity()
            )
            await RecordingLiveActivityService.startOnCurrentTask(
                startedAt: startedAt,
                elapsed: recording.elapsedTime,
                distanceMeters: recording.currentDistanceMeters,
                currentSpeedKmh: Int(max(0, recording.currentSpeedMps) * 3.6),
                isPaused: recording.state == .paused,
                vehicleSystemImage: mark.systemImage,
                vehicleSymbolScaleX: mark.symbolScaleX,
                vehiclePhotoRevision: mark.photoRevision
            )
        }
        return .result(dialog: IntentDialog("shortcut.start.success"))
    }
}

/// Shared orchestration for Shortcuts Start trip + unit tests.
enum ShortcutStartVehicleSelection {
    /// Sets the recording vehicle when Shortcuts passed a known id; unknown/deleted ids are ignored.
    @MainActor
    static func apply(vehicleID: UUID?, using recording: TripRecordingService) {
        guard let vehicleID else { return }
        recording.setRecordingVehicle(vehicleID)
    }
}

struct StopTripRecordingIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "shortcut.stop.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("shortcut.stop.description")
    }
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var isDiscoverable: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        performRecordingShortcut {
            RecordingControlBridge.requestStopFromControlSurface()
        }
        return .result(dialog: IntentDialog("shortcut.stop.success"))
    }
}

struct PauseTripRecordingIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "shortcut.pause.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("shortcut.pause.description")
    }
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var isDiscoverable: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        performRecordingShortcut {
            RecordingControlBridge.requestPauseFromControlSurface()
        }
        return .result(dialog: IntentDialog("shortcut.pause.success"))
    }
}

struct ResumeTripRecordingIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "shortcut.resume.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("shortcut.resume.description")
    }
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var isDiscoverable: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        performRecordingShortcut {
            RecordingControlBridge.requestResumeFromControlSurface()
        }
        return .result(dialog: IntentDialog("shortcut.resume.success"))
    }
}

struct TodayKmQueryIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "shortcut.today.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription(
            "shortcut.today.description",
            resultValueName: "shortcut.today.result"
        )
    }
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var isDiscoverable: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let output = await IntentQueryRunner.run(MilehoundQuery(topic: .distance, period: .today))
        guard let answer = output.answer else { return .result(value: output.sentence) }
        if case .distance(let meters)? = answer.primary {
            return .result(value: DateFormatters.formatDistance(meters))
        }
        return .result(value: DateFormatters.formatDistance(TodayKmProvider.todayKilometers() * 1_000))
    }
}

struct MilehoundShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor { .blue }

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartTripRecordingIntent(),
            phrases: [
                "Yolculuğu başlat \(\.$vehicle) \(.applicationName)",
                "\(.applicationName) ile \(\.$vehicle) yolculuğu başlat",
                "Start \(\.$vehicle) trip in \(.applicationName)",
                "Start trip with \(\.$vehicle) in \(.applicationName)"
            ],
            shortTitle: "shortcut.start.title",
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: PauseTripRecordingIntent(),
            phrases: [
                "Yolculuğu duraklat \(.applicationName)",
                "\(.applicationName) yolculuğu duraklat",
                "Pause trip in \(.applicationName)",
                "Pause trip with \(.applicationName)"
            ],
            shortTitle: "shortcut.pause.title",
            systemImageName: "pause.circle"
        )
        AppShortcut(
            intent: ResumeTripRecordingIntent(),
            phrases: [
                "Yolculuğu sürdür \(.applicationName)",
                "\(.applicationName) yolculuğu sürdür",
                "Resume trip in \(.applicationName)",
                "Resume trip with \(.applicationName)"
            ],
            shortTitle: "shortcut.resume.title",
            systemImageName: "playpause.circle"
        )
        AppShortcut(
            intent: StopTripRecordingIntent(),
            phrases: [
                "Yolculuğu bitir \(.applicationName)",
                "\(.applicationName) yolculuğu bitir",
                "\(.applicationName) ile yolculuğu bitir",
                "End trip in \(.applicationName)",
                "End trip with \(.applicationName)"
            ],
            shortTitle: "shortcut.stop.title",
            systemImageName: "stop.circle"
        )
        AppShortcut(
            intent: PeriodSummaryIntent(),
            phrases: [
                "\(.applicationName) \(\.$period) kaç km yaptım",
                "\(.applicationName) ile \(\.$period) ne kadar yol yaptım",
                "How far did I drive \(\.$period) in \(.applicationName)",
                "\(.applicationName) distance \(\.$period)"
            ],
            shortTitle: "intent.period_summary.title",
            systemImageName: "road.lanes"
        )
        AppShortcut(
            intent: ExpenseQueryIntent(),
            phrases: [
                "\(.applicationName) \(\.$period) ne kadar harcadım",
                "\(.applicationName) ile \(\.$question)",
                "How much did I spend \(\.$period) in \(.applicationName)",
                "\(.applicationName) \(\.$question)"
            ],
            shortTitle: "intent.expense_query.title",
            systemImageName: "turkishlirasign.circle"
        )
        AppShortcut(
            intent: NextServiceIntent(),
            phrases: [
                "\(.applicationName) bakım ne zaman",
                "\(.applicationName) ile sıradaki bakım",
                "When is my next service in \(.applicationName)",
                "\(.applicationName) next service"
            ],
            shortTitle: "intent.next_service.title",
            systemImageName: "wrench.and.screwdriver"
        )
        AppShortcut(
            intent: FuelRangeIntent(),
            phrases: [
                "\(.applicationName) depoda ne kadar yakıt var",
                "\(.applicationName) menzil",
                "How much range is left in \(.applicationName)",
                "\(.applicationName) fuel range"
            ],
            shortTitle: "intent.fuel_range.title",
            systemImageName: "fuelpump"
        )
        AppShortcut(
            intent: LastTripIntent(),
            phrases: [
                "\(.applicationName) son yolculuğum",
                "\(.applicationName) ile son yolculuk",
                "Show my last trip in \(.applicationName)",
                "\(.applicationName) last trip"
            ],
            shortTitle: "intent.last_trip.title",
            systemImageName: "car"
        )
    }
}
