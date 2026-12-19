import AppIntents
import Foundation
import SwiftUI

enum IntentPeriod: String, AppEnum {
    case today
    case thisWeek
    case thisMonth
    case lastMonth
    case thisYear
    case lastYear
    case allTime

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "intent.param.period")
    static let caseDisplayRepresentations: [IntentPeriod: DisplayRepresentation] = [
        .today: "query.period.today",
        .thisWeek: "query.period.this_week",
        .thisMonth: "query.period.this_month",
        .lastMonth: "query.period.last_month",
        .thisYear: "query.period.this_year",
        .lastYear: "query.period.last_year",
        .allTime: "query.period.all_time",
    ]

    var queryPeriod: MilehoundQueryPeriod { MilehoundQueryPeriod(rawValue: rawValue) ?? .thisMonth }
}

/// The twelve expense questions Siri and Shortcuts can ask.
enum ExpenseQuestion: String, AppEnum {
    case total
    case byCategory
    case categoryShare
    case fuel
    case costPerKm
    case compare
    case topCategory
    case forecast
    case byVehicle
    case monthlyAverage
    case installments
    case lastFillUp

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "intent.param.expense_question")
    static let caseDisplayRepresentations: [ExpenseQuestion: DisplayRepresentation] = [
        .total: "intent.expense.total",
        .byCategory: "intent.expense.by_category",
        .categoryShare: "intent.expense.category_share",
        .fuel: "intent.expense.fuel",
        .costPerKm: "intent.expense.cost_per_km",
        .compare: "intent.expense.compare",
        .topCategory: "intent.expense.top_category",
        .forecast: "intent.expense.forecast",
        .byVehicle: "intent.expense.by_vehicle",
        .monthlyAverage: "intent.expense.monthly_average",
        .installments: "intent.expense.installments",
        .lastFillUp: "intent.expense.last_fill_up",
    ]

    var topic: MilehoundQueryTopic {
        switch self {
        case .total: .expenseTotal
        case .byCategory: .expenseByCategory
        case .categoryShare: .expenseCategoryShare
        case .fuel: .fuelSpend
        case .costPerKm: .costPerKm
        case .compare: .compareToPreviousPeriod
        case .topCategory: .topCategory
        case .forecast: .monthForecast
        case .byVehicle: .expenseByVehicle
        case .monthlyAverage: .averageMonthlySpend
        case .installments: .upcomingInstallments
        case .lastFillUp: .lastFillUp
        }
    }
}

enum IntentExpenseCategory: String, AppEnum {
    case fuel
    case trafficInsurance
    case casco
    case service
    case inspection
    case repair
    case accessory
    case hgs
    case parking
    case mtv
    case other

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "intent.param.expense_category")
    static let caseDisplayRepresentations: [IntentExpenseCategory: DisplayRepresentation] = [
        .fuel: "vehicles.care.expense.fuel",
        .trafficInsurance: "vehicles.care.expense.traffic_insurance",
        .casco: "vehicles.care.expense.casco",
        .service: "vehicles.care.expense.service",
        .inspection: "vehicles.care.expense.inspection",
        .repair: "vehicles.care.expense.repair",
        .accessory: "vehicles.care.expense.accessory",
        .hgs: "vehicles.care.expense.hgs",
        .parking: "vehicles.care.expense.parking",
        .mtv: "vehicles.care.expense.mtv",
        .other: "vehicles.care.expense.other",
    ]
}

/// Runs one query for an intent. Answers stay hidden while App Lock guards the data.
@MainActor
enum IntentQueryRunner {
    struct Output {
        var sentence: String
        var answer: MilehoundQueryAnswer?
    }

    static func run(_ query: MilehoundQuery) async -> Output {
        guard AppDataAccessPolicy.mayRevealPrivateData else {
            return Output(sentence: L10n.string("intent.locked"), answer: nil)
        }
        AppServices.runtime.bootstrap(container: AppServices.modelContainer)
        let answer = await MilehoundQueryEngine.shared.answer(query)
        return Output(sentence: MilehoundQueryFormatter.sentence(for: answer), answer: answer)
    }
}

