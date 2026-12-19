import Foundation

/// Who is waiting for a model call. The on-device model is one shared resource: calls run one
/// at a time, and a call the user is waiting for goes first and cancels running background work.
enum IntelligencePriority: Sendable, Equatable {
    /// The user asked, or the text is on screen now (Ask panel, note chip, Stats line, receipt).
    case user
    /// Passes and prepared text (category fallback, trip titles, digest, recap).
    case background
}

@MainActor
final class IntelligenceCallQueue {
    private struct Waiter {
        var priority: IntelligencePriority
        var continuation: CheckedContinuation<Void, Never>
    }

    private var isRunning = false
    private var runningPriority: IntelligencePriority?
    private var cancelRunning: (() -> Void)?
    private var waiters: [Waiter] = []

    var isBusy: Bool { isRunning }
    var waitingCount: Int { waiters.count }
    /// Background calls cancelled because the user needed the model. A pass compares this before
    /// and after a call: a preempted record was never really asked, so it is retried later.
    private(set) var preemptionCount = 0

    /// Runs `work` when its turn comes. Returns nil when cancelled or preempted.
    func run<T: Sendable>(
        _ priority: IntelligencePriority,
        _ work: @escaping @Sendable () async throws -> T
    ) async -> T? {
        await acquire(priority)
        defer { release() }
        guard !Task.isCancelled else { return nil }
        let task = Task { try await work() }
        runningPriority = priority
        cancelRunning = { task.cancel() }
        return await withTaskCancellationHandler {
            try? await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func acquire(_ priority: IntelligencePriority) async {
        if !isRunning {
            isRunning = true
            return
        }
        if priority == .user, runningPriority == .background, let cancel = cancelRunning {
            preemptionCount += 1
            cancelRunning = nil
            cancel()
        }
        await withCheckedContinuation { continuation in
            let waiter = Waiter(priority: priority, continuation: continuation)
            if priority == .user, let firstBackground = waiters.firstIndex(where: { $0.priority == .background }) {
                waiters.insert(waiter, at: firstBackground)
            } else {
                waiters.append(waiter)
            }
        }
    }

    private func release() {
        runningPriority = nil
        cancelRunning = nil
        guard !waiters.isEmpty else {
            isRunning = false
            return
        }
        // The slot passes straight to the next caller; `isRunning` stays true.
        waiters.removeFirst().continuation.resume()
    }
}
