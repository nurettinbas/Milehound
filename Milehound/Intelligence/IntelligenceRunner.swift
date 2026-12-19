import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum IntelligenceError: Error, Equatable {
    case unavailable
    case rejectedByGuard
    case timedOut
    case modelFailed
}

/// Short texts the model may write. Each one is built only from the facts handed in.
enum IntelligenceTextTask: String, Sendable, CaseIterable {
    case recapNarrative
    case statsWhy
    case tripNote
    case summaryNotification
    /// List title for a trip. Its facts carry no numbers, so the guard rejects any number.
    case tripTitle
    case weeklyDigest

    var maxLength: Int {
        switch self {
        case .recapNarrative: 180
        case .statsWhy: 180
        case .tripNote: 160
        case .summaryNotification: 140
        case .tripTitle: TripTitleBuilder.maxLength
        case .weeklyDigest: 140
        }
    }
}

/// Facts for one generation. `allowedNumbers` is the full set of numbers the output may contain.
struct IntelligenceFacts: Sendable, Hashable {
    var lines: [String]
    var allowedNumbers: [Double]
    var languageCode: String

    init(lines: [String], allowedNumbers: [Double], languageCode: String = IntelligenceFacts.currentLanguageCode) {
        self.lines = lines
        self.allowedNumbers = allowedNumbers
        self.languageCode = languageCode
    }

    var fingerprint: String {
        lines.joined(separator: "\u{1F}") + "|" + languageCode
    }

    /// Every number printed in `lines`, in all the ways TR and EN may write it, is allowed in the output.
    static func derived(from lines: [String]) -> IntelligenceFacts {
        let numbers = lines.flatMap { IntelligenceOutputGuard.numberTokens(in: $0) }
            .flatMap { IntelligenceOutputGuard.interpretations(of: $0) }
        return IntelligenceFacts(lines: lines, allowedNumbers: numbers)
    }

    static var currentLanguageCode: String {
        SharedLanguage.locale.language.languageCode?.identifier ?? "en"
    }
}

/// Picks one option from a fixed list (categories). Never returns free text.
enum IntelligencePickTask: String, Sendable {
    case tripCategory
    case expenseCategory
}

/// A user question reduced to fixed fields. The query engine turns it into numbers; the model never does.
struct IntelligenceParsedQuestion: Sendable, Equatable {
    var topic: MilehoundQueryTopic
    var period: MilehoundQueryPeriod
    var vehicleIndex: Int?
    var expenseCategoryRaw: String?
    var month: IntelligenceParsedMonth? = nil
    var tripScope: IntelligenceParsedTripScope? = nil
}

/// A named month before it is pinned to a year against "now".
struct IntelligenceParsedMonth: Sendable, Equatable {
    var month: Int
    /// Explicit year ("Mart 2025"), else nil.
    var year: Int?
    /// "geçen Mart" / "last March": one year before the latest one.
    var previousYear: Bool = false

    func resolved(now: Date, calendar: Calendar) -> MilehoundQueryMonth {
        let mention = NaturalDateVocabulary.MonthMention(wordIndex: 0, month: month, explicitYear: year, previousYear: previousYear)
        return MilehoundQueryMonth(year: NaturalDateVocabulary.resolvedYear(for: mention, now: now, calendar: calendar), month: month)
    }
}

enum IntelligenceParsedTripScope: Sendable, Equatable {
    case commute
    case business

    var tripScope: MilehoundTripScope {
        switch self {
        case .commute: .commute
        case .business: .category(BuiltInCategory.businessID.uuidString)
        }
    }
}

/// Parts a question names, each optional. Complete when it has a topic; otherwise it can only
/// refine the previous question.
struct IntelligenceQuestionRefinement: Sendable, Equatable {
    var topic: MilehoundQueryTopic?
    var period: MilehoundQueryPeriod?
    var month: IntelligenceParsedMonth?
    var vehicleIndex: Int?
    var expenseCategoryRaw: String?
    var tripScope: IntelligenceParsedTripScope?

    /// Names something a follow-up can change.
    var refinesSomething: Bool {
        period != nil || month != nil || vehicleIndex != nil || expenseCategoryRaw != nil || tripScope != nil
    }

    /// A full question, when the topic is known.
    var question: IntelligenceParsedQuestion? {
        guard let topic else { return nil }
        return IntelligenceParsedQuestion(
            topic: topic,
            period: period ?? .thisMonth,
            vehicleIndex: vehicleIndex,
            expenseCategoryRaw: expenseCategoryRaw,
            month: month,
            tripScope: tripScope
        )
    }