/// Siri / Shortcuts snippet: the spoken sentence plus up to three breakdown rows.
struct QueryAnswerSnippetView: View {
    let sentence: String
    let answer: MilehoundQueryAnswer?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let primary = answer?.primary {
                Text(MilehoundQueryFormatter.text(primary))
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .glassPrimaryInk()
            }
            Text(sentence)
                .font(.subheadline)
                .glassSecondaryInk()
                .fixedSize(horizontal: false, vertical: true)
            ForEach((answer?.rows ?? []).prefix(3)) { row in
                HStack {
                    Text(MilehoundQueryFormatter.label(row.label))
                        .font(.footnote)
                        .glassSecondaryInk()
                    Spacer(minLength: 8)
                    Text(MilehoundQueryFormatter.text(row.value))
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .glassPrimaryInk()
                }
            }
        }
        .padding()
        .environment(\.shellPalette, AppSettings.shared.shellPalette)
    }
}

struct PeriodSummaryIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "intent.period_summary.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("intent.period_summary.description", categoryName: "intent.category.trips")
    }
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "intent.param.period", default: .thisMonth)
    var period: IntentPeriod

    @Parameter(title: "shortcut.start.vehicle")
    var vehicle: VehicleEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Distance \(\.$period) \(\.$vehicle)")
    }

    init() {}

    init(period: IntentPeriod) {
        self.period = period
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog & ShowsSnippetView {
        let output = await IntentQueryRunner.run(MilehoundQuery(topic: .distance, period: period.queryPeriod, vehicleID: vehicle?.id))
        var km = 0.0
        if case .distance(let meters)? = output.answer?.primary { km = meters / 1_000 }
        return .result(
            value: km,
            dialog: IntentDialog(stringLiteral: output.sentence),
            view: QueryAnswerSnippetView(sentence: output.sentence, answer: output.answer)
        )
    }
}

/// Estimated fuel cost of trips, optionally Home ↔ Work only. Same engine and sentence as the Ask panel.
struct TripCostIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "intent.trip_cost.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("intent.trip_cost.description", categoryName: "intent.category.trips")
    }
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "intent.param.period", default: .thisMonth)
    var period: IntentPeriod

    @Parameter(title: "intent.param.commute_only", default: false)
    var commuteOnly: Bool

    @Parameter(title: "shortcut.start.vehicle")
    var vehicle: VehicleEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$period)") {
            \.$commuteOnly
            \.$vehicle
        }
    }

    init() {}

    init(period: IntentPeriod, commuteOnly: Bool = false) {
        self.period = period
        self.commuteOnly = commuteOnly
    }

    var query: MilehoundQuery {
        MilehoundQuery(
            topic: .tripCost,
            period: period.queryPeriod,
            vehicleID: vehicle?.id,
            tripScope: commuteOnly ? .commute : .all
        )
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let output = await IntentQueryRunner.run(query)
        return .result(
            value: output.sentence,
            dialog: IntentDialog(stringLiteral: output.sentence),
            view: QueryAnswerSnippetView(sentence: output.sentence, answer: output.answer)
        )
    }
}

struct ExpenseQueryIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "intent.expense_query.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("intent.expense_query.description", categoryName: "intent.category.expenses")
    }
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "intent.param.expense_question", default: .total)
    var question: ExpenseQuestion

    @Parameter(title: "intent.param.period", default: .thisMonth)
    var period: IntentPeriod

    @Parameter(title: "shortcut.start.vehicle")
    var vehicle: VehicleEntity?

    @Parameter(title: "intent.param.expense_category")
    var category: IntentExpenseCategory?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$question) \(\.$period)") {
            \.$vehicle
            \.$category
        }
    }

    init() {}

    init(question: ExpenseQuestion, period: IntentPeriod = .thisMonth) {
        self.question = question
        self.period = period
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let query = MilehoundQuery(
            topic: question.topic,
            period: period.queryPeriod,
            vehicleID: vehicle?.id,
            expenseCategoryRaw: category?.rawValue
        )
        let output = await IntentQueryRunner.run(query)
        return .result(
            value: output.sentence,
            dialog: IntentDialog(stringLiteral: output.sentence),
            view: QueryAnswerSnippetView(sentence: output.sentence, answer: output.answer)
        )
    }
}

