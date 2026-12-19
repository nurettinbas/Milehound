import Foundation
import Observation

/// One Ask panel conversation turn. The model may only turn the question into fixed fields;
/// every number comes from `MilehoundQueryEngine` and every sentence from the formatter.
@MainActor
@Observable
final class AssistantSession {
    enum Phase: Equatable {
        case idle
        case loading
        case answered(Reply)
        case notUnderstood
        case locked
    }

    struct Reply: Equatable {
        var sentence: String
        var answer: MilehoundQueryAnswer
        /// The on-device model read the question (the keyword parser could not).
        var usedModel: Bool
        /// How the question was read ("March 2026 · Commute · Trip cost").
        var interpretation: String = ""
        /// Which trips a commute answer counted.
        var basisNote: String?
        /// Commute question with no saved Home and Work and nothing in the Business category.
        var suggestsAddingPlaces = false
        /// Answered by changing the previous question.
        var isFollowUp = false
    }

    struct VehicleRef: Equatable, Sendable {
        var id: UUID
        var name: String
    }

    var question = ""
    private(set) var phase: Phase = .idle
    let contextVehicleID: UUID?
    /// Last answered question. A follow-up that names only a month, period, vehicle, or trip
    /// scope changes this one. Cleared by `resetContext` and when the panel closes.
    private(set) var context: MilehoundQuery?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let resolveVehicles: @MainActor () -> [VehicleRef]
    @ObservationIgnored private let modelParse: @MainActor (String, [String], [String]) async -> IntelligenceParsedQuestion?
    @ObservationIgnored private let answerQuery: @MainActor (MilehoundQuery) async -> MilehoundQueryAnswer
    @ObservationIgnored private let mayReveal: @MainActor () -> Bool
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let calendar: Calendar

    init(
        contextVehicleID: UUID? = nil,
        resolveVehicles: @escaping @MainActor () -> [VehicleRef] = AssistantSession.storeVehicles,
        modelParse: @escaping @MainActor (String, [String], [String]) async -> IntelligenceParsedQuestion? = { question, vehicles, categories in
            await IntelligenceService.shared.parse(question: question, vehicleNames: vehicles, categoryRaws: categories)
        },
        answerQuery: @escaping @MainActor (MilehoundQuery) async -> MilehoundQueryAnswer = { query in
            await MilehoundQueryEngine.shared.answer(query)
        },
        mayReveal: @escaping @MainActor () -> Bool = { AppDataAccessPolicy.mayRevealPrivateData },
        now: @escaping @MainActor () -> Date = { Date() },
        calendar: Calendar = .current
    ) {
        self.contextVehicleID = contextVehicleID
        self.resolveVehicles = resolveVehicles
        self.modelParse = modelParse
        self.answerQuery = answerQuery
        self.mayReveal = mayReveal
        self.now = now
        self.calendar = calendar
    }

    /// Placeholder key: a follow-up hint once something was answered.
    var placeholderKey: String {
        context == nil ? "assistant.placeholder" : "assistant.placeholder.follow_up"
    }

    /// Forget the previous question; the next one starts fresh.
    func resetContext() {
        task?.cancel()
        context = nil
        question = ""
        phase = .idle
    }

    var trimmedQuestion: String {
        question.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func ask(_ text: String? = nil) {
        if let text { question = text }
        let asked = IntelligenceOutputGuard.clippedInput(trimmedQuestion)
        guard !asked.isEmpty else { return }
        task?.cancel()
        guard mayReveal() else {
            phase = .locked
            return
        }
        phase = .loading
        task = Task { [weak self] in
            guard let self else { return }
            let result = await self.resolve(asked)
            guard !Task.isCancelled else { return }
            self.phase = result
            // The answer stays on screen; the field is ready for a follow-up.
            if case .answered = result, self.question.trimmingCharacters(in: .whitespacesAndNewlines) == asked {
                self.question = ""
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    func resolve(_ asked: String) async -> Phase {
        let vehicles = resolveVehicles()
        let names = vehicles.map(\.name)
        let categories = VehicleExpenseCategory.allCases.map(\.rawValue)
        let refinement = MilehoundQueryKeywordParser.refinement(asked, vehicleNames: names, categoryRaws: categories)
        var usedModel = false
        var isFollowUp = false
        let query: MilehoundQuery
        if let parsed = refinement.question {
            query = makeQuery(parsed, vehicles: vehicles)
        } else if let context, refinement.refinesSomething {
            query = refinement.applied(to: context, vehicleIDs: vehicles.map(\.id), now: now(), calendar: calendar)
            isFollowUp = true
        } else if let parsed = await modelParse(asked, names, categories) {
            query = makeQuery(parsed, vehicles: vehicles)
            usedModel = true
        } else {
            return .notUnderstood
        }
        let answer = await answerQuery(query)
        context = answer.query
        return .answered(Reply(
            sentence: MilehoundQueryFormatter.sentence(for: answer),
            answer: answer,
            usedModel: usedModel,
            interpretation: MilehoundQueryFormatter.interpretation(for: answer.query, vehicleName: answer.vehicleName),
            basisNote: MilehoundQueryFormatter.basisNote(answer.scopeBasis),
            suggestsAddingPlaces: answer.scopeBasis == .businessCategory && answer.isEmpty && !answer.needsSetup,
            isFollowUp: isFollowUp
        ))
    }

    private func makeQuery(_ parsed: IntelligenceParsedQuestion, vehicles: [VehicleRef]) -> MilehoundQuery {
        let vehicleID = parsed.vehicleIndex.flatMap { vehicles.indices.contains($0) ? vehicles[$0].id : nil }
            ?? contextVehicleID
        return MilehoundQuery(
            topic: parsed.topic,
            period: parsed.period,
            vehicleID: vehicleID,
            expenseCategoryRaw: parsed.expenseCategoryRaw,
            month: parsed.month?.resolved(now: now(), calendar: calendar),
            tripScope: parsed.tripScope?.tripScope ?? .all
        )
    }

    /// Where "Show records" goes: the vehicle page when a vehicle is set, otherwise Stats or Trips.
    enum SourceDestination: Equatable {
        case vehicle(UUID)
        case stats
        case trips
        /// Trips filtered to the named month, through the Trips search ("March 2026").
        case tripsInMonth(MilehoundQueryMonth)
    }

    static func sourceDestination(for query: MilehoundQuery) -> SourceDestination {
        if let vehicleID = query.vehicleID { return .vehicle(vehicleID) }
        guard query.topic.isTripTopic else { return .stats }
        return query.month.map(SourceDestination.tripsInMonth) ?? .trips
    }

    static func storeVehicles() -> [VehicleRef] {
        VehicleEntityQuery.fetchSortedEntities(from: AppServices.modelContainer.mainContext)
            .map { VehicleRef(id: $0.id, name: $0.name) }
    }

    static let exampleKeys: [String] = [
        "assistant.example.spend_month",
        "assistant.example.fuel_share",
        "assistant.example.distance_month",
    ]
}
