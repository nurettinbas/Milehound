import Foundation
import SwiftData

/// Writes model titles for recent trips that have none, or whose model title was written in
/// another language or from facts that have since changed. Foreground only, at most five trips
/// and one save per pass. A title the user wrote is never touched.
@MainActor
enum TripTitlePass {
    static let maxTripsPerPass = 5
    static let lookbackDays = 30
    /// Attempts are `id|fingerprint`, so a trip is asked again only when its facts change.
    static let ledger = IntelligenceAttemptLedger(key: "intelligence.tripTitle.attempted", limit: 400)
    private static let scheduler = IntelligencePassScheduler()

    static func schedulePass(container: ModelContainer, delay: Duration = .seconds(5)) {
        guard IntelligenceUITestSupport.usesFakeRunner || !UITestSupport.isEnabled else { return }
        scheduler.schedule(delay: delay) {
            await runPass(in: container.mainContext)
        }
    }

    struct Candidate {
        var trip: Trip
        var facts: IntelligenceFacts
        var fingerprint: String
        var attemptKey: String { "\(trip.id.uuidString)|\(fingerprint)" }
    }

    @discardableResult
    static func runPass(
        in context: ModelContext,
        now: Date = Date(),
        calendar: Calendar = .current,
        service: IntelligenceService = .shared
    ) async -> Int {
        guard service.mayRun(.background) else { return 0 }
        let places = (try? context.fetch(FetchDescriptor<SavedPlace>())) ?? []
        let anchors = CommuteAnchors(places: places)
        let candidates = candidates(in: context, places: places, anchors: anchors, now: now, calendar: calendar)
        guard !candidates.isEmpty else { return 0 }

        var attempted: [String] = []
        var written = 0
        for candidate in candidates {
            guard service.mayRun(.background), !Task.isCancelled else { break }
            let preemptions = service.preemptionCount
            let title = await service.text(for: .tripTitle, facts: candidate.facts, priority: .background)
            // The user needed the model: stop and ask this trip again next pass.
            guard service.preemptionCount == preemptions else { break }
            attempted.append(candidate.attemptKey)
            let trip = candidate.trip
            // The user may have typed a title while the model was writing.
            guard !TripTitleBuilder.isUserTitle(TripTitleBuilder.Facts(trip: trip)) else { continue }
            if let title = cleaned(title) {
                trip.label = title
                trip.labelOriginRaw = TripLabelOrigin.model(
                    language: candidate.facts.languageCode,
                    fingerprint: candidate.fingerprint
                ).raw
                written += 1
            } else if TripTitleBuilder.clearModelTitle(of: trip) {
                // A stale model title goes; the rule title shows instead.
                written += 1
            }
        }
        ledger.append(attempted)
        if written > 0 {
            try? context.save()
            TripTitleBuilder.noteTitlesChanged()
        }
        return written
    }

    /// Recent finished trips without a usable title, newest first.
    static func candidates(
        in context: ModelContext,
        places: [SavedPlace],
        anchors: CommuteAnchors?,
        now: Date,
        calendar: Calendar = .current
    ) -> [Candidate] {
        let since = now.addingTimeInterval(-Double(lookbackDays) * 86_400)
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && $0.startedAt >= since },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 60
        let attempted = Set(ledger.ids())
        let language = IntelligenceFacts.currentLanguageCode
        var result: [Candidate] = []
        for trip in (try? context.fetch(descriptor)) ?? [] {
            let titleFacts = TripTitleBuilder.Facts(trip: trip)
            if TripTitleBuilder.isUserTitle(titleFacts) { continue }
            let facts = IntelligenceFactsBuilder.tripTitle(input(for: trip, titleFacts: titleFacts, places: places, anchors: anchors, calendar: calendar))
            let fingerprint = TripTitleBuilder.fingerprint(facts.lines)
            if TripTitleBuilder.storedTitle(titleFacts) != nil,
               !TripTitleBuilder.isModelTitleStale(titleFacts, language: language, fingerprint: fingerprint) {
                continue
            }
            let candidate = Candidate(trip: trip, facts: facts, fingerprint: fingerprint)
            guard !attempted.contains(candidate.attemptKey) else { continue }
            result.append(candidate)
            if result.count == maxTripsPerPass { break }
        }
        return result
    }

    static func input(
        for trip: Trip,
        titleFacts: TripTitleBuilder.Facts,
        places: [SavedPlace],
        anchors: CommuteAnchors?,
        calendar: Calendar = .current
    ) -> TripTitleInput {
        let shown = places.filter { !$0.isPrivacyZone }
        func name(_ placeName: String?, locality: String?) -> String? {
            if let placeName, shown.contains(where: { $0.name == placeName }) { return placeName }
            return locality
        }
        let kind = TripTitleBuilder.ruleKind(for: titleFacts, anchors: anchors, calendar: calendar)
        return TripTitleInput(
            purpose: kind.title,
            isWeekend: calendar.isDateInWeekend(trip.startedAt),
            partOfDay: PartOfDay(date: trip.startedAt, calendar: calendar).factLabel,
            lengthBand: lengthBand(trip.distanceMeters),
            from: name(trip.startPlaceName, locality: trip.startLocality),
            to: name(trip.endPlaceName, locality: trip.endLocality),
            categoryName: titleFacts.isBusiness ? "business" : nil
        )
    }

    nonisolated static func lengthBand(_ meters: Double) -> String {
        switch meters {
        case ..<10_000: "short"
        case ..<TripTitleBuilder.longDriveMeters: "medium"
        default: "long"
        }
    }

    /// One line, no surrounding quotes or final full stop, at most the title length.
    nonisolated static func cleaned(_ text: String?) -> String? {
        guard var text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              !text.contains(where: \.isNewline) else { return nil }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’«»"))
        while text.hasSuffix(".") { text.removeLast() }
        text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.count <= TripTitleBuilder.maxLength else { return nil }
        return text
    }
}
