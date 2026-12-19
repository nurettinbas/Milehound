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
    /// Estimated fuel cost of the trips themselves (same figure as Stats), optionally commute only.
    case tripCost

    static let expenseTopics: [MilehoundQueryTopic] = [
        .expenseTotal, .expenseByCategory, .expenseCategoryShare, .fuelSpend, .costPerKm,
        .compareToPreviousPeriod, .topCategory, .monthForecast, .expenseByVehicle,
        .averageMonthlySpend, .upcomingInstallments, .lastFillUp,
    ]

    var isExpenseTopic: Bool { Self.expenseTopics.contains(self) }

    /// Topics answered from trips, where a trip scope (commute, category) applies.
    var isTripTopic: Bool {
        switch self {
        case .distance, .tripCount, .tripCost: true
        default: false
        }
    }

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

/// One calendar month named in a question ("Mart", "March 2025"). Overrides `period`.
struct MilehoundQueryMonth: Sendable, Hashable, Codable {
    var year: Int
    var month: Int

    func interval(calendar: Calendar) -> DateInterval? {
        NaturalDateVocabulary.monthInterval(year: year, month: month, calendar: calendar)
    }

    var previous: MilehoundQueryMonth {
        month == 1 ? MilehoundQueryMonth(year: year - 1, month: 12) : MilehoundQueryMonth(year: year, month: month - 1)
    }
}

/// Which trips a trip topic counts.
enum MilehoundTripScope: Sendable, Hashable {
    case all
    /// Trips in one user category (`UserCategory.storageKey`).
    case category(String)
    /// Home ↔ Work trips; falls back to the Business category without saved Home and Work.
    case commute
}

struct MilehoundQuery: Sendable, Hashable {
    var topic: MilehoundQueryTopic
    var period: MilehoundQueryPeriod
    var vehicleID: UUID?
    var expenseCategoryRaw: String?
    var month: MilehoundQueryMonth?
    var tripScope: MilehoundTripScope

    init(
        topic: MilehoundQueryTopic,
        period: MilehoundQueryPeriod = .thisMonth,
        vehicleID: UUID? = nil,
        expenseCategoryRaw: String? = nil,
        month: MilehoundQueryMonth? = nil,
        tripScope: MilehoundTripScope = .all
    ) {
        self.topic = topic
        self.period = period
        self.vehicleID = vehicleID
        self.expenseCategoryRaw = expenseCategoryRaw
        self.month = month
        self.tripScope = tripScope
    }

    var expenseCategory: VehicleExpenseCategory? {
        expenseCategoryRaw.flatMap(VehicleExpenseCategory.init(rawValue:))
    }

    /// The window every answer uses: the named month, else the period.
    func interval(now: Date, calendar: Calendar = .current) -> DateInterval {
        if let month, let window = month.interval(calendar: calendar) { return window }
        return period.interval(now: now, calendar: calendar)
    }

    /// Same-length window just before `interval`. Nil for all time.
    func previousInterval(now: Date, calendar: Calendar = .current) -> DateInterval? {
        if let month { return month.previous.interval(calendar: calendar) }
        return period.previousInterval(now: now, calendar: calendar)
    }
}

/// How a commute answer picked its trips, so the sentence can say so.
enum MilehoundScopeBasis: Sendable, Equatable {
    /// Saved Home and Work places.
    case savedPlaces
    /// No saved Home and Work: trips in the Business category.
    case businessCategory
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
    /// Third figure, used by trip cost (distance after cost and trip count).
    var tertiary: Value?
    var vehicleName: String?
    /// Status topics need setup first (tank size, a full fill, a schedule).
    var needsSetup = false
    /// Commute answers: which trips were counted.
    var scopeBasis: MilehoundScopeBasis?

    var isEmpty: Bool { primary == nil && rows.isEmpty }
}
