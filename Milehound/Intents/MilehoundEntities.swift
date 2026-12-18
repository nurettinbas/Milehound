import AppIntents
import CoreSpotlight
import Foundation
import SwiftData

/// Shared model → entity mapping for queries, Spotlight, and onscreen awareness.
/// Trip titles use locality names only (never street addresses); privacy-zone places are never exposed.
enum MilehoundEntityMapping {
    static func trip(_ trip: Trip) -> TripEntity {
        TripEntity(
            id: trip.id,
            title: tripTitle(trip),
            date: trip.startedAt,
            distanceKm: trip.distanceMeters / 1_000
        )
    }

    static func tripTitle(_ trip: Trip) -> String {
        if let label = trip.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        let start = trip.startLocality ?? ""
        let end = trip.endLocality ?? ""
        switch (start.isEmpty, end.isEmpty) {
        case (false, false) where start != end: return "\(start) → \(end)"
        case (false, _): return start
        case (_, false): return end
        default: return L10n.string("intent.trip.untitled")
        }
    }

    static func place(_ place: SavedPlace) -> PlaceEntity? {
        guard !place.isPrivacyZone else { return nil }
        return PlaceEntity(id: place.id, name: place.name)
    }

    static func vehicle(_ vehicle: VehicleProfile) -> VehicleEntity {
        VehicleEntity.from(vehicle)
    }
}

struct TripEntity: AppEntity, Identifiable {
    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "intent.entity.trip")
    }

    static let defaultQuery = TripEntityQuery()

    var id: UUID

    @Property(title: "intent.trip.title")
    var title: String

    @Property(title: "intent.trip.date")
    var date: Date

    @Property(title: "intent.trip.distance")
    var distanceKm: Double

    init(id: UUID, title: String, date: Date, distanceKm: Double) {
        self.id = id
        self.title = title
        self.date = date
        self.distanceKm = distanceKm
    }

    var displayRepresentation: DisplayRepresentation {
        let when = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(DateFormatters.currentLocale))
        let distance = DateFormatters.formatDistance(distanceKm * 1_000)
        return DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(when) · \(distance)",
            image: DisplayRepresentation.Image(systemName: "car.fill")
        )
    }
}

struct PlaceEntity: AppEntity, Identifiable, Hashable, Sendable {
    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "intent.entity.place")
    }

    static let defaultQuery = PlaceEntityQuery()

    var id: UUID
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: DisplayRepresentation.Image(systemName: "mappin.circle.fill"))
    }
}

@available(iOS 18.0, *)
extension TripEntity: IndexedEntity {}

@available(iOS 18.0, *)
extension PlaceEntity: IndexedEntity {}

@available(iOS 18.0, *)
extension VehicleEntity: IndexedEntity {}

enum TripEntityFilter: Sendable {
    case minKm(Double)
    case maxKm(Double)
    case after(Date)
    case before(Date)
    case titleContains(String)

    func matches(_ entity: TripEntity) -> Bool {
        switch self {
        case .minKm(let km): entity.distanceKm >= km
        case .maxKm(let km): entity.distanceKm <= km
        case .after(let date): entity.date >= date
        case .before(let date): entity.date <= date
        case .titleContains(let text): entity.title.localizedCaseInsensitiveContains(text)
        }
    }
}

struct TripEntityQuery: EntityPropertyQuery, EntityStringQuery {
    static let suggestionLimit = 10
    static let searchLimit = 50
    static let propertyScanLimit = 2_000

    static var properties: QueryProperties {
        QueryProperties {
            Property(\TripEntity.$distanceKm) {
                GreaterThanOrEqualToComparator { TripEntityFilter.minKm($0) }
                LessThanOrEqualToComparator { TripEntityFilter.maxKm($0) }
            }
            Property(\TripEntity.$date) {
                GreaterThanOrEqualToComparator { TripEntityFilter.after($0) }
                LessThanOrEqualToComparator { TripEntityFilter.before($0) }
            }
            Property(\TripEntity.$title) {
                ContainsComparator { TripEntityFilter.titleContains($0) }
            }
        }
    }