struct NextServiceIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "intent.next_service.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("intent.next_service.description", categoryName: "intent.category.vehicles")
    }
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "shortcut.start.vehicle")
    var vehicle: VehicleEntity?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let output = await IntentQueryRunner.run(MilehoundQuery(topic: .nextService, vehicleID: vehicle?.id))
        return .result(
            dialog: IntentDialog(stringLiteral: output.sentence),
            view: QueryAnswerSnippetView(sentence: output.sentence, answer: output.answer)
        )
    }
}

struct FuelRangeIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "intent.fuel_range.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("intent.fuel_range.description", categoryName: "intent.category.vehicles")
    }
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "shortcut.start.vehicle")
    var vehicle: VehicleEntity?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let output = await IntentQueryRunner.run(MilehoundQuery(topic: .fuelRange, vehicleID: vehicle?.id))
        return .result(
            dialog: IntentDialog(stringLiteral: output.sentence),
            view: QueryAnswerSnippetView(sentence: output.sentence, answer: output.answer)
        )
    }
}

struct LastTripIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "intent.last_trip.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("intent.last_trip.description", categoryName: "intent.category.trips")
    }
    nonisolated static var openAppWhenRun: Bool { false }
    nonisolated static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<TripEntity?> & ProvidesDialog {
        guard AppDataAccessPolicy.mayRevealPrivateData else {
            return .result(value: nil, dialog: IntentDialog(stringLiteral: L10n.string("intent.locked")))
        }
        guard let trip = TripEntityQuery.recent(limit: 1, in: AppServices.modelContainer.mainContext).first else {
            return .result(value: nil, dialog: IntentDialog(stringLiteral: L10n.string("intent.last_trip.none")))
        }
        let sentence = String(
            format: L10n.string("intent.last_trip.dialog"),
            trip.title,
            DateFormatters.formatDistance(trip.distanceKm * 1_000)
        )
        return .result(value: trip, dialog: IntentDialog(stringLiteral: sentence))
    }
}

/// Opens a trip from Siri, Spotlight, Shortcuts, or Visual Intelligence.
struct OpenTripIntent: OpenIntent {
    nonisolated static var title: LocalizedStringResource { "intent.open_trip.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("intent.open_trip.description")
    }
    nonisolated static var isDiscoverable: Bool { true }

    @Parameter(title: "intent.entity.trip")
    var target: TripEntity

    init() {}

    init(target: TripEntity) {
        self.target = target
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        TabSelection.shared.openTrip(id: target.id)
        return .result()
    }
}

/// Opens a vehicle's care page.
struct OpenVehicleIntent: OpenIntent {
    nonisolated static var title: LocalizedStringResource { "intent.open_vehicle.title" }
    nonisolated static var description: IntentDescription {
        IntentDescription("intent.open_vehicle.description")
    }
    nonisolated static var isDiscoverable: Bool { true }

    @Parameter(title: "shortcut.start.vehicle")
    var target: VehicleEntity

    init() {}

    init(target: VehicleEntity) {
        self.target = target
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        TabSelection.shared.openVehicleCare(vehicleID: target.id)
        return .result()
    }
}

/// System suggestions learn from what the user does in the app. Never donated while recording.
@MainActor
enum IntentDonations {
    static func statsViewed(period: IntentPeriod = .thisMonth) {
        donate(PeriodSummaryIntent(period: period))
    }

    static func expensesViewed() {
        donate(ExpenseQueryIntent(question: .total))
    }

    static func vehicleCareViewed() {
        donate(NextServiceIntent())
    }

    /// Call before the session starts; the recording guard drops it afterwards.
    static func tripStartRequested(vehicleID: UUID?) {
        guard let vehicleID,
              let entity = VehicleEntityQuery.fetchSortedEntities(from: AppServices.modelContainer.mainContext)
                .first(where: { $0.id == vehicleID })
        else { return }
        donate(StartTripRecordingIntent(vehicle: entity))
    }

    private static func donate<Intent: AppIntent>(_ intent: Intent) {
        guard !UITestSupport.shouldSkipExternalEffects, !TripRecordingService.sessionIsActive else { return }
        Task.detached(priority: .background) {
            _ = try? await intent.donate()
        }
    }
}
