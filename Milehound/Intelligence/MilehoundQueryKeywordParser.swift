import Foundation

/// Rule-based Turkish / English question parser. Runs on every OS and is the fallback
/// whenever the on-device model is off, unavailable, or returns nothing usable.
enum MilehoundQueryKeywordParser {
    static func parse(_ question: String, vehicleNames: [String], categoryRaws: [String]) -> IntelligenceParsedQuestion? {
        let text = fold(question)
        guard !text.isEmpty else { return nil }
        let category = category(in: text).flatMap { categoryRaws.contains($0) ? $0 : nil }
        let topic = topic(in: text, hasCategory: category != nil)
        guard let topic else { return nil }
        return IntelligenceParsedQuestion(
            topic: topic,
            period: period(in: text),
            vehicleIndex: vehicleIndex(in: text, names: vehicleNames),
            expenseCategoryRaw: category
        )
    }

    static func fold(_ text: String) -> String {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
            .lowercased()
    }

    private static func containsAny(_ text: String, _ words: [String]) -> Bool {
        words.contains { text.contains($0) }
    }

    private static let spendWords = ["harca", "masraf", "para", "ode", "tuttu", "spend", "spent", "cost", "expense", "paid", "ne kadar", "how much"]

    static func topic(in text: String, hasCategory: Bool) -> MilehoundQueryTopic? {
        if containsAny(text, ["taksit", "installment"]) { return .upcomingInstallments }
        if containsAny(text, ["ay sonu", "tahmin", "forecast", "end of month", "on track"]) { return .monthForecast }
        if containsAny(text, ["km basi", "kilometre basi", "kilometresi", "per km", "per kilometre", "per kilometer"]) { return .costPerKm }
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
        if containsAny(text, ["kac sefer", "kac yolculuk", "kac kez", "how many trips", "trip count"]) { return .tripCount }
        if containsAny(text, ["kilometre", " km", "mesafe", "yol yaptim", "distance", "drove", "driven", "how far"]) { return .distance }
        if asksSpend { return .expenseTotal }
        return nil
    }

    static func period(in text: String) -> MilehoundQueryPeriod {
        if containsAny(text, ["bugun", "today"]) { return .today }
        if containsAny(text, ["bu hafta", "this week"]) { return .thisWeek }
        if containsAny(text, ["gecen ay", "last month"]) { return .lastMonth }
        if containsAny(text, ["gecen yil", "gecen sene", "last year"]) { return .lastYear }
        if containsAny(text, ["bu yil", "bu sene", "this year", "yil boyunca"]) { return .thisYear }
        if containsAny(text, ["simdiye kadar", "toplamda", "tum zaman", "all time", "ever", "so far"]) { return .allTime }
        return .thisMonth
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
