import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Why the on-device model can or cannot run. Siri, Spotlight, and Shortcuts never read this:
/// they answer from the query engine on every OS. Only generated text and suggestions do.
enum IntelligenceStatus: Equatable, Sendable {
    case available
    case unsupportedOS
    case deviceNotEligible
    case notEnabled
    case modelNotReady
    case unsupportedLanguage
}

/// Single switch for every Foundation Models call. A call runs only when the model is ready,
/// the user left the setting on, the app is unlocked and in the foreground, and no trip is recording.
@MainActor
@Observable
final class IntelligenceGate {
    static let shared = IntelligenceGate()

    private(set) var status: IntelligenceStatus = .unsupportedOS
    private(set) var isForeground = true

    private let settings: AppSettings
    private let recordingActive: @MainActor () -> Bool
    private let unlocked: @MainActor () -> Bool
    private let probe: @MainActor (Locale) -> IntelligenceStatus

    init(
        settings: AppSettings = .shared,
        recordingActive: @escaping @MainActor () -> Bool = { TripRecordingService.sessionIsActive },
        unlocked: @escaping @MainActor () -> Bool = { AppDataAccessPolicy.mayRevealPrivateData },
        probe: @escaping @MainActor (Locale) -> IntelligenceStatus = IntelligenceGate.systemProbe
    ) {
        self.settings = settings
        self.recordingActive = recordingActive
        self.unlocked = unlocked
        self.probe = probe
        refresh()
    }

    /// True when generated text and suggestions may be requested right now.
    var canGenerate: Bool {
        status == .available
            && settings.intelligenceSuggestionsEnabled
            && isForeground
            && unlocked()
            && !recordingActive()
    }

    /// Settings shows the switch on every OS but explains why it has no effect.
    var isModelReady: Bool { status == .available }

    func refresh(locale: Locale = SharedLanguage.locale) {
        status = probe(locale)
    }

    func setForeground(_ foreground: Bool) {
        isForeground = foreground
        if foreground { refresh() }
    }

    static func systemProbe(locale: Locale) -> IntelligenceStatus {
        if let forced = IntelligenceUITestSupport.forcedStatus { return forced }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available:
                return model.supportsLocale(locale) ? .available : .unsupportedLanguage
            case .unavailable(.deviceNotEligible):
                return .deviceNotEligible
            case .unavailable(.appleIntelligenceNotEnabled):
                return .notEnabled
            case .unavailable(.modelNotReady):
                return .modelNotReady
            case .unavailable:
                return .modelNotReady
            }
        }
        #endif
        return .unsupportedOS
    }
}