    /// The previous query with what this one names changed. A scope on an expense question
    /// turns it into a trip-cost question ("Bu ay ne kadar harcadım?" → "Peki işe gidip gelmek?").
    func applied(to previous: MilehoundQuery, vehicleIDs: [UUID], now: Date, calendar: Calendar) -> MilehoundQuery {
        var query = previous
        if let topic { query.topic = topic }
        if let month {
            query.month = month.resolved(now: now, calendar: calendar)
        } else if let period {
            query.period = period
            query.month = nil
        }
        if let index = vehicleIndex, vehicleIDs.indices.contains(index) { query.vehicleID = vehicleIDs[index] }
        if let expenseCategoryRaw { query.expenseCategoryRaw = expenseCategoryRaw }
        if let tripScope {
            query.tripScope = tripScope.tripScope
            if !query.topic.isTripTopic { query.topic = .tripCost }
        }
        return query
    }
}

protocol IntelligenceRunning: Sendable {
    func text(for task: IntelligenceTextTask, facts: IntelligenceFacts) async throws -> String
    func pick(_ task: IntelligencePickTask, context: String, options: [String]) async throws -> Int?
    func parse(question: String, vehicleNames: [String], categoryRaws: [String]) async throws -> IntelligenceParsedQuestion
}

enum IntelligenceRunnerFactory {
    static func make() -> any IntelligenceRunning {
        if IntelligenceUITestSupport.usesFakeRunner { return FakeIntelligenceRunner() }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return FoundationModelsRunner() }
        #endif
        return UnavailableIntelligenceRunner()
    }
}

/// Every call goes through here: gate check, cache, timeout, and the number guard.
@MainActor
final class IntelligenceService {
    static let shared = IntelligenceService()

    private let gate: IntelligenceGate
    private let runner: any IntelligenceRunning
    private let cache: IntelligenceResultCache
    private let timeout: Duration
    private let queue: IntelligenceCallQueue
    private let backgroundAllowed: @MainActor () -> Bool

    init(
        gate: IntelligenceGate = .shared,
        runner: any IntelligenceRunning = IntelligenceRunnerFactory.make(),
        cache: IntelligenceResultCache = IntelligenceResultCache(),
        timeout: Duration = .seconds(8),
        queue: IntelligenceCallQueue = IntelligenceCallQueue(),
        backgroundAllowed: @escaping @MainActor () -> Bool = { IntelligenceBackgroundPolicy.allowsBackgroundWork() }
    ) {
        self.gate = gate
        self.runner = runner
        self.cache = cache
        self.timeout = timeout
        self.queue = queue
        self.backgroundAllowed = backgroundAllowed
    }

    var isEnabled: Bool { gate.canGenerate }

    /// Grows each time a user call cancels a running background call.
    var preemptionCount: Int { queue.preemptionCount }

    /// The gate, plus Low Power Mode and heat for background work.
    func mayRun(_ priority: IntelligencePriority) -> Bool {
        gate.canGenerate && (priority == .user || backgroundAllowed())
    }

    /// Guarded text or `nil`. Callers show their template text on `nil`.
    func text(
        for task: IntelligenceTextTask,
        facts: IntelligenceFacts,
        priority: IntelligencePriority = .user
    ) async -> String? {
        guard mayRun(priority) else { return nil }
        let key = task.rawValue + "|" + facts.fingerprint
        if let cached = await cache.value(for: key) { return cached }
        let runner = runner
        guard let raw = await call(priority, { try await runner.text(for: task, facts: facts) }) else {
            return nil
        }
        guard let safe = IntelligenceOutputGuard.validate(raw, allowedNumbers: facts.allowedNumbers, maxLength: task.maxLength) else {
            return nil
        }
        await cache.store(safe, for: key)
        return safe
    }

    func pick(
        _ task: IntelligencePickTask,
        context: String,
        options: [String],
        priority: IntelligencePriority = .user
    ) async -> Int? {
        guard mayRun(priority), !options.isEmpty else { return nil }
        let trimmed = IntelligenceOutputGuard.clippedInput(context)
        guard !trimmed.isEmpty else { return nil }
        let runner = runner
        let picked = await call(priority, { try await runner.pick(task, context: trimmed, options: options) })
        guard let index = picked ?? nil, options.indices.contains(index) else { return nil }
        return index
    }

    func parse(question: String, vehicleNames: [String], categoryRaws: [String]) async -> IntelligenceParsedQuestion? {
        guard gate.canGenerate else { return nil }
        let trimmed = IntelligenceOutputGuard.clippedInput(question)
        guard !trimmed.isEmpty else { return nil }
        let runner = runner
        guard let parsed = await call(.user, {
            try await runner.parse(question: trimmed, vehicleNames: vehicleNames, categoryRaws: categoryRaws)
        }) else { return nil }
        return Self.validated(parsed, vehicleNames: vehicleNames, categoryRaws: categoryRaws)
    }

