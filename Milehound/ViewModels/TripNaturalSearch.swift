import Foundation

/// Reads a date phrase out of a Trips search ("geçen ay ankara", "last week airport").
/// Rule-based and on device. The list keeps every plain-text match too, so a place that
/// happens to be called "Mart" never disappears from results.
struct TripNaturalSearch: Equatable {
    var interval: DateInterval?
    /// Search text with the date phrase removed, already folded.
    var remainder: String

    static let none = TripNaturalSearch(interval: nil, remainder: "")

    var isActive: Bool { interval != nil }

    func matches(startedAt: Date, textMatches: () -> Bool) -> Bool {
        guard let interval, interval.contains(startedAt) else { return false }
        return remainder.isEmpty || textMatches()
    }

    static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> TripNaturalSearch {
        let folded = SearchFolding.fold(text)
        guard !folded.isEmpty else { return .none }
        let words = folded.split(separator: " ").map(String.init)
        let padded = " " + words.joined(separator: " ") + " "

        for (phrase, relative) in NaturalDateVocabulary.relativePhrases where padded.contains(" \(phrase) ") {
            let rest = padded.replacingOccurrences(of: " \(phrase) ", with: " ")
            return TripNaturalSearch(
                interval: NaturalDateVocabulary.interval(for: relative, now: now, calendar: calendar),
                remainder: rest.trimmingCharacters(in: .whitespaces)
            )
        }
        if let mention = NaturalDateVocabulary.monthMention(in: words, allowsSuffix: false) {
            let year = NaturalDateVocabulary.resolvedYear(for: mention, now: now, calendar: calendar)
            var used: Set<Int> = [mention.wordIndex]
            if mention.explicitYear != nil { used.insert(mention.wordIndex + 1) }
            if mention.previousYear { used.insert(mention.wordIndex - 1) }
            let rest = words.enumerated().filter { !used.contains($0.offset) }.map(\.element)
            return TripNaturalSearch(
                interval: NaturalDateVocabulary.monthInterval(year: year, month: mention.month, calendar: calendar),
                remainder: rest.joined(separator: " ")
            )
        }
        return .none
    }

    /// What the Ask panel types into Trips search for a month: "March 2026" / "Mart 2026".
    static func searchText(for month: MilehoundQueryMonth, calendar: Calendar = .current) -> String {
        guard let date = calendar.date(from: DateComponents(year: month.year, month: month.month, day: 1)) else { return "" }
        return date.formatted(Date.FormatStyle().month(.wide).year().locale(DateFormatters.currentLocale))
    }
}
