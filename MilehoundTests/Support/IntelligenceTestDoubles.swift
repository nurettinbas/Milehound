import Foundation
import os
@testable import Milehound

/// Scripted runner. Records every call so tests can prove the model was or was not asked.
final class StubIntelligenceRunner: IntelligenceRunning, @unchecked Sendable {
    struct Calls: Equatable {
        var text = 0
        var pick = 0
        var parse = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: Calls())
    var textResult: Result<String, IntelligenceError>
    var pickResult: Int?
    var parseResult: IntelligenceParsedQuestion?
    var delay: Duration?

    init(
        text: Result<String, IntelligenceError> = .success(""),
        pick: Int? = nil,
        parse: IntelligenceParsedQuestion? = nil,
        delay: Duration? = nil
    ) {
        self.textResult = text
        self.pickResult = pick
        self.parseResult = parse
        self.delay = delay
    }

    var calls: Calls { state.withLock { $0 } }

    func text(for task: IntelligenceTextTask, facts: IntelligenceFacts) async throws -> String {
        state.withLock { $0.text += 1 }
        if let delay { try await Task.sleep(for: delay) }
        return try textResult.get()
    }

    func pick(_ task: IntelligencePickTask, context: String, options: [String]) async throws -> Int? {
        state.withLock { $0.pick += 1 }
        if let delay { try await Task.sleep(for: delay) }
        return pickResult
    }

    func parse(question: String, vehicleNames: [String], categoryRaws: [String]) async throws -> IntelligenceParsedQuestion {
        state.withLock { $0.parse += 1 }
        if let delay { try await Task.sleep(for: delay) }
        guard let parseResult else { throw IntelligenceError.modelFailed }
        return parseResult
    }
}

@MainActor
enum IntelligenceTestFactory {
    static func isolatedSettings(suite: String = "IntelligenceTests.\(UUID().uuidString)", suggestions: Bool = true) -> AppSettings {
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let settings = AppSettings(userDefaults: defaults)
        settings.intelligenceSuggestionsEnabled = suggestions
        return settings
    }

    static func gate(
        status: IntelligenceStatus = .available,
        settings: AppSettings? = nil,
        recording: Bool = false,
        unlocked: Bool = true
    ) -> IntelligenceGate {
        IntelligenceGate(
            settings: settings ?? isolatedSettings(),
            recordingActive: { recording },
            unlocked: { unlocked },
            probe: { _ in status }
        )
    }

    static func service(
        runner: StubIntelligenceRunner,
        gate: IntelligenceGate? = nil,
        timeout: Duration = .seconds(2)
    ) -> IntelligenceService {
        IntelligenceService(gate: gate ?? self.gate(), runner: runner, cache: IntelligenceResultCache(), timeout: timeout)
    }
}
