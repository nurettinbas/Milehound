import Foundation

/// Turns a numeric `MilehoundQueryAnswer` into the sentence Siri speaks and the Ask panel shows.
/// The same sentence is the only fact source for any model rewording.
@MainActor
enum MilehoundQueryFormatter {
    typealias Value = MilehoundQueryAnswer.Value
    typealias Label = MilehoundQueryAnswer.Label

    static func sentence(for answer: MilehoundQueryAnswer) -> String {
        let body = coreSentence(for: answer)
        guard let vehicle = answer.vehicleName, !vehicle.isEmpty else { return body }
        return String(format: L10n.string("query.answer.vehicle_prefix"), vehicle, body)
    }

    /// Lines handed to the model. Every number it may use appears here, already formatted.
    static func facts(for answer: MilehoundQueryAnswer) -> IntelligenceFacts {
        var lines = [sentence(for: answer)]
        lines += answer.rows.map { "\(label($0.label)): \(text($0.value))" + ($0.share.map { " (\(percentText($0 * 100)))" } ?? "") }
        return IntelligenceFacts.derived(from: lines)
    }

    /// The window a query covers: "March 2026" for a named month, else the period name.
    static func periodName(for query: MilehoundQuery) -> String {
        guard let month = query.month,
              let date = Calendar.current.date(from: DateComponents(year: month.year, month: month.month, day: 1))
        else { return periodName(query.period) }
        return date.formatted(Date.FormatStyle().month(.wide).year().locale(DateFormatters.currentLocale))
    }

    /// Period plus the trip scope, as shown inside an answer's parentheses.
    static func windowLabel(for query: MilehoundQuery) -> String {
        guard query.topic.isTripTopic, let scope = scopeName(query.tripScope) else { return periodName(for: query) }
        return periodName(for: query) + ", " + scope
    }

    static func scopeName(_ scope: MilehoundTripScope) -> String? {
        switch scope {
        case .all: nil
        case .commute: L10n.string("query.scope.commute")
        case .category(let key): key == BuiltInCategory.businessID.uuidString ? L10n.string("query.scope.business") : nil
        }
    }

    static func topicName(_ topic: MilehoundQueryTopic) -> String {
        L10n.string("query.topic.\(topic.rawValue)")
    }

    /// How the Ask panel read the question: "March 2026 · Commute · Trip cost". Shown above the
    /// answer so a follow-up's change is visible.
    static func interpretation(for query: MilehoundQuery, vehicleName: String?) -> String {
        var parts = [capitalizedFirst(query.topic.ignoresPeriod ? nil : periodName(for: query))]
        if query.topic.isTripTopic { parts.append(capitalizedFirst(scopeName(query.tripScope))) }
        parts.append(vehicleName)
        parts.append(topicName(query.topic))
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// One line under a commute answer saying which trips were counted.
    static func basisNote(_ basis: MilehoundScopeBasis?) -> String? {
        switch basis {
        case .savedPlaces: L10n.string("query.basis.saved_places")
        case .businessCategory: L10n.string("query.basis.business_category")
        case nil: nil
        }
    }

    private static func capitalizedFirst(_ text: String?) -> String? {
        guard let text, let first = text.first else { return text }
        return String(first).uppercased(with: DateFormatters.currentLocale) + text.dropFirst()
    }

    static func periodName(_ period: MilehoundQueryPeriod) -> String {
        switch period {
        case .today: L10n.string("query.period.today")
        case .thisWeek: L10n.string("query.period.this_week")
        case .thisMonth: L10n.string("query.period.this_month")
        case .lastMonth: L10n.string("query.period.last_month")
        case .thisYear: L10n.string("query.period.this_year")
        case .lastYear: L10n.string("query.period.last_year")
        case .allTime: L10n.string("query.period.all_time")
        }
    }

    static func text(_ value: Value) -> String {
        switch value {
        case .currency(let amount):
            return FuelCostCalculator.formatCost(amount)
        case .distance(let meters):
            return DateFormatters.formatDistance(meters)
        case .count(let count):
            return count.formatted(.number.locale(DateFormatters.currentLocale))
        case .percent(let percent):
            return percentText(percent)
        case .volume(let litres):
            return litres.formatted(.number.precision(.fractionLength(0...1)).locale(DateFormatters.currentLocale)) + " L"
        case .currencyPerKm(let amount):
            return String(format: L10n.string("query.value.per_km"), FuelCostCalculator.formatCost(amount, maximumFractionDigits: 2))
        case .kilometres(let km):
            return DateFormatters.formatDistance(km * 1_000)
        case .days(let days):
            return abs(days).formatted(.number.locale(DateFormatters.currentLocale))
        case .date(let date):
            return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(DateFormatters.currentLocale))
        }
    }

