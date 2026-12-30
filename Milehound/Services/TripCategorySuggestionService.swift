import Foundation
import SwiftData

enum TripCategorySuggestionService {
    /// Writes or clears the pending suggestion on a completed trip. Never changes `categoryID`.
    static func refreshPending(
        on trip: Trip,
        among trips: [Trip],
        places: [SavedPlace],
        enabled: Bool,
        workHours: TripCategoryWorkHours = .default,
        calendar: Calendar = .current
    ) {
        // Building the table reads every trip, so skip it when it would not be used.
        let needsHistogram = enabled && trip.endedAt != nil
        refreshPending(
            on: trip,
            histogram: needsHistogram
                ? FrequentRoutesService.categoryHistogram(from: trips, excluding: trip.id)
                : [:],
            places: places,
            enabled: enabled,
            workHours: workHours,
            calendar: calendar
        )
    }

    /// Same, with a category table the caller already built. Use it when refreshing many trips.
    static func refreshPending(
        on trip: Trip,
        histogram: [String: [String: Int]],
        places: [SavedPlace],
        enabled: Bool,
        workHours: TripCategoryWorkHours = .default,
        calendar: Calendar = .current
    ) {
        guard trip.endedAt != nil else {
            DevLog.shared.log(
                .recording,
                "categorySuggest skip unfinished trip=\(trip.id.uuidString.prefix(8))"
            )
            return
        }

        guard enabled else {
            setPending(nil, on: trip)
            DevLog.shared.log(
                .recording,
                "categorySuggest skip disabled trip=\(trip.id.uuidString.prefix(8))"
            )
            return
        }

        let note = TripCategorySuggester.explain(
            for: trip,
            places: places,
            histogram: histogram,
            workHours: workHours,
            calendar: calendar
        )
        DevLog.shared.log(.recording, "categorySuggest \(note)")
        let suggestion = TripCategorySuggester.suggestion(
            for: trip,
            places: places,
            histogram: histogram,
            workHours: workHours,
            calendar: calendar
        )
        setPending(suggestion, on: trip)
    }

    /// Writes only a real change, so an unchanged trip does not become dirty.
    private static func setPending(_ suggestion: TripCategorySuggestion?, on trip: Trip) {
        let categoryID = suggestion?.categoryID
        let reason = suggestion?.reason.rawValue
        if trip.pendingSuggestedCategoryID != categoryID { trip.pendingSuggestedCategoryID = categoryID }
        if trip.pendingSuggestionReasonRaw != reason { trip.pendingSuggestionReasonRaw = reason }
    }

    /// Applies the pending suggestion. Updates daily rollups to the new category.
    @MainActor
    static func acceptPending(_ trip: Trip, in context: ModelContext) {
        guard let categoryID = trip.pendingSuggestedCategoryID else { return }
        DevLog.shared.log(
            .recording,
            "categorySuggest accepted trip=\(trip.id.uuidString.prefix(8))"
        )
        applyCategory(categoryID, to: trip, origin: .accepted, in: context)
    }

    /// User picked a category from the menu or trip detail. Clears any pending suggestion.
    @MainActor
    static func applyUserCategory(_ categoryID: String, to trip: Trip, in context: ModelContext) {
        applyCategory(categoryID, to: trip, origin: .user, in: context)
    }

    @MainActor
    static func applyCategory(
        _ categoryID: String,
        to trip: Trip,
        origin: TripCategoryOrigin,
        in context: ModelContext
    ) {
        let previous = TripRollupService.snapshot(of: trip)
        trip.categoryID = categoryID
        trip.categoryOrigin = origin
        trip.clearPendingSuggestion()
        TripRollupService.update(trip, from: previous, in: context)
    }
}
