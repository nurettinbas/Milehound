import Foundation
import SwiftData

/// Settings the rematch needs, copied on the main actor so the work itself can leave it.
struct SavedPlaceRematchOptions: Sendable {
    var privacyRadius: Double
    var suggestionsEnabled: Bool
    var workHours: TripCategoryWorkHours

    @MainActor
    static var current: SavedPlaceRematchOptions {
        let settings = AppSettings.shared
        return SavedPlaceRematchOptions(
            privacyRadius: settings.privacyRadiusMeters,
            suggestionsEnabled: settings.smartCategorySuggestionsEnabled,
            workHours: settings.workHours
        )
    }
}

/// Re-applies saved places to every finished trip. Call it from a detached task.
///
/// Each batch uses a new context, so a batch never writes from rows read before the user's
/// latest edit. Unfinished trips are left to the recorder, which is still writing them.
enum SavedPlaceRematchWorker {
    static let batchSize = 100

    /// - Returns: `false` when a fetch or save failed, so the caller can run it again later.
    static func run(container: ModelContainer, options: SavedPlaceRematchOptions) async -> Bool {
        do {
            let (ids, histogram) = try prepare(container: container, options: options)
            for start in stride(from: 0, to: ids.count, by: batchSize) {
                let batch = Array(ids[start..<min(start + batchSize, ids.count)])
                try rematch(batch, histogram: histogram, container: container, options: options)
                await Task.yield()
            }
            return true
        } catch {
            DevLog.shared.log(.recording, "placeRematch failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Reads the library once: trip ids (newest first) and the category table every batch shares.
    private static func prepare(
        container: ModelContainer,
        options: SavedPlaceRematchOptions
    ) throws -> ([UUID], [String: [String: Int]]) {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let places = try context.fetch(FetchDescriptor<SavedPlace>())
        guard !places.isEmpty else { return ([], [:]) }
        let trips = try context.fetch(FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        ))
        guard options.suggestionsEnabled else { return (trips.map(\.id), [:]) }
        // Routes are keyed by place name, so the table needs the new names. This context is
        // never saved: the names are written batch by batch below.
        for trip in trips {
            PlaceMatchingService.matchPlaces(for: trip, places: places, privacyRadius: options.privacyRadius)
        }
        return (trips.map(\.id), FrequentRoutesService.categoryHistogram(from: trips))
    }

    private static func rematch(
        _ ids: [UUID],
        histogram: [String: [String: Int]],
        container: ModelContainer,
        options: SavedPlaceRematchOptions
    ) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let places = try context.fetch(FetchDescriptor<SavedPlace>())
        guard !places.isEmpty else { return }
        let trips = try context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { ids.contains($0.id) }))
        PlaceMatchingService.rematchTrips(
            trips,
            places: places,
            privacyRadius: options.privacyRadius,
            suggestionsEnabled: options.suggestionsEnabled,
            workHours: options.workHours,
            histogram: histogram
        )
        // Every save reloads the visible lists, so a batch without changes must stay silent.
        if context.hasChanges { try context.save() }
    }
}

/// Coalesces requests: one run at a time, requests during a run add one more run.
@MainActor
final class SavedPlaceRematchScheduler {
    static let shared = SavedPlaceRematchScheduler()
    static let pendingKey = "milehound.places.rematchPending"

    private let container: () -> ModelContainer
    private let defaults: UserDefaults
    private var isRunning = false
    private var next: SavedPlaceRematchOptions?

    init(
        container: @escaping () -> ModelContainer = { AppServices.modelContainer },
        defaults: UserDefaults = .standard
    ) {
        self.container = container
        self.defaults = defaults
    }

    /// Call after the main context saved the place.
    func schedule(
        container override: ModelContainer? = nil,
        options: SavedPlaceRematchOptions,
        onFinished: (@Sendable @MainActor () -> Void)? = nil
    ) {
        // Stays set if the app is closed mid-run; `resumeIfNeeded` picks it up at launch.
        defaults.set(true, forKey: Self.pendingKey)
        guard !isRunning else {
            next = options
            return
        }
        isRunning = true
        let container = override ?? container()
        Task.detached(priority: .userInitiated) {
            let completed = await SavedPlaceRematchWorker.run(container: container, options: options)
            await self.finish(completed: completed, container: container, onFinished: onFinished)
        }
    }

    func resumeIfNeeded(container: ModelContainer? = nil) {
        guard defaults.bool(forKey: Self.pendingKey), !isRunning else { return }
        schedule(container: container, options: .current)
    }

    private func finish(
        completed: Bool,
        container: ModelContainer,
        onFinished: (@Sendable @MainActor () -> Void)?
    ) {
        isRunning = false
        if let options = next {
            next = nil
            schedule(container: container, options: options, onFinished: onFinished)
        } else if completed {
            defaults.set(false, forKey: Self.pendingKey)
        }
        onFinished?()
    }
}
