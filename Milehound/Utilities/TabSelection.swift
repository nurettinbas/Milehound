import Foundation
import SwiftUI

@MainActor
@Observable
final class TabSelection {
    static let shared = TabSelection()

    var selectedTab: AppTab = .trips
    /// Inbox is a root cover, not a page on the Trips stack.
    var showNotificationsCover = false
    /// Bumped when Start should reveal the recording card on Trips.
    private(set) var scrollToRecordingToken = 0
    /// Trips action sits with the bell in the trailing capsule. Hidden in merge mode and on the split library.
    var wideBookTrailingVisible = false
    /// Landscape book: bell, plus, and merge share one vertical capsule.
    var wideBookShowsPlusAndMerge = false
    var wideBookTrailingSymbol = "arrow.triangle.merge"
    var wideBookTrailingLabel = ""
    private(set) var wideBookTrailingToken = 0
    private(set) var wideBookJournalToken = 0
    private(set) var wideBookMergeToken = 0
    /// Set by care notification deep link; consumed by PairingTabView.
    private(set) var pendingVehicleCareID: UUID?
    private(set) var pendingStatsAnchor: StatsPremiumAnchor?
    private(set) var pendingTripID: UUID?
    /// The pending trip came from a system notification: show it without the push animation.
    private(set) var pendingTripOpensInstantly = false
    /// Trips tab stack. Trip rows, travel rows, and notification deep links all write here.
    var tripsPath = NavigationPath()

    func openPairing() {
        selectedTab = .pairing
    }

    func openTrips() {
        selectedTab = .trips
    }

    /// Search text the Trips list applies when it next appears ("March 2026" from the Ask panel).
    private(set) var pendingTripSearch: String?

    func openTrips(search: String) {
        pendingTripSearch = search
        selectedTab = .trips
    }

    func consumePendingTripSearch() -> String? {
        let value = pendingTripSearch
        pendingTripSearch = nil
        return value
    }

    /// Settings section to scroll to when Settings next appears.
    private(set) var pendingSettingsPane: SettingsPane?

    func openSettings(pane: SettingsPane) {
        pendingSettingsPane = pane
        selectedTab = .settings
    }

    func consumePendingSettingsPane() -> SettingsPane? {
        let value = pendingSettingsPane
        pendingSettingsPane = nil
        return value
    }

    func openNotifications() {
        showNotificationsCover = true
    }

    func closeNotifications() {
        showNotificationsCover = false
    }

    /// Switch to Trips and ask the list to show the recording card.
    func focusRecordingCard() {
        openTrips()
        scrollToRecordingToken += 1
    }

    func triggerWideBookTrailing() {
        wideBookTrailingToken += 1
    }

    func triggerNewJournal() {
        wideBookJournalToken += 1
    }

    func triggerMerge() {
        wideBookMergeToken += 1
    }

    func openVehicleCare(vehicleID: UUID) {
        pendingVehicleCareID = vehicleID
        selectedTab = .pairing
    }

    func consumePendingVehicleCareID() -> UUID? {
        let id = pendingVehicleCareID
        pendingVehicleCareID = nil
        return id
    }

    func openStats(anchor: StatsPremiumAnchor? = nil) {
        pendingStatsAnchor = anchor
        switch anchor {
        case .forecast, .recap, .routes, .achievements:
            selectedTab = .year
        default:
            selectedTab = .stats
        }
    }

    func openTrip(id: UUID, instantly: Bool = false) {
        if instantly { TripOpenGate.shared.begin(id) }
        pendingTripOpensInstantly = instantly
        pendingTripID = id
        selectedTab = .trips
        DevLog.shared.log(.tripDetail, "openTrip pending=\(id.uuidString.prefix(8)) path=\(tripsPath.count)")
    }

    /// Notification deep link: one trip on top of the list, never a second copy.
    func showFinishedTrip(_ trip: Trip, instantly: Bool = false) {
        var path = NavigationPath()
        path.append(trip)
        if instantly {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                tripsPath = path
                selectedTab = .trips
            }
        } else {
            tripsPath = path
            selectedTab = .trips
        }
        DevLog.shared.log(.tripDetail, "showFinishedTrip \(trip.id.uuidString.prefix(8)) path=\(tripsPath.count)")
    }

    /// Travel detail opens a member trip above the travel, on the same stack.
    func appendTrip(_ trip: Trip) {
        var path = tripsPath
        path.append(trip)
        tripsPath = path
        DevLog.shared.log(.tripDetail, "appendTrip \(trip.id.uuidString.prefix(8)) path=\(tripsPath.count)")
    }

    func consumePendingStatsAnchor() -> StatsPremiumAnchor? {
        let value = pendingStatsAnchor
        pendingStatsAnchor = nil
        return value
    }

    func consumePendingTripID() -> UUID? {
        let id = pendingTripID
        pendingTripID = nil
        return id
    }
}

/// Holds background upkeep while a tapped notification is opening its trip, so widget sums,
/// reminders, and backfills do not compete with that screen for the main thread.
@MainActor
final class TripOpenGate {
    static let shared = TripOpenGate()

    /// Upkeep never waits longer than this, even if the trip screen never reports back.
    static let limit: Duration = .seconds(3)
    /// The notification response can land just after the scene becomes active.
    private static let responseGrace: Duration = .milliseconds(60)

    private var openingID: UUID?
    private var openedAt = ContinuousClock.now

    var isOpening: Bool {
        openingID != nil && ContinuousClock.now - openedAt < Self.limit
    }

    func begin(_ id: UUID) {
        openingID = id
        openedAt = .now
    }

    func finish(_ id: UUID) {
        guard openingID == id else { return }
        openingID = nil
    }

    func waitUntilSettled() async {
        try? await Task.sleep(for: Self.responseGrace)
        while isOpening, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}

enum StatsPremiumAnchor: String, Hashable {
    case goal
    case forecast
    case recap
    case routes
    case achievements
}

enum AppTab: Hashable {
    case trips
    case stats
    case pairing
    case year
    case settings

    /// Matches `ContentView` TabView order: Trips, Vehicles, Statistics, Recap, Settings.
    var tabBarIndex: Int {
        switch self {
        case .trips: 0
        case .pairing: 1
        case .stats: 2
        case .year: 3
        case .settings: 4
        }
    }
}
