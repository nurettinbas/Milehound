import Foundation

/// Suggested note for a finished trip with an empty note. The edit panel shows it as a chip;
/// nothing is written until **Use**.
enum TripNoteSuggestion {
    @MainActor
    static func generate(for trip: Trip) async -> String? {
        guard trip.endedAt != nil, (trip.note ?? "").isEmpty else { return nil }
        return await IntelligenceService.shared.text(for: .tripNote, facts: IntelligenceFactsBuilder.tripNote(input(for: trip)))
    }

    static func input(for trip: Trip, calendar: Calendar = .current) -> TripNoteInput {
        let end = trip.endedAt ?? trip.startedAt
        return TripNoteInput(
            distanceMeters: trip.distanceMeters,
            duration: max(0, end.timeIntervalSince(trip.startedAt)),
            partOfDay: PartOfDay(date: trip.startedAt, calendar: calendar).factLabel,
            fromLocality: trip.startLocality,
            toLocality: trip.endLocality,
            categoryName: nil
        )
    }

    static func partOfDay(hour: Int) -> String {
        PartOfDay(hour: hour).factLabel
    }
}
