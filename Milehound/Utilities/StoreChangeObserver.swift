import Combine
import SwiftData
import SwiftUI

extension View {
    /// Runs `action` whenever any `ModelContext` saves, for views that keep their own fetched
    /// arrays instead of a `@Query` and so have to reload themselves.
    ///
    /// `ModelContext.didSave` is delivered on whichever thread performed the save. Background
    /// workers such as `TripDerivedBackfiller` and `TripRollupRebuilder` save from their own
    /// `@ModelActor`. SwiftUI's `onReceive` requires the publisher itself to emit on the main
    /// thread — hopping only the handler still trips "Publishing changes from background threads".
    ///
    /// `receive(on:)` uses a scheduler that runs immediately when already on main. A plain
    /// `DispatchQueue.main` hop would defer a deletion by a runloop turn, and rendering a row
    /// that still points at a deleted model is a crash, not a glitch.
    ///
    /// Pass `ignoresRecordingBatches: true` when the view shows completed trips only. A recording
    /// saves its GPS points every few seconds, and none of those saves can change such a view.
    func onStoreSave(
        ignoresRecordingBatches: Bool = false,
        perform action: @escaping @Sendable @MainActor () -> Void
    ) -> some View {
        modifier(StoreSaveModifier(ignoresRecordingBatches: ignoresRecordingBatches, action: action))
    }
}

private struct StoreSaveModifier: ViewModifier {
    let ignoresRecordingBatches: Bool
    let action: @Sendable @MainActor () -> Void
    /// Optional: previews and hosted tests may not inject it. Every save reloads then.
    @Environment(TripRecordingService.self) private var recordingService: TripRecordingService?

    func body(content: Content) -> some View {
        content.onReceive(
            NotificationCenter.default
                .publisher(for: ModelContext.didSave)
                .receive(on: MainImmediateScheduler.shared)
        ) { notification in
            let batchTripID = ignoresRecordingBatches
                ? StoreSaveChanges(notification)?.recordingBatchTripID
                : nil
            MainActor.assumeIsolated {
                if let batchTripID, batchTripID == recordingService?.liveTripPersistentID { return }
                action()
            }
        }
    }
}

/// What one `ModelContext.didSave` says it wrote.
struct StoreSaveChanges: Sendable {
    let inserted: Set<PersistentIdentifier>
    let updated: Set<PersistentIdentifier>
    let deleted: Set<PersistentIdentifier>

    init(
        inserted: Set<PersistentIdentifier>,
        updated: Set<PersistentIdentifier>,
        deleted: Set<PersistentIdentifier>
    ) {
        self.inserted = inserted
        self.updated = updated
        self.deleted = deleted
    }

    /// `nil` when the notification does not list all three sets. The caller must reload then.
    init?(_ notification: Notification) {
        guard let inserted = Self.identifiers(.insertedIdentifiers, in: notification),
              let updated = Self.identifiers(.updatedIdentifiers, in: notification),
              let deleted = Self.identifiers(.deletedIdentifiers, in: notification)
        else { return nil }
        self.init(inserted: inserted, updated: updated, deleted: deleted)
    }

    /// The trip whose GPS points this save added, when the save did nothing else.
    ///
    /// The trip itself is always in `updated`: a batch also writes its running distance. Any other
    /// insert, update, or deletion (a note edited mid-drive, a deleted trip) makes this `nil`.
    var recordingBatchTripID: PersistentIdentifier? {
        guard deleted.isEmpty, !inserted.isEmpty,
              inserted.allSatisfy({ $0.entityName == Self.pointEntity })
        else { return nil }
        let others = updated.subtracting(inserted)
        guard others.count == 1, let trip = others.first, trip.entityName == Self.tripEntity else { return nil }
        return trip
    }

    // `Schema.entityName(for:)` needs iOS 18. An entity is named after its class.
    private static let pointEntity = String(describing: TripPoint.self)
    private static let tripEntity = String(describing: Trip.self)

    private static func identifiers(
        _ key: ModelContext.NotificationKey,
        in notification: Notification
    ) -> Set<PersistentIdentifier>? {
        let value = notification.userInfo?[key.rawValue] ?? notification.userInfo?[key]
        if let set = value as? Set<PersistentIdentifier> { return set }
        if let array = value as? [PersistentIdentifier] { return Set(array) }
        return nil
    }
}

/// `DispatchQueue.main` always async-hops, even when the caller is already on main.
/// This scheduler keeps that case synchronous so `onStoreSave` can reload before the next body.
private struct MainImmediateScheduler: Scheduler {
    typealias SchedulerTimeType = DispatchQueue.SchedulerTimeType
    typealias SchedulerOptions = Never

    static let shared = MainImmediateScheduler()

    var now: SchedulerTimeType { DispatchQueue.main.now }
    var minimumTolerance: SchedulerTimeType.Stride { DispatchQueue.main.minimumTolerance }

    func schedule(options: SchedulerOptions?, _ action: @escaping () -> Void) {
        if Thread.isMainThread {
            action()
        } else {
            nonisolated(unsafe) let action = action
            DispatchQueue.main.async {
                action()
            }
        }
    }

    func schedule(
        after date: SchedulerTimeType,
        tolerance: SchedulerTimeType.Stride,
        options: SchedulerOptions?,
        _ action: @escaping () -> Void
    ) {
        nonisolated(unsafe) let action = action
        DispatchQueue.main.schedule(after: date, tolerance: tolerance, options: nil) {
            action()
        }
    }

    func schedule(
        after date: SchedulerTimeType,
        interval: SchedulerTimeType.Stride,
        tolerance: SchedulerTimeType.Stride,
        options: SchedulerOptions?,
        _ action: @escaping () -> Void
    ) -> any Cancellable {
        nonisolated(unsafe) let action = action
        return DispatchQueue.main.schedule(
            after: date,
            interval: interval,
            tolerance: tolerance,
            options: nil
        ) {
            action()
        }
    }
}
