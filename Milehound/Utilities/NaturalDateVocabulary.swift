import Foundation

/// Month names, relative date phrases, and the folding they are matched against. Trip search and
/// the question parser read dates from here, so "geçen ay" or "Mart" means the same window in both.
enum NaturalDateVocabulary {
    enum Relative: Sendable, Equatable {
        case today, yesterday, thisWeek, lastWeek, thisMonth, lastMonth, thisYear, lastYear
    }

    /// Folded phrases, longest first where one contains another.
    static let relativePhrases: [(String, Relative)] = [
        ("gecen hafta", .lastWeek), ("last week", .lastWeek),
        ("bu hafta", .thisWeek), ("this week", .thisWeek),
        ("gecen ay", .lastMonth), ("last month", .lastMonth),
        ("bu ay", .thisMonth), ("this month", .thisMonth),
        ("gecen yil", .lastYear), ("gecen sene", .lastYear), ("last year", .lastYear),
        ("bu yil", .thisYear), ("bu sene", .thisYear), ("this year", .thisYear),
        ("bugun", .today), ("today", .today),
        ("dun", .yesterday), ("yesterday", .yesterday),
    ]

    /// Folded month names, Turkish then English.
    static let monthNames: [(String, Int)] = [
        ("ocak", 1), ("subat", 2), ("mart", 3), ("nisan", 4), ("mayis", 5), ("haziran", 6),
        ("temmuz", 7), ("agustos", 8), ("eylul", 9), ("ekim", 10), ("kasim", 11), ("aralik", 12),
        ("january", 1), ("february", 2), ("march", 3), ("april", 4), ("may", 5), ("june", 6),
        ("july", 7), ("august", 8), ("september", 9), ("october", 10), ("november", 11), ("december", 12),
    ]

    /// Turkish case endings read after an apostrophe ("Mart'ta", "Eylül'de", "Mart'ın").
    static let turkishMonthSuffixes: Set<String> = [
        "ta", "te", "da", "de", "tan", "ten", "dan", "den",
        "taki", "teki", "daki", "deki", "in", "un", "nin", "nun",
        "a", "e", "ya", "ye", "inda", "unda", "indaki", "undaki",
    ]

    /// Endings accepted without an apostrophe ("martta", "ekimden"). Place endings only, so
    /// "martı" and the name "Martin" are never March.
    static let unmarkedMonthSuffixes: Set<String> = [
        "ta", "te", "da", "de", "tan", "ten", "dan", "den", "taki", "teki", "daki", "deki",
    ]

    /// Words that move a named month one year back ("geçen Mart", "last March").
    static let previousYearMarkers: Set<String> = ["gecen", "last", "previous", "onceki"]

    /// Words that make English "may" a month.
    static let englishMonthLeads: Set<String> = ["in", "during", "since", "for", "of"]

    static func fold(_ text: String) -> String {
        SearchFolding.fold(text)
    }

    /// Folded words, split on spaces and punctuation; apostrophes stay so suffixes can be read.
    static func words(in folded: String) -> [String] {
        folded
            .split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }
            .map { String($0).replacingOccurrences(of: "’", with: "'") }
    }

    /// Month number for one word: exact name, or a Turkish name with a case ending.
    static func month(forWord word: String, allowsSuffix: Bool) -> Int? {
        let parts = word.split(separator: "'", maxSplits: 1).map(String.init)
        let base = parts.first ?? word
        if parts.count == 2 {
            guard allowsSuffix, let month = exactMonth(base) else { return nil }
            return turkishMonthSuffixes.contains(parts[1]) ? month : nil
        }
        if let month = exactMonth(base) { return month }
        guard allowsSuffix else { return nil }
        for (name, month) in monthNames.prefix(12) where base.hasPrefix(name) {
            let suffix = String(base.dropFirst(name.count))
            if unmarkedMonthSuffixes.contains(suffix) { return month }
        }
        return nil
    }

    private static func exactMonth(_ word: String) -> Int? {
        monthNames.first { $0.0 == word }?.1
    }

    /// A named month in a question: index of the word, month, an explicit year if one follows,
    /// and whether "geçen"/"last" comes right before it.
    struct MonthMention: Equatable, Sendable {
        var wordIndex: Int
        var month: Int
        var explicitYear: Int?
        var previousYear: Bool
    }

    static func monthMention(in words: [String], allowsSuffix: Bool) -> MonthMention? {
        for (index, word) in words.enumerated() {
            guard let month = month(forWord: word, allowsSuffix: allowsSuffix) else { continue }
            let next = words.indices.contains(index + 1) ? words[index + 1] : nil
            let year = next.flatMap(Int.init).flatMap { (2000...2100).contains($0) ? $0 : nil }
            let before = index > 0 ? words[index - 1] : nil
            let previous = before.map(previousYearMarkers.contains) ?? false
            // English "may" is usually the verb: count it only as "in May", "last May", or "May 2025".
            if word == "may", year == nil, !previous, !(before.map(englishMonthLeads.contains) ?? false) { continue }
            return MonthMention(wordIndex: index, month: month, explicitYear: year, previousYear: previous)
        }
        return nil
    }

    /// Year of the most recent `month` that has started by `now`: this year, or last year
    /// when that month is still ahead.
    static func latestYear(month: Int, now: Date, calendar: Calendar) -> Int {
        let currentYear = calendar.component(.year, from: now)
        let currentMonth = calendar.component(.month, from: now)
        return month <= currentMonth ? currentYear : currentYear - 1
    }

    /// Year a mention points at: explicit year, else the latest occurrence, minus one for "geçen".
    static func resolvedYear(for mention: MonthMention, now: Date, calendar: Calendar) -> Int {
        if let year = mention.explicitYear { return year }
        let latest = latestYear(month: mention.month, now: now, calendar: calendar)
        return mention.previousYear ? latest - 1 : latest
    }

    static func monthInterval(year: Int, month: Int, calendar: Calendar) -> DateInterval? {
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return nil }
        return calendar.dateInterval(of: .month, for: date)
    }

    static func interval(for relative: Relative, now: Date, calendar: Calendar) -> DateInterval? {
        func shifted(_ component: Calendar.Component, by value: Int) -> DateInterval? {
            guard let date = calendar.date(byAdding: component, value: value, to: now) else { return nil }
            return calendar.dateInterval(of: component, for: date)
        }
        switch relative {
        case .today: return calendar.dateInterval(of: .day, for: now)
        case .yesterday: return shifted(.day, by: -1)
        case .thisWeek: return calendar.dateInterval(of: .weekOfYear, for: now)
        case .lastWeek: return shifted(.weekOfYear, by: -1)
        case .thisMonth: return calendar.dateInterval(of: .month, for: now)
        case .lastMonth: return shifted(.month, by: -1)
        case .thisYear: return calendar.dateInterval(of: .year, for: now)
        case .lastYear: return shifted(.year, by: -1)
        }
    }
}
