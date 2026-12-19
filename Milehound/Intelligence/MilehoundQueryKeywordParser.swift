import Foundation

/// Rule-based Turkish / English question parser. Runs on every OS and is the fallback
/// whenever the on-device model is off, unavailable, or returns nothing usable.
enum MilehoundQueryKeywordParser {
    static func parse(_ question: String, vehicleNames: [String], categoryRaws: [String]) -> IntelligenceParsedQuestion? {
        refinement(question, vehicleNames: vehicleNames, categoryRaws: categoryRaws).question
    }

    /// Everything the question names, each part optional. A follow-up ("ya Şubat'ta?") names a
    /// month but no topic; the Ask panel applies it to the previous question.
    static func refinement(_ question: String, vehicleNames: [String], categoryRaws: [String]) -> IntelligenceQuestionRefinement {
        let text = fold(question)
        guard !text.isEmpty else { return IntelligenceQuestionRefinement() }
        let category = category(in: text).flatMap { categoryRaws.contains($0) ? $0 : nil }
        let scope = tripScope(in: text)
        let words = NaturalDateVocabulary.words(in: text)
        let mention = NaturalDateVocabulary.monthMention(in: words, allowsSuffix: true)
        return IntelligenceQuestionRefinement(
            topic: topic(in: text, hasCategory: category != nil, scope: scope),
            period: mention == nil ? explicitPeriod(in: text) : nil,
            month: mention.map { IntelligenceParsedMonth(month: $0.month, year: $0.explicitYear, previousYear: $0.previousYear) },
            vehicleIndex: vehicleIndex(in: text, names: vehicleNames),
            expenseCategoryRaw: category,
            tripScope: scope
        )
    }

    /// Home ↔ Work trips, or trips in the Business category.
    static func tripScope(in text: String) -> IntelligenceParsedTripScope? {
        if containsAny(text, commuteWords) { return .commute }
        if containsAny(text, businessTripWords) { return .business }
        return nil
    }

    private static let commuteWords = [
        "ise gid", "ise git", "ise gel", "ise kac", "isten eve", "isten don", "ise ve eve", "evden ise", "ev is ", "ev-is",
        "commute", "commuting", "to work and back", "drive to work", "drove to work", "driving to work",
    ]
    private static let businessTripWords = [
        // Not "iş için": "servis için" contains it.
        "is yolculug", "is yolculuk", "is seyahat", "is amacli", "business trip", "work trip", "for work",
    ]
    private static let tripCostWords = [
        "yolculuk maliyet", "yolculuklarin maliyet", "yolculuklarim kaca", "yol maliyet", "surus maliyet",
        "trip cost", "cost of my trips", "driving cost", "cost of driving", "trips cost",
    ]

    static func fold(_ text: String) -> String {
        NaturalDateVocabulary.fold(text)
    }

    private static func containsAny(_ text: String, _ words: [String]) -> Bool {
        words.contains { text.contains($0) }
    }

    private static let spendWords = [
        "harca", "masraf", "para", "ode", "tuttu", "kaca", "mal oldu", "maliyet",
        "spend", "spent", "cost", "expense", "paid", "ne kadar", "how much",
    ]
    private static let tripCountWords = ["kac sefer", "kac yolculuk", "kac kez", "kac kere", "how many trips", "how many times", "trip count"]
    private static let distanceWords = ["kilometre", " km", "mesafe", "yol yaptim", "distance", "drove", "driven", "how far"]

