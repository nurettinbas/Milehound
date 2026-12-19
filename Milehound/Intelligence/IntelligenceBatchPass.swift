import Foundation

/// Background model work (category fallback, trip titles, digest text) is skipped in Low Power
/// Mode and when the device is hot. Work the user is waiting for is never held back by this.
enum IntelligenceBackgroundPolicy {
    static func allowsBackgroundWork(
        lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
        thermal: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    ) -> Bool {
        !lowPower && thermal != .serious && thermal != .critical
    }
}

/// IDs a background pass has already sent to the model, so each record is asked once.
/// Newest `limit` IDs are kept.
@MainActor
struct IntelligenceAttemptLedger {
    let key: String
    let limit: Int
    var defaults: UserDefaults = .standard

    func ids() -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    func append(_ newIDs: [String]) {
        guard !newIDs.isEmpty else { return }
        defaults.set(Array((ids() + newIDs).suffix(limit)), forKey: key)
    }

    func remove(_ removed: Set<String>) {
        guard !removed.isEmpty else { return }
        defaults.set(ids().filter { !removed.contains($0) }, forKey: key)
    }

    func reset() {
        defaults.removeObject(forKey: key)
    }
}

/// One pending pass at a time; a new request replaces the waiting one. Passes start after
/// `delay` so launch and tab switches settle first.
@MainActor
final class IntelligencePassScheduler {
    private var task: Task<Void, Never>?

    func schedule(delay: Duration, _ body: @escaping @MainActor () async -> Void) {
        task?.cancel()
        task = Task(priority: .utility) { @MainActor in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await body()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
