import Foundation
import SwiftData

/// Re-learns one vehicle's fuel calibration. Reads the GPS points of measured trips; writes only the
/// calibration row, never a trip.
///
/// Call it from a detached task. A `@ModelActor` runs on the main thread when a main-actor task
/// awaits it, which froze the expense form on Save.
@ModelActor
actor TripFuelRecomputeWorker {
    func rebuildCalibration(vehicleID: UUID) {
        TripFuelCalibrationService.rebuild(for: vehicleID, in: modelContext)
        try? modelContext.save()
    }
}

/// Coalesces requests: one run per vehicle at a time, a request during a run schedules one more.
@MainActor
final class TripFuelRecomputeScheduler {
    static let shared = TripFuelRecomputeScheduler()

    private var running: Set<UUID> = []
    private var pending: Set<UUID> = []
    private let container: () -> ModelContainer

    init(container: @escaping () -> ModelContainer = { AppServices.modelContainer }) {
        self.container = container
    }

    /// Call after the main context saved the change that moved the calibration inputs.
    func schedule(vehicleID: UUID, onFinished: (@Sendable @MainActor () -> Void)? = nil) {
        guard !running.contains(vehicleID) else {
            pending.insert(vehicleID)
            return
        }
        running.insert(vehicleID)
        let container = container()
        Task.detached(priority: .utility) {
            // A new worker per run: its context must not hold rows from before the latest save.
            await TripFuelRecomputeWorker(modelContainer: container).rebuildCalibration(vehicleID: vehicleID)
            await self.finish(vehicleID: vehicleID, onFinished: onFinished)
        }
    }

    private func finish(vehicleID: UUID, onFinished: (@Sendable @MainActor () -> Void)?) {
        running.remove(vehicleID)
        onFinished?()
        if pending.remove(vehicleID) != nil {
            schedule(vehicleID: vehicleID, onFinished: onFinished)
        }
    }
}