    static func topic(in text: String, hasCategory: Bool, scope: IntelligenceParsedTripScope? = nil) -> MilehoundQueryTopic? {
        if containsAny(text, ["taksit", "installment"]) { return .upcomingInstallments }
        if containsAny(text, ["ay sonu", "tahmin", "forecast", "end of month", "on track"]) { return .monthForecast }
        if containsAny(text, ["km basi", "kilometre basi", "kilometresi", "per km", "per kilometre", "per kilometer"]) { return .costPerKm }
        if containsAny(text, tripCostWords) { return .tripCost }
        if scope != nil {
            // Commute and business-trip questions are about trips, never the expense log.
            if containsAny(text, tripCountWords) { return .tripCount }
            if containsAny(text, spendWords) { return .tripCost }
            if containsAny(text, distanceWords) { return .distance }
            return nil
        }
        if containsAny(text, ["menzil", "range", "depoda", "kalan yakit", "fuel left", "tank"]) { return .fuelRange }
        if containsAny(text, ["son dolum", "son yakit", "en son yakit", "last fill", "last refuel"]) { return .lastFillUp }
        if containsAny(text, ["yuzde", "orani", "ne kadari", "payi", "share", "percent", "how much of"]) { return .expenseCategoryShare }
        if containsAny(text, ["en cok", "en fazla", "en buyuk", "most", "biggest", "largest", "top"]) { return .topCategory }
        if containsAny(text, ["gecen aya gore", "gecen yila gore", "karsilastir", "kiyasla", "compare", "compared", " vs "]) {
            return .compareToPreviousPeriod
        }
        if containsAny(text, ["ortalama", "average"]) { return .averageMonthlySpend }
        if containsAny(text, ["arac basi", "araclara gore", "hangi arac", "by vehicle", "per vehicle", "which car", "which vehicle"]) {
            return .expenseByVehicle
        }
        let asksSpend = containsAny(text, spendWords)
        if containsAny(text, ["bakim", "muayene", "servis", "service", "inspection", "maintenance"]), !asksSpend {
            return .nextService
        }
        if containsAny(text, ["dagilim", "kategori", "kalem", "breakdown", "category", "categories"]) { return .expenseByCategory }
        if containsAny(text, ["yakit", "benzin", "mazot", "dizel", "fuel", "petrol", "gas"]), asksSpend { return .fuelSpend }
        if hasCategory, asksSpend { return .expenseByCategory }
        if containsAny(text, tripCountWords) { return .tripCount }
        if containsAny(text, distanceWords) { return .distance }
        if asksSpend { return .expenseTotal }
        return nil
    }

    static func period(in text: String) -> MilehoundQueryPeriod {
        explicitPeriod(in: text) ?? .thisMonth
    }

    /// The period the question names, or nil when it names none.
    static func explicitPeriod(in text: String) -> MilehoundQueryPeriod? {
        if containsAny(text, ["bugun", "today"]) { return .today }
        if containsAny(text, ["bu hafta", "this week"]) { return .thisWeek }
        if containsAny(text, ["gecen ay", "last month"]) { return .lastMonth }
        if containsAny(text, ["bu ay", "this month"]) { return .thisMonth }
        if containsAny(text, ["gecen yil", "gecen sene", "last year"]) { return .lastYear }
        if containsAny(text, ["bu yil", "bu sene", "this year", "yil boyunca"]) { return .thisYear }
        if containsAny(text, ["simdiye kadar", "toplamda", "tum zaman", "all time", "ever", "so far"]) { return .allTime }
        return nil
    }

    static func category(in text: String) -> String? {
        let table: [(VehicleExpenseCategory, [String])] = [
            (.casco, ["kasko", "casco"]),
            (.trafficInsurance, ["trafik sigortasi", "sigorta", "insurance"]),
            (.inspection, ["muayene", "inspection"]),
            (.repair, ["tamir", "onarim", "repair"]),
            (.service, ["servis", "bakim", "service", "maintenance"]),
            (.accessory, ["aksesuar", "accessory", "accessories"]),
            (.hgs, ["hgs", "ogs", "otoyol", "kopru", "toll"]),
            (.parking, ["otopark", "park", "parking"]),
            (.mtv, ["mtv", "vergi", "tax"]),
            (.fuel, ["yakit", "benzin", "mazot", "dizel", "fuel", "petrol", "gas"]),
        ]
        return table.first { containsAny(text, $0.1) }?.0.rawValue
    }

    static func vehicleIndex(in text: String, names: [String]) -> Int? {
        names.enumerated()
            .filter { !$0.element.isEmpty && text.contains(fold($0.element)) }
            .max { $0.element.count < $1.element.count }?
            .offset
    }
}