    /// Drops any field the model filled outside the lists it was given.
    nonisolated static func validated(
        _ parsed: IntelligenceParsedQuestion,
        vehicleNames: [String],
        categoryRaws: [String]
    ) -> IntelligenceParsedQuestion {
        var safe = parsed
        if let index = safe.vehicleIndex, !vehicleNames.indices.contains(index) { safe.vehicleIndex = nil }
        if let raw = safe.expenseCategoryRaw, !categoryRaws.contains(raw) { safe.expenseCategoryRaw = nil }
        if let month = safe.month {
            if !(1...12).contains(month.month) {
                safe.month = nil
            } else if let year = month.year, !(2000...2100).contains(year) {
                safe.month?.year = nil
            }
        }
        if !safe.topic.isTripTopic { safe.tripScope = nil }
        return safe
    }

    func invalidateCache() async {
        await cache.removeAll()
    }

    /// One model call at a time, with the timeout. Nil on failure, timeout, or preemption.
    private func call<T: Sendable>(
        _ priority: IntelligencePriority,
        _ work: @escaping @Sendable () async throws -> T
    ) async -> T? {
        let timeout = timeout
        return await queue.run(priority) {
            try await Self.withTimeout(timeout, work)
        }
    }

    private nonisolated static func withTimeout<T: Sendable>(
        _ timeout: Duration,
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw IntelligenceError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw IntelligenceError.modelFailed }
            return first
        }
    }
}

struct UnavailableIntelligenceRunner: IntelligenceRunning {
    func text(for task: IntelligenceTextTask, facts: IntelligenceFacts) async throws -> String {
        throw IntelligenceError.unavailable
    }

    func pick(_ task: IntelligencePickTask, context: String, options: [String]) async throws -> Int? {
        throw IntelligenceError.unavailable
    }

    func parse(question: String, vehicleNames: [String], categoryRaws: [String]) async throws -> IntelligenceParsedQuestion {
        throw IntelligenceError.unavailable
    }
}

/// Deterministic stand-in for UI tests, snapshots, and unit tests. Echoes the facts so the guard passes.
struct FakeIntelligenceRunner: IntelligenceRunning {
    var pickIndex: Int? = 0
    var parsed: IntelligenceParsedQuestion? = nil

    func text(for task: IntelligenceTextTask, facts: IntelligenceFacts) async throws -> String {
        if task == .tripTitle, let purpose = facts.lines.first(where: { $0.hasPrefix(IntelligenceFactsBuilder.purposePrefix) }) {
            return String(purpose.dropFirst(IntelligenceFactsBuilder.purposePrefix.count))
        }
        let body = facts.lines.prefix(2).joined(separator: " · ")
        return String(body.prefix(task.maxLength))
    }

    func pick(_ task: IntelligencePickTask, context: String, options: [String]) async throws -> Int? {
        pickIndex
    }