    static func label(_ label: Label) -> String {
        switch label {
        case .category(let raw): VehicleExpenseCategory.resolved(fromRaw: raw).displayName
        case .vehicle(let name): name.isEmpty ? L10n.string("stats.vehicle.unassigned") : name
        case .schedule(let title): title
        case .month(let date): date.formatted(Date.FormatStyle().month(.wide).year().locale(DateFormatters.currentLocale))
        case .date(let date): text(.date(date))
        }
    }

    static func percentText(_ percent: Double) -> String {
        (percent / 100).formatted(.percent.precision(.fractionLength(0)).locale(DateFormatters.currentLocale))
    }

    private static func format(_ key: String, _ args: String...) -> String {
        String(format: L10n.string(key), arguments: args)
    }

    private static func coreSentence(for answer: MilehoundQueryAnswer) -> String {
        let query = answer.query
        if answer.needsSetup {
            switch query.topic {
            case .fuelRange: return L10n.string("query.answer.fuel_range.setup")
            case .tripCost: return L10n.string("query.answer.trip_cost.setup")
            default: return L10n.string("query.answer.next_service.setup")
            }
        }
        let period = windowLabel(for: query)
        guard let primary = answer.primary else {
            return query.topic.isTripTopic && query.tripScope != .all
                ? format("query.answer.scope_empty", period)
                : L10n.string("query.answer.empty")
        }
        let primaryText = text(primary)
        let secondaryText = answer.secondary.map(text)
        let rowsText = answer.rows.map { "\(label($0.label)) \(text($0.value))" }.joined(separator: ", ")
        let categoryName = query.expenseCategory?.displayName ?? ""

        switch query.topic {
        case .distance:
            return format("query.answer.distance", period, primaryText, secondaryText ?? "0")
        case .tripCount:
            return format("query.answer.trip_count", period, primaryText, secondaryText ?? "")
        case .expenseTotal:
            return rowsText.isEmpty
                ? format("query.answer.expense_total", period, primaryText)
                : format("query.answer.expense_breakdown", period, primaryText, rowsText)
        case .expenseByCategory:
            if query.expenseCategory != nil {
                return format("query.answer.expense_category", period, primaryText, categoryName, secondaryText ?? "")
            }
            return format("query.answer.expense_breakdown", period, primaryText, rowsText)
        case .expenseCategoryShare:
            return format("query.answer.category_share", period, categoryName, primaryText, secondaryText ?? "")
        case .fuelSpend:
            if let secondaryText {
                return format("query.answer.fuel_spend_volume", period, primaryText, secondaryText)
            }
            return format("query.answer.fuel_spend", period, primaryText)
        case .costPerKm:
            return format("query.answer.cost_per_km", period, primaryText, secondaryText ?? "")
        case .compareToPreviousPeriod:
            guard let change = answer.rows.first?.value, let secondaryText else {
                return format("query.answer.compare_no_previous", period, primaryText)
            }
            return format("query.answer.compare", period, primaryText, secondaryText, signedPercent(change))
        case .topCategory:
            return format("query.answer.top_category", period, categoryName, primaryText, secondaryText ?? "")
        case .monthForecast:
            if let secondaryText {
                return format("query.answer.forecast_previous", primaryText, secondaryText)
            }
            return format("query.answer.forecast", primaryText)
        case .expenseByVehicle:
            return format("query.answer.by_vehicle", period, primaryText, rowsText)
        case .averageMonthlySpend:
            return format("query.answer.average_monthly", period, primaryText, secondaryText ?? "1")
        case .upcomingInstallments:
            let next = answer.rows.first.map { "\(label($0.label)) \(text($0.value))" } ?? ""
            return format("query.answer.installments", secondaryText ?? "", primaryText, next)
        case .lastFillUp:
            let date = answer.rows.first.map { text($0.value) } ?? ""
            if let secondaryText {
                return format("query.answer.last_fill_volume", primaryText, date, secondaryText)
            }
            return format("query.answer.last_fill", primaryText, date)
        case .nextService:
            let title = answer.rows.first.map { label($0.label) } ?? ""
            switch primary {
            case .days(let days) where days < 0:
                return format("query.answer.next_service_overdue", title, primaryText)
            case .days:
                let date = answer.rows.first.map { text($0.value) } ?? ""
                return format("query.answer.next_service_days", title, primaryText, date)
            default:
                return format("query.answer.next_service_km", title, primaryText)
            }
        case .fuelRange:
            return format("query.answer.fuel_range", primaryText, secondaryText ?? "")
        case .tripCost:
            return format("query.answer.trip_cost", period, primaryText, secondaryText ?? "", answer.tertiary.map(text) ?? "")
        }
    }

    private static func signedPercent(_ value: Value) -> String {
        guard case .percent(let percent) = value else { return text(value) }
        let formatted = percentText(abs(percent))
        return percent >= 0 ? "+" + formatted : "−" + formatted
    }
}