    static var sortingOptions: SortingOptions {
        SortingOptions {
            SortableBy(\TripEntity.$date)
            SortableBy(\TripEntity.$distanceKm)
        }
    }

    func entities(for identifiers: [UUID]) async throws -> [TripEntity] {
        await MainActor.run { Self.fetch(ids: identifiers, in: AppServices.modelContainer.mainContext) }
    }

    func suggestedEntities() async throws -> [TripEntity] {
        await MainActor.run { Self.recent(limit: Self.suggestionLimit, in: AppServices.modelContainer.mainContext) }
    }

    func entities(matching string: String) async throws -> [TripEntity] {
        await MainActor.run { Self.search(string, in: AppServices.modelContainer.mainContext) }
    }

    func entities(
        matching comparators: [TripEntityFilter],
        mode: ComparatorMode,
        sortedBy: [EntityQuerySort<TripEntity>],
        limit: Int?
    ) async throws -> [TripEntity] {
        let candidates = await MainActor.run {
            Self.recent(limit: Self.propertyScanLimit, in: AppServices.modelContainer.mainContext)
        }
        var matched = candidates.filter { entity in
            switch mode {
            case .and: comparators.allSatisfy { $0.matches(entity) }
            case .or: comparators.isEmpty || comparators.contains { $0.matches(entity) }
            }
        }
        if let sort = sortedBy.first {
            let ascending = sort.order == .ascending
            switch sort.by {
            case \TripEntity.$distanceKm:
                matched.sort { ascending ? $0.distanceKm < $1.distanceKm : $0.distanceKm > $1.distanceKm }
            default:
                matched.sort { ascending ? $0.date < $1.date : $0.date > $1.date }
            }
        }
        if let limit { matched = Array(matched.prefix(limit)) }
        return matched
    }

    @MainActor
    static func fetch(ids: [UUID], in context: ModelContext) -> [TripEntity] {
        guard AppDataAccessPolicy.mayRevealPrivateData else { return [] }
        let wanted = ids
        let descriptor = FetchDescriptor<Trip>(predicate: #Predicate { wanted.contains($0.id) })
        return ((try? context.fetch(descriptor)) ?? []).map(MilehoundEntityMapping.trip)
    }

    @MainActor
    static func recent(limit: Int, in context: ModelContext) -> [TripEntity] {
        guard AppDataAccessPolicy.mayRevealPrivateData else { return [] }
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return ((try? context.fetch(descriptor)) ?? []).map(MilehoundEntityMapping.trip)
    }

    @MainActor
    static func search(_ text: String, in context: ModelContext) -> [TripEntity] {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return recent(limit: suggestionLimit, in: context) }
        let folded = MilehoundQueryKeywordParser.fold(needle)
        return recent(limit: propertyScanLimit, in: context)
            .filter { MilehoundQueryKeywordParser.fold($0.title).contains(folded) }
            .prefix(searchLimit)
            .map { $0 }
    }
}

struct PlaceEntityQuery: EntityStringQuery, Sendable {
    func entities(for identifiers: [UUID]) async throws -> [PlaceEntity] {
        let wanted = Set(identifiers)
        return await all().filter { wanted.contains($0.id) }
    }

    func suggestedEntities() async throws -> [PlaceEntity] {
        await all()
    }

    func entities(matching string: String) async throws -> [PlaceEntity] {
        await all().filter { $0.name.localizedCaseInsensitiveContains(string) }
    }

    private func all() async -> [PlaceEntity] {
        await MainActor.run { Self.fetchAll(in: AppServices.modelContainer.mainContext) }
    }

    @MainActor
    static func fetchAll(in context: ModelContext) -> [PlaceEntity] {
        let descriptor = FetchDescriptor<SavedPlace>(sortBy: [SortDescriptor(\.name, order: .forward)])
        return ((try? context.fetch(descriptor)) ?? []).compactMap(MilehoundEntityMapping.place)
    }
}