    func parse(question: String, vehicleNames: [String], categoryRaws: [String]) async throws -> IntelligenceParsedQuestion {
        if let parsed { return parsed }
        return MilehoundQueryKeywordParser.parse(question, vehicleNames: vehicleNames, categoryRaws: categoryRaws)
            ?? IntelligenceParsedQuestion(topic: .expenseTotal, period: .thisMonth, vehicleIndex: nil, expenseCategoryRaw: nil)
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct FoundationModelsRunner: IntelligenceRunning {
    @Generable
    struct Sentence {
        @Guide(description: "One short sentence. Use only numbers that appear in the facts.")
        var text: String
    }

    @Generable
    struct Choice {
        @Guide(description: "Zero-based index of the best option, or -1 when none fits.")
        var index: Int
        @Guide(description: "True only when the text clearly points to that option.")
        var confident: Bool
    }

    @Generable
    struct ParsedQuestion {
        @Guide(description: "What the user asks about.")
        var topic: Topic
        @Guide(description: "Time range of the question.")
        var period: Period
        @Guide(description: "Zero-based index of the named vehicle, or -1 when none is named.")
        var vehicleIndex: Int
        @Guide(description: "Exact expense category key from the list, or empty.")
        var category: String
        @Guide(description: "Month number 1-12 when the question names a month, else 0.")
        var month: Int
        @Guide(description: "Four-digit year when the question names one, else 0.")
        var year: Int
        @Guide(description: "Which trips: all, commute (home and work), or business trips.")
        var scope: Scope
    }

    @Generable
    enum Scope {
        case all
        case commute
        case business
    }

    @Generable
    enum Topic {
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
        case nextService
        case lastFillUp
        case fuelRange
        case tripCost
    }

    @Generable
    enum Period {
        case today
        case thisWeek
        case thisMonth
        case lastMonth
        case thisYear
        case lastYear
        case allTime
    }

    private var model: SystemLanguageModel { .default }

    func text(for task: IntelligenceTextTask, facts: IntelligenceFacts) async throws -> String {
        let session = LanguageModelSession(model: model, instructions: instructions(for: task, languageCode: facts.languageCode))
        let prompt = "Facts:\n" + facts.lines.joined(separator: "\n")
        let response = try await session.respond(
            to: prompt,
            generating: Sentence.self,
            options: GenerationOptions(temperature: 0.3, maximumResponseTokens: 120)
        )
        return response.content.text
    }

    func pick(_ task: IntelligencePickTask, context: String, options: [String]) async throws -> Int? {
        let session = LanguageModelSession(
            model: model,
            instructions: "Classify a vehicle log entry into one of the listed options. Answer -1 when unsure. Never invent an option."
        )
        let list = options.enumerated().map { "\($0.offset): \($0.element)" }.joined(separator: "\n")
        let response = try await session.respond(
            to: "Options:\n\(list)\n\nEntry:\n\(context)",
            generating: Choice.self,
            options: GenerationOptions(temperature: 0)
        )
        let choice = response.content
        guard choice.confident, choice.index >= 0 else { return nil }
        return choice.index
    }

    func parse(question: String, vehicleNames: [String], categoryRaws: [String]) async throws -> IntelligenceParsedQuestion {
        let session = LanguageModelSession(
            model: model,
            instructions: """
            Map a driver's question about their own trips and vehicle costs to fixed fields. \
            Do not answer the question and do not compute amounts. The question may be Turkish or English. \
            Questions about what trips or commuting cost use tripCost; expense questions use the expense topics.
            """
        )
        let vehicles = vehicleNames.enumerated().map { "\($0.offset): \($0.element)" }.joined(separator: "\n")
        let response = try await session.respond(
            to: "Vehicles:\n\(vehicles)\n\nExpense categories: \(categoryRaws.joined(separator: ", "))\n\nQuestion: \(question)",
            generating: ParsedQuestion.self,
            options: GenerationOptions(temperature: 0)
        )
        let content = response.content
        let scope: IntelligenceParsedTripScope? = switch content.scope {
        case .all: nil
        case .commute: .commute
        case .business: .business
        }
        return IntelligenceParsedQuestion(
            topic: Self.topic(content.topic),
            period: Self.period(content.period),
            vehicleIndex: content.vehicleIndex >= 0 ? content.vehicleIndex : nil,
            expenseCategoryRaw: content.category.isEmpty ? nil : content.category,
            month: content.month > 0 ? IntelligenceParsedMonth(month: content.month, year: content.year > 0 ? content.year : nil) : nil,
            tripScope: scope
        )
    }

    private func instructions(for task: IntelligenceTextTask, languageCode: String) -> String {
        let language = languageCode == "tr" ? "Turkish" : "English"
        let goal: String
        switch task {
        case .recapNarrative: goal = "Write one or two short, warm sentences summarising the driver's year."
        case .statsWhy: goal = "Explain in one sentence why this period's value changed."
        case .tripNote: goal = "Write a short one-sentence note describing this trip, as the driver would write it in their log."
        case .summaryNotification: goal = "Write a one-sentence notification body summarising this period."
        case .weeklyDigest: goal = """
            Write one short, friendly sentence about the driver's last seven days next to the week before. \
            Describe, never judge: no advice, no praise or blame.
            """
        case .tripTitle: goal = """
            Write a title of two to five words for this trip, saying what it was for, like a heading \
            in a driving log. No numbers, no street addresses, no quotes, no final full stop.
            """
        }
        return """
        \(goal) Write in \(language). Use only the facts given. Copy any number exactly as written in the facts; \
        never compute, round, or add numbers. Do not give driving advice. Do not address the user while driving.
        """
    }

    private static func topic(_ topic: Topic) -> MilehoundQueryTopic {
        switch topic {
        case .distance: .distance
        case .tripCount: .tripCount
        case .expenseTotal: .expenseTotal
        case .expenseByCategory: .expenseByCategory
        case .expenseCategoryShare: .expenseCategoryShare
        case .fuelSpend: .fuelSpend
        case .costPerKm: .costPerKm
        case .compareToPreviousPeriod: .compareToPreviousPeriod
        case .topCategory: .topCategory
        case .monthForecast: .monthForecast
        case .expenseByVehicle: .expenseByVehicle
        case .averageMonthlySpend: .averageMonthlySpend
        case .upcomingInstallments: .upcomingInstallments
        case .nextService: .nextService
        case .lastFillUp: .lastFillUp
        case .fuelRange: .fuelRange
        case .tripCost: .tripCost
        }
    }

    private static func period(_ period: Period) -> MilehoundQueryPeriod {
        switch period {
        case .today: .today
        case .thisWeek: .thisWeek
        case .thisMonth: .thisMonth
        case .lastMonth: .lastMonth
        case .thisYear: .thisYear
        case .lastYear: .lastYear
        case .allTime: .allTime
        }
    }
}
#endif
