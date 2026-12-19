import AppIntents
import CoreSpotlight
import CryptoKit
import Foundation
import SwiftData

/// Keeps vehicles, places, and recent trips in Spotlight as App Entities (iOS 18+).
/// Reindexes only when the store fingerprint changes; the fingerprint is the index client state,
/// so nothing extra is written to disk. Trips and places stay out while App Lock is on.
@MainActor
final class EntitySpotlightIndexer {
    static let shared = EntitySpotlightIndexer()

    nonisolated static let indexName = "milehound.entities"
    static let tripMonths = 24
    static let tripLimit = 2_000

    private var running: Task<Void, Never>?

    func refreshIfNeeded(container: ModelContainer = AppServices.modelContainer) {
        guard !UITestSupport.shouldSkipExternalEffects, !TripRecordingService.sessionIsActive else { return }
        guard running == nil else { return }
        guard #available(iOS 18.0, *) else { return }
        let fingerprint = Self.fingerprint(in: container.mainContext)
        running = Task { @MainActor in
            defer { self.running = nil }
            await self.reindex(fingerprint: fingerprint, container: container)
        }
    }

    /// Restore, reset, delete-all, and merge call this before the store changes underneath.
    func clearAll() async {
        guard #available(iOS 18.0, *) else { return }
        running?.cancel()
        running = nil
        let index = CSSearchableIndex(name: Self.indexName)
        try? await index.deleteAppEntities(ofType: TripEntity.self)
        try? await index.deleteAppEntities(ofType: PlaceEntity.self)
        try? await index.deleteAppEntities(ofType: VehicleEntity.self)
        try? await index.deleteAllSearchableItems()
    }

    @available(iOS 18.0, *)
    private func reindex(fingerprint: Data, container: ModelContainer) async {
        if let last = await Self.lastClientState(), last == fingerprint { return }
        let context = container.mainContext
        let vehicles = ((try? context.fetch(FetchDescriptor<VehicleProfile>())) ?? []).map(MilehoundEntityMapping.vehicle)
        let includePrivate = AppDataAccessPolicy.mayIndexPrivateEntities
        let places = includePrivate ? PlaceEntityQuery.fetchAll(in: context) : []
        let trips = includePrivate ? Self.recentTrips(in: context) : []
        guard !Task.isCancelled else { return }
        await Self.writeIndex(vehicles: vehicles, places: places, trips: trips, fingerprint: fingerprint)
    }

    /// Runs off the main actor and owns its `CSSearchableIndex`, so the non-Sendable index
    /// never crosses an isolation boundary.
    @available(iOS 18.0, *)
    private nonisolated static func writeIndex(
        vehicles: [VehicleEntity],
        places: [PlaceEntity],
        trips: [TripEntity],
        fingerprint: Data
    ) async {
        let index = CSSearchableIndex(name: indexName)
        try? await index.deleteAppEntities(ofType: TripEntity.self)
        try? await index.deleteAppEntities(ofType: PlaceEntity.self)
        try? await index.deleteAppEntities(ofType: VehicleEntity.self)
        index.beginBatch()
        try? await index.indexAppEntities(vehicles)
        if !places.isEmpty { try? await index.indexAppEntities(places) }
        if !trips.isEmpty { try? await index.indexAppEntities(trips) }
        try? await index.endBatch(withClientState: fingerprint)
    }

    private static func recentTrips(in context: ModelContext) -> [TripEntity] {
        let cutoff = Calendar.current.date(byAdding: .month, value: -tripMonths, to: Date()) ?? .distantPast
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && $0.startedAt >= cutoff },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = tripLimit
        return MilehoundEntityMapping.trips((try? context.fetch(descriptor)) ?? [], in: context)
    }

    /// Changes when trips are added, removed, renamed, or when vehicles, places, lock, or language change.
    static func fingerprint(in context: ModelContext) -> Data {
        var hasher = SHA256()
        let tripCount = (try? context.fetchCount(FetchDescriptor<Trip>())) ?? 0
        var newest = FetchDescriptor<Trip>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        newest.fetchLimit = 1
        let latest = (try? context.fetch(newest))?.first
        let vehicles = (try? context.fetch(FetchDescriptor<VehicleProfile>())) ?? []
        let places = (try? context.fetch(FetchDescriptor<SavedPlace>())) ?? []
        var parts: [String] = [
            "\(tripCount)",
            latest.map { "\($0.id.uuidString)|\($0.startedAt.timeIntervalSince1970)|\($0.label ?? "")" } ?? "",
            AppDataAccessPolicy.mayIndexPrivateEntities ? "open" : "locked",
            IntelligenceFacts.currentLanguageCode,
        ]
        parts += vehicles.map { "v\($0.id.uuidString)\($0.name)" }.sorted()
        parts += places.map { "p\($0.id.uuidString)\($0.name)\($0.isPrivacyZone)\($0.kind.rawValue)" }.sorted()
        // Titles on older trips (user edits, model titles) change without touching the newest trip.
        parts.append("t\(TripTitleBuilder.revision)")
        hasher.update(data: Data(parts.joined(separator: "\u{1F}").utf8))
        return Data(hasher.finalize())
    }

    private nonisolated static func lastClientState() async -> Data? {
        let index = CSSearchableIndex(name: indexName)
        return await withCheckedContinuation { continuation in
            index.fetchLastClientState { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}
