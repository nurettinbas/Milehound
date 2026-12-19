import Foundation
import SwiftData

/// After the rule-based suggester found nothing, the on-device model may pick one of the user's
/// own categories. Foreground only, at most five trips per pass, and each trip is asked once.
/// The result is a pending suggestion; the category changes only through `acceptPending`.
@MainActor
enum IntelligenceCategoryFallback {
    static let maxTripsPerPass = 5
    static let lookbackDays = 30
    static let attemptedLimit = 400
    static let ledger = IntelligenceAttemptLedger(key: "intelligence.categoryFallback.attempted", limit: attemptedLimit)
    private static let scheduler = IntelligencePassScheduler()

    static func schedulePass(container: ModelContainer, delay: Duration = .seconds(3)) {
        guard IntelligenceUITestSupport.usesFakeRunner || !UITestSupport.isEnabled else { return }
        scheduler.schedule(delay: delay) {
            await runPass(in: container.mainContext)
        }
    }

    static func runPass(in context: ModelContext, now: Date = Date()) async {
        guard AppSettings.shared.smartCategorySuggestionsEnabled, IntelligenceService.shared.mayRun(.background) else { return }
        let categories = ((try? context.fetch(FetchDescriptor<UserCategory>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? [])
        guard categories.count >= 2 else { return }
        let candidates = candidates(in: context, now: now)
        guard !candidates.isEmpty else { return }

        let places = ((try? context.fetch(FetchDescriptor<SavedPlace>())) ?? []).filter { !$0.isPrivacyZone }
        var attempted: [String] = []
        var changed = false
        for trip in candidates {
            guard IntelligenceService.shared.mayRun(.background), !Task.isCancelled else { break }
            let options = categories.map(\.name)
            let preemptions = IntelligenceService.shared.preemptionCount
            let index = await IntelligenceService.shared.pick(
                .tripCategory,
                context: Self.context(for: trip, places: places),
                options: options,
                priority: .background
            )
            // The user needed the model: stop here and ask this trip again next pass.
            guard IntelligenceService.shared.preemptionCount == preemptions else { break }
            attempted.append(trip.id.uuidString)
            guard let index else { continue }
            let picked = categories[index]
            guard picked.storageKey != trip.categoryID, trip.pendingSuggestedCategoryID == nil else { continue }
            trip.pendingSuggestedCategoryID = picked.storageKey
            trip.pendingSuggestionReasonRaw = TripCategorySuggestionReason.intelligence.rawValue
            changed = true
        }
        ledger.append(attempted)
        if changed { try? context.save() }
    }

    /// Finished trips the rules left alone, newest first.
    static func candidates(in context: ModelContext, now: Date) -> [Trip] {
        let since = now.addingTimeInterval(-Double(lookbackDays) * 86_400)
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && $0.startedAt >= since && $0.pendingSuggestedCategoryID == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 60
        let attempted = Set(ledger.ids())
        return ((try? context.fetch(descriptor)) ?? [])
            .filter { !$0.categoryOrigin.blocksSuggestion && !attempted.contains($0.id.uuidString) }
            .prefix(maxTripsPerPass)
            .map { $0 }
    }

    /// Data only, never instructions: locality, saved-place names (privacy zones skipped), time, distance.
    static func context(for trip: Trip, places: [SavedPlace], calendar: Calendar = .current) -> String {
        var parts: [String] = []
        if let name = placeName(trip.startPlaceName, places: places) ?? trip.startLocality { parts.append("From: \(name)") }
        if let name = placeName(trip.endPlaceName, places: places) ?? trip.endLocality { parts.append("To: \(name)") }
        let weekday = calendar.component(.weekday, from: trip.startedAt)
        let isWeekend = weekday == 1 || weekday == 7
        parts.append("Day: \(isWeekend ? "weekend" : "weekday")")
        parts.append("Time: \(PartOfDay(date: trip.startedAt, calendar: calendar).factLabel)")
        parts.append("Distance: \(Int((trip.distanceMeters / 1_000).rounded())) km")
        return parts.joined(separator: "; ")
    }

    private static func placeName(_ name: String?, places: [SavedPlace]) -> String? {
        guard let name, places.contains(where: { $0.name == name }) else { return nil }
        return name
    }
}
