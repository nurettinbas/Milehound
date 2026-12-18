import Foundation
import SwiftData

/// Rebuilds one vehicle's fuel calibration and re-estimates its trips off the main actor.
/// Both steps read every trip's GPS points, which used to freeze the edit panel on long histories.
@ModelActor
actor TripFuelRecomputeWorker {
    func recompute(vehicleID: UUID) {
        TripFuelCalibrationService.rebuild(for: vehicleID, in: modelContext)
        TripFuelCalibrationService.recomputeVehicleTrips(vehicleID: vehicleID, in: modelContext)
        try? modelContext.save()
    }
}

/// Coalesces requests: one run per vehicle at a time, a request during a run schedules one more.
@MainActor
final class TripFuelRecomputeScheduler {
    static let shared = TripFuelRecomputeScheduler()

    private var running: Set<UUID> = []
    private var pending: Set<UUID> = []
    private var worker: TripFuelRecomputeWorker?
    private let container: () -> ModelContainer

    init(container: @escaping () -> ModelContainer = { AppServices.modelContainer }) {
        self.container = container
    }

    /// Call after the main context saved the change that moved the calibration inputs.
    func schedule(vehicleID: UUID, onFinished: (@MainActor () -> Void)? = nil) {
        guard !running.contains(vehicleID) else {
            pending.insert(vehicleID)
            return
        }
        running.insert(vehicleID)
        let worker = resolvedWorker()
        Task(priority: .utility) { @MainActor in
            await worker.recompute(vehicleID: vehicleID)
            self.running.remove(vehicleID)
            onFinished?()
            if self.pending.remove(vehicleID) != nil {
                self.schedule(vehicleID: vehicleID, onFinished: onFinished)
            }
        }
    }

    private func resolvedWorker() -> TripFuelRecomputeWorker {
        if let worker { return worker }
        let created = TripFuelRecomputeWorker(modelContainer: container())
        worker = created
        return created
    }
}
