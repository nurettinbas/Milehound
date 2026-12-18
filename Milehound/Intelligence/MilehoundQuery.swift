import Foundation

/// Every question Siri, Spotlight, Shortcuts, and the Ask panel can answer. Twelve are about expenses.
enum MilehoundQueryTopic: String, CaseIterable, Sendable, Codable {
    case distance
    case tripCount
    case expenseTotal
    case expenseByCategory
    case expenseCategoryShare
    case fuelSpend
    case costPerKm
    case compareToPreviousPeriod
    case topCategory
    case monthForecast
    case expenseByVehicle
    case averageMonthlySpend
    case upcomingInstallments
    case lastFillUp
    case nextService
    case fuelRange

    static let expenseTopics: [MilehoundQueryTopic] = [
        .expenseTotal, .expenseByCategory, .expenseCategoryShare, .fuelSpend, .costPerKm,
        .compareToPreviousPeriod, .topCategory, .monthForecast, .expenseByVehicle,
        .averageMonthlySpend, .upcomingInstallments, .lastFillUp,
    ]

    var isExpenseTopic: Bool { Self.expenseTopics.contains(self) }

    /// Period does not change the answer (status questions).
    var ignoresPeriod: Bool {
        switch self {
        case .monthForecast, .upcomingInstallments, .lastFillUp, .nextService, .fuelRange: true
        default: false
        }
    }
}

enum MilehoundQueryPeriod: String, CaseIterable, Sendable, Codable {
    case today
    case thisWeek
    case thisMonth
    case lastMonth
    case thisYear
    case lastYear
    case allTime

    func interval(now: Date, calendar: Calendar = .current) -> DateInterval {
        switch self {
        case .today:
            return calendar.dateInterval(of: .day, for: now) ?? DateInterval(start: now, duration: 0)
        case .thisWeek:
            return calendar.dateInterval(of: .weekOfYear, for: now) ?? DateInterval(start: now, duration: 0)
        case .thisMonth:
            return calendar.dateInterval(of: .month, for: now) ?? DateInterval(start: now, duration: 0)
        case .lastMonth:
            let previous = calendar.date(byAdding: .month, value: -1, to: now) ?? now
            return calendar.dateInterval(of: .month, for: previous) ?? DateInterval(start: previous, duration: 0)
        case .thisYear:
            return calendar.dateInterval(of: .year, for: now) ?? DateInterval(start: now, duration: 0)
        case .lastYear:
            let previous = calendar.date(byAdding: .year, value: -1, to: now) ?? now
            return calendar.dateInterval(of: .year, for: previous) ?? DateInterval(start: previous, duration: 0)
        case .allTime:
            let end = calendar.date(byAdding: .day, value: 1, to: now) ?? now
            return DateInterval(start: .distantPast, end: end)
        }
    }

    /// Same-length window just before `interval`. Nil for all time.
    func previousInterval(now: Date, calendar: Calendar = .current) -> DateInterval? {
        let current = interval(now: now, calendar: calendar)
        let component: Calendar.Component
        switch self {
        case .today: component = .day
        case .thisWeek: component = .weekOfYear
        case .thisMonth, .lastMonth: component = .month
        case .thisYear, .lastYear: component = .year
        case .allTime: return nil
        }
        guard let start = calendar.date(byAdding: component, value: -1, to: current.start) else { return nil }
        return DateInterval(start: start, end: current.start)
    }

    /// Whole months the period covers up to `now` (at least 1). Used for monthly averages.
    func elapsedMonths(now: Date, firstRecord: Date?, calendar: Calendar = .current) -> Int {
        let window = interval(now: now, calendar: calendar)
        let start = max(window.start, firstRecord ?? window.start)
        let end = min(window.end, now)
        let months = calendar.dateComponents([.month], from: start, to: end).month ?? 0
        return max(1, months + 1)
    }
}

struct MilehoundQuery: Sendable, Hashable {
    var topic: MilehoundQueryTopic
    var period: MilehoundQueryPeriod
    var vehicleID: UUID?
    var expenseCategoryRaw: String?

    init(
        topic: MilehoundQueryTopic,
        period: MilehoundQueryPeriod = .thisMonth,
        vehicleID: UUID? = nil,
        expenseCategoryRaw: String? = nil
    ) {
        self.topic = topic
        self.period = period
        self.vehicleID = vehicleID
        self.expenseCategoryRaw = expenseCategoryRaw
    }

    var expenseCategory: VehicleExpenseCategory? {
        expenseCategoryRaw.flatMap(VehicleExpenseCategory.init(rawValue:))
    }
}

/// Numbers only. Words are added on the main actor by `MilehoundQueryFormatter`.
struct MilehoundQueryAnswer: Sendable, Equatable {
    enum Value: Sendable, Equatable {
        case currency(Double)
        case distance(meters: Double)
        case count(Int)
        case percent(Double)
        case volume(Double)
        case currencyPerKm(Double)
        case kilometres(Double)
        case days(Int)
        case date(Date)
    }

    enum Label: Sendable, Equatable {
        case category(String)
        case vehicle(String)
        case schedule(String)
        case month(Date)
        case date(Date)
    }

    struct Row: Sendable, Equatable, Identifiable {
        var id: String
        var label: Label
        var value: Value
        var share: Double?
    }

    var query: MilehoundQuery
    var primary: Value?
    var secondary: Value?
    var rows: [Row] = []
    var vehicleName: String?
    /// Status topics need setup first (tank size, a full fill, a schedule).
    var needsSetup = false

    var isEmpty: Bool { primary == nil && rows.isEmpty }
}
