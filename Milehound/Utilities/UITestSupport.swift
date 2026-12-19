import CoreLocation
import Foundation
import SwiftData
import UIKit

enum UITestSupport {
    static var isEnabled: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting")
        #else
        false
        #endif
    }

    static var seedsSmartCategory: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.smartCategorySeed")
        #else
        false
        #endif
    }

    static let smartCategorySeedTripID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000ca")!

    /// No sample trip: the empty-library showcases on Trips, Stats, and Recap.
    static var seedsEmptyLibrary: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.emptyLibrary")
        #else
        false
        #endif
    }

    /// Two unlocked badges (First 100 km newest) plus an unread badge inbox row.
    static var seedsAchievementSpotlight: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.achievementSpotlightSeed")
        #else
        false
        #endif
    }

    static let achievementSpotlightNotificationBody = "First 100 km"

    /// Two finished trips plus a read "Trip ended" inbox row for the older one.
    static var seedsTripSwitch: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.tripSwitchSeed")
        #else
        false
        #endif
    }

    static let tripSwitchNewestID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000a1")!
    static let tripSwitchOlderID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000b2")!

    static var seedsExpenseCategory: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.expenseCategorySeed")
        #else
        false
        #endif
    }

    static let expenseCategorySeedVehicleID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000e1")!

    static var seedsOdometerCare: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.odometerCareSeed")
        #else
        false
        #endif
    }

    static let odometerCareSeedVehicleID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-000000000024")!

    /// Live-map planned route: a saved place, a fake straight-line route provider, and a
    /// fixed origin when the simulator has no GPS fix.
    static var seedsPlannedRoute: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.plannedRouteSeed")
        #else
        false
        #endif
    }

    /// Pretends the car is moving at 15 m/s so destination search locks.
    static var plannedRouteSpeedOverrideMps: Double? {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.plannedRouteMoving") ? 15 : nil
        #else
        nil
        #endif
    }

    /// The fake route opens with a median U-turn Apple-style: a left, then a left 20 m on.
    static var plannedRouteStartsWithUTurn: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.plannedRouteUTurn")
        #else
        false
        #endif
    }

    static let plannedRouteSeedPlaceID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000d5")!
    static let plannedRouteSeedOrigin = CLLocationCoordinate2D(latitude: 41.0082, longitude: 28.9784)

    /// Stationary Istanbul fix for planned-route UI tests, so the fake route is not built from the simulator GPS.
    static var plannedRouteSeedLocation: CLLocation {
        CLLocation(
            coordinate: plannedRouteSeedOrigin,
            altitude: 0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            course: 0,
            speed: 0,
            timestamp: Date()
        )
    }

    /// Closed landscape cover on a phone simulator. The journal detail uses the corner card.
    static var forcesClosedCoverLandscape: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.closedCover")
        #else
        false
        #endif
    }

    static let journalCoverSeedID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000c1")!
    static let journalCoverTripID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000c2")!

    static var seedsJournalCover: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.journalCoverSeed")
        #else
        false
        #endif
    }

    /// One travel journal with `journalLargeTripCount` routed trips, for the map and sheet load path.
    static var seedsJournalLarge: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.journalLargeSeed")
        #else
        false
        #endif
    }

    static let journalLargeSeedID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000e1")!
    static let journalLargeTripCount = 150

    static var showsDrivingSafetyNotice: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITesting.drivingNoticeSeed")
        #else
        false
        #endif
    }

    /// Recap clock under UI tests. Default is 15 March next year (off-season; the sample trip,
    /// dated now, falls in "last year"). `-UITesting.recapSeason` is 3 January next year (story window).
    static var recapNowOverride: Date? {
        #if DEBUG
        guard isEnabled else { return nil }
        let calendar = Calendar.current
        let nextYear = calendar.component(.year, from: Date()) + 1
        let inSeason = ProcessInfo.processInfo.arguments.contains("-UITesting.recapSeason")
        return calendar.date(from: DateComponents(
            year: nextYear,
            month: inSeason ? 1 : 3,
            day: inSeason ? 3 : 15,
            hour: 12
        ))
        #else
        nil
        #endif
    }

    /// `MilehoundTests` runs inside the app process (`TEST_HOST`); side effects must not touch host UI.
    static var isUnitTesting: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// WidgetKit, App Intents, Live Activities, and MapKit snapshots block XCTest quiescence.
    static var shouldSkipExternalEffects: Bool {
        isEnabled || isUnitTesting
    }

    @MainActor
    static func configureAppIfNeeded() {
        guard isEnabled else { return }
        UIView.setAnimationsEnabled(false)
        let settings = AppSettings.shared
        settings.completeOnboarding()
        settings.skipCarSetup()
        settings.appLockEnabled = IntelligenceUITestSupport.turnsAppLockOn
        if IntelligenceUITestSupport.forcesHingeFullyOpen {
            MilehoundHingeMonitor.shared.setFullyOpen(true)
        }
        settings.smartCategorySuggestionsEnabled = true
        // Persisted; a test that switches it off must not leak into the next launch.
        settings.intelligenceSuggestionsEnabled = true
        settings.weeklyDigestNotificationEnabled = false
        settings.appearanceMode = .system
        settings.shellPalette = .default
        settings.textSize = .standard
        AppLanguageStore.shared.select(.en)
        if showsDrivingSafetyNotice {
            DrivingSafetyNoticePolicy().reset()
        } else {
            DrivingSafetyNoticePolicy().markShown()
        }
        AppNotificationArchive.save([])
        AppNotificationStore.shared.reload()
        AppNotificationStore.shared.clearAll()
    }

    @MainActor
    static func seedSampleTripIfNeeded(container: ModelContainer) {
        guard isEnabled else { return }
        let context = container.mainContext
        var descriptor = FetchDescriptor<Trip>()
        descriptor.fetchLimit = 1
        let existing = (try? context.fetch(descriptor)) ?? []
        // Smart-category UI tests need the commute fixture to be the newest row. Skip the
        // generic sample trip on a fresh store so "first row" is unambiguous.
        if seedsTripSwitch {
            seedTripSwitchFixtures(in: context)
            try? context.save()
            return
        }
        if existing.isEmpty, !seedsSmartCategory, !seedsEmptyLibrary {
            let trip = PreviewData.sampleTrip
            context.insert(trip)
            for point in trip.points {
                context.insert(point)
            }
            TripRollupService.add(trip, in: context)
        }
        if seedsSmartCategory {
            let seedID = smartCategorySeedTripID
            let leftovers = (try? context.fetch(FetchDescriptor<Trip>())) ?? []
            for trip in leftovers where trip.id != seedID {
                context.delete(trip)
            }
            seedSmartCategoryFixtures(in: context)
        }
        if seedsExpenseCategory {
            seedExpenseCategoryFixtures(in: context)
        }
        if seedsOdometerCare {
            seedOdometerCareFixtures(in: context)
        }
        if seedsPlannedRoute {
            seedPlannedRouteFixtures(in: context)
        }
        if seedsJournalCover {
            seedJournalCoverFixtures(in: context)
        }
        if seedsJournalLarge {
            seedJournalLargeFixtures(in: context)
        }
        if seedsAchievementSpotlight {
            seedAchievementSpotlightFixtures(in: context)
        }
        #if DEBUG
        seedIntelligenceFixtures(in: context)
        #endif
        try? context.save()
    }

    #if DEBUG
    @MainActor
    private static func seedIntelligenceFixtures(in context: ModelContext) {
        func exists(_ id: UUID) -> Bool {
            var query = FetchDescriptor<VehicleProfile>(predicate: #Predicate { $0.id == id })
            query.fetchLimit = 1
            return (try? context.fetch(query).first) != nil
        }
        if IntelligenceUITestSupport.seedsFillUps, !exists(IntelligenceUITestSupport.fillUpSeedVehicleID) {
            IntelligenceFixtures.insertFillUpScenario(in: context)
        }
        if IntelligenceUITestSupport.seedsExpenseQA, !exists(IntelligenceFixtures.expenseSeedVehicleID) {
            IntelligenceFixtures.insertExpenseScenario(in: context)
        }
        if IntelligenceUITestSupport.seedsCommute {
            let homeID = IntelligenceFixtures.commuteHomeID
            var places = FetchDescriptor<SavedPlace>(predicate: #Predicate { $0.id == homeID })
            places.fetchLimit = 1
            if ((try? context.fetch(places)) ?? []).isEmpty {
                IntelligenceFixtures.insertCommuteScenario(in: context)
            }
        }
    }
    #endif

    /// Deterministic badges: catalog backfill is marked done so the sample trip cannot add a newer unlock.
    @MainActor
    static func seedAchievementSpotlightFixtures(in context: ModelContext) {
        let now = Date()
        for row in (try? context.fetch(FetchDescriptor<AchievementProgress>())) ?? [] {
            context.delete(row)
        }
        let older = AchievementProgress(achievementID: AchievementID.firstTrip.rawValue, currentValue: 1)
        older.unlockedAt = now.addingTimeInterval(-30 * 86_400)
        older.seenAt = older.unlockedAt
        let newest = AchievementProgress(
            achievementID: AchievementID.distance100.rawValue,
            currentValue: AchievementID.distance100.threshold
        )
        newest.unlockedAt = now.addingTimeInterval(-3_600)
        newest.seenAt = newest.unlockedAt
        context.insert(older)
        context.insert(newest)
        AchievementEvaluator.markCatalogSeeded()
        AppNotificationStore.shared.record(
            kind: .achievementUnlocked,
            title: "Badge earned",
            body: achievementSpotlightNotificationBody,
            action: TripNotificationService.openAchievementsAction,
            createdAt: now.addingTimeInterval(-3_600)
        )
    }

    @MainActor
    static func seedPlannedRouteFixtures(in context: ModelContext) {
        let oldest = Date(timeIntervalSince1970: 1_600_000_000)
        let seedID = plannedRouteSeedPlaceID
        var seedQuery = FetchDescriptor<SavedPlace>(predicate: #Predicate { $0.id == seedID })
        seedQuery.fetchLimit = 1
        if let seed = try? context.fetch(seedQuery).first {
            seed.createdAt = oldest
        } else {
            context.insert(
                SavedPlace(
                    id: seedID,
                    name: "Route Seed Office",
                    latitude: 41.0422,
                    longitude: 29.0083,
                    radiusMeters: 200,
                    kind: .work,
                    createdAt: oldest
                )
            )
        }
        // Eleven newer places sit above the seed, so the seed is the last row and the list scrolls.
        for offset in 1...11 {
            let id = UUID(uuidString: String(format: "AAAAAAAA-0000-4000-8000-0000000000%02X", 0xD5 + offset))!
            var query = FetchDescriptor<SavedPlace>(predicate: #Predicate { $0.id == id })
            query.fetchLimit = 1
            if (try? context.fetch(query).first) != nil { continue }
            context.insert(
                SavedPlace(
                    id: id,
                    name: String(format: "Saved Place %02d", offset),
                    latitude: 41.1 + Double(offset) * 0.02,
                    longitude: 29.01,
                    radiusMeters: 200,
                    kind: .other,
                    createdAt: oldest.addingTimeInterval(Double(offset) * 86_400)
                )
            )
        }
    }

    @MainActor
    static func seedJournalLargeFixtures(in context: ModelContext) {
        let seedID = journalLargeSeedID
        var existing = FetchDescriptor<TravelJournal>(predicate: #Predicate { $0.id == seedID })
        existing.fetchLimit = 1
        if let journal = try? context.fetch(existing).first {
            // Warm the route cache again: a relaunch keeps the store but not the memory layer.
            for trip in journal.trips {
                TripRoutePathCache.shared.storeForTesting(
                    TravelJournalFixtures.routePayload(for: trip),
                    for: trip.id
                )
            }
            return
        }
        let journal = TravelJournalFixtures.makeJournal(
            id: seedID,
            title: "Izmir Commutes",
            note: "Every drive between home and the mall.",
            tripCount: journalLargeTripCount,
            in: context
        )
        for trip in journal.trips {
            TripRoutePathCache.shared.storeForTesting(
                TravelJournalFixtures.routePayload(for: trip),
                for: trip.id
            )
        }
    }

    @MainActor
    static func seedJournalCoverFixtures(in context: ModelContext) {
        let seedID = journalCoverSeedID
        var existing = FetchDescriptor<TravelJournal>(predicate: #Predicate { $0.id == seedID })
        existing.fetchLimit = 1
        if (try? context.fetch(existing).first) != nil { return }
        let anchor = Date(timeIntervalSince1970: 1_700_000_000)
        let journal = TravelJournal(
            id: seedID,
            title: "Cover Seed",
            startedOn: anchor,
            endedOn: anchor.addingTimeInterval(3_600),
            note: "Seaside",
            tripCount: 1,
            distanceMeters: 12_000
        )
        let trip = Trip(
            id: journalCoverTripID,
            startedAt: anchor,
            endedAt: anchor.addingTimeInterval(3_600),
            distanceMeters: 12_000,
            startPlaceName: "Home",
            endPlaceName: "Office",
            journal: journal
        )
        context.insert(journal)
        context.insert(trip)
        journal.trips = [trip]
    }

    @MainActor
    static func seedOdometerCareFixtures(in context: ModelContext) {
        let seedID = odometerCareSeedVehicleID
        var existing = FetchDescriptor<VehicleProfile>(predicate: #Predicate { $0.id == seedID })
        existing.fetchLimit = 1
        if (try? context.fetch(existing).first) != nil { return }
        let anchor = Date(timeIntervalSince1970: 1_700_000_000)
        let vehicle = VehicleProfile(
            id: seedID,
            name: "Vespa",
            isDefault: true,
            currentOdometerKm: 9_000,
            odometerAnchorKm: 9_000,
            odometerAnchorAt: anchor,
            odometerTripMetersSinceAnchor: 0
        )
        context.insert(vehicle)
        let trip = Trip(
            startedAt: anchor.addingTimeInterval(3_600),
            endedAt: anchor.addingTimeInterval(7_200),
            distanceMeters: 500_000,
            vehicleID: seedID
        )
        context.insert(trip)
        VehicleOdometerService.tripAdded(trip, in: context)
        context.insert(VehicleSchedule(
            kind: .service,
            title: "Service",
            nextDueOdometerKm: 10_000,
            intervalKind: .everyKm,
            intervalKm: 4_000,
            vehicle: vehicle
        ))
    }

    @MainActor
    static func seedExpenseCategoryFixtures(in context: ModelContext) {
        let seedID = expenseCategorySeedVehicleID
        var existing = FetchDescriptor<VehicleProfile>(predicate: #Predicate { $0.id == seedID })
        existing.fetchLimit = 1
        if (try? context.fetch(existing).first) != nil { return }
        let vehicle = VehicleProfile(id: seedID, name: "Expense Seed")
        context.insert(vehicle)
    }

    @MainActor
    static func seedSmartCategoryFixtures(in context: ModelContext) {
        let seedID = smartCategorySeedTripID
        var existingSeed = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == seedID })
        existingSeed.fetchLimit = 1
        if let trip = try? context.fetch(existingSeed).first {
            applySmartCategoryPendingState(to: trip)
            return
        }

        let home = SavedPlace(
            name: "Home",
            latitude: 41.0,
            longitude: 29.0,
            radiusMeters: 300,
            kind: .home
        )
        let work = SavedPlace(
            name: "Work",
            latitude: 41.1,
            longitude: 29.1,
            radiusMeters: 300,
            kind: .work
        )
        context.insert(home)
        context.insert(work)

        let trip = Trip(
            id: seedID,
            distanceMeters: 8_000,
            category: .personal,
            startPlaceName: "Home",
            endPlaceName: "Work"
        )
        trip.startLatitude = home.latitude
        trip.startLongitude = home.longitude
        trip.endLatitude = work.latitude
        trip.endLongitude = work.longitude
        applySmartCategoryPendingState(to: trip)
        let startPoint = TripPoint(
            timestamp: trip.startedAt,
            latitude: home.latitude,
            longitude: home.longitude,
            sequence: 0,
            speedMps: 12,
            trip: trip
        )
        let endPoint = TripPoint(
            timestamp: trip.endedAt ?? Date(),
            latitude: work.latitude,
            longitude: work.longitude,
            sequence: 1,
            speedMps: 10,
            trip: trip
        )
        trip.points = [startPoint, endPoint]
        context.insert(trip)
        context.insert(startPoint)
        context.insert(endPoint)
    }

    @MainActor
    static func seedTripSwitchFixtures(in context: ModelContext) {
        let now = Date()
        insertStraightTrip(
            id: tripSwitchNewestID,
            name: "Switch A",
            startLatitude: 38.40,
            startLongitude: 27.10,
            endedAt: now.addingTimeInterval(-3_600),
            in: context
        )
        insertStraightTrip(
            id: tripSwitchOlderID,
            name: "Switch B",
            startLatitude: 38.30,
            startLongitude: 27.20,
            endedAt: now.addingTimeInterval(-86_400),
            in: context
        )
        let store = AppNotificationStore.shared
        store.record(
            kind: .tripEnded,
            title: "Trip ended",
            body: "Switch B ended",
            tripID: tripSwitchOlderID,
            createdAt: now.addingTimeInterval(-86_400)
        )
        store.markAllRead()
    }

    @MainActor
    private static func insertStraightTrip(
        id: UUID,
        name: String,
        startLatitude: Double,
        startLongitude: Double,
        endedAt: Date,
        in context: ModelContext
    ) {
        let pointCount = 60
        let step = 0.0005
        let startedAt = endedAt.addingTimeInterval(-Double(pointCount) * 5)
        let trip = Trip(
            id: id,
            startedAt: startedAt,
            endedAt: endedAt,
            distanceMeters: Double(pointCount) * 60,
            category: .personal,
            startPlaceName: "\(name) start",
            endPlaceName: "\(name) end"
        )
        trip.startLatitude = startLatitude
        trip.startLongitude = startLongitude
        trip.endLatitude = startLatitude + Double(pointCount - 1) * step
        trip.endLongitude = startLongitude + Double(pointCount - 1) * step
        context.insert(trip)
        var points: [TripPoint] = []
        for index in 0..<pointCount {
            let point = TripPoint(
                timestamp: startedAt.addingTimeInterval(Double(index) * 5),
                latitude: startLatitude + Double(index) * step,
                longitude: startLongitude + Double(index) * step,
                sequence: index,
                speedMps: 12,
                trip: trip
            )
            context.insert(point)
            points.append(point)
        }
        trip.points = points
        TripRollupService.add(trip, in: context)
    }

    /// Newest completed personal commute with a pending Business suggestion.
    @MainActor
    private static func applySmartCategoryPendingState(to trip: Trip) {
        let endedAt = Date().addingTimeInterval(-5)
        trip.startedAt = endedAt.addingTimeInterval(-1_500)
        trip.endedAt = endedAt
        trip.categoryID = BuiltInCategory.personalID.uuidString
        trip.categoryOriginRaw = TripCategoryOrigin.default.rawValue
        trip.pendingSuggestedCategoryID = BuiltInCategory.businessID.uuidString
        trip.pendingSuggestionReasonRaw = TripCategorySuggestionReason.place.rawValue
    }
}

/// Deterministic travel journals for UI tests, snapshots, and performance tests.
enum TravelJournalFixtures {
    static let origin = CLLocationCoordinate2D(latitude: 38.395, longitude: 27.155)
    static let pointsPerRoute = 120

    static func tripID(journal: UUID, index: Int) -> UUID {
        let prefix = String(journal.uuidString.prefix(8))
        return UUID(uuidString: String(format: "%@-0000-4000-8000-%012X", prefix, index))!
    }

    /// Trips spread over days, newest first in the list. Coordinates and fingerprints are set,
    /// so `routePayload(for:)` matches what the cache expects.
    @MainActor
    @discardableResult
    static func makeJournal(
        id: UUID,
        title: String,
        note: String?,
        tripCount: Int,
        anchor: Date = Date(timeIntervalSince1970: 1_781_000_000),
        in context: ModelContext
    ) -> TravelJournal {
        var trips: [Trip] = []
        var distance = 0.0
        for index in 0..<tripCount {
            let started = anchor.addingTimeInterval(-Double(index) * 43_200)
            let route = coordinates(for: index)
            let tripDistance = 3_400 + Double(index % 7) * 150
            let trip = Trip(
                id: tripID(journal: id, index: index),
                startedAt: started,
                endedAt: started.addingTimeInterval(720),
                distanceMeters: tripDistance,
                startPlaceName: index.isMultiple(of: 2) ? "Home" : "Mall",
                endPlaceName: index.isMultiple(of: 2) ? "Mall" : "Home"
            )
            trip.startLatitude = route.first?.latitude
            trip.startLongitude = route.first?.longitude
            trip.endLatitude = route.last?.latitude
            trip.endLongitude = route.last?.longitude
            distance += tripDistance
            trips.append(trip)
        }
        let journal = TravelJournal(
            id: id,
            title: title,
            startedOn: trips.last?.startedAt ?? anchor,
            endedOn: trips.first?.endedAt ?? anchor,
            note: note,
            tripCount: tripCount,
            distanceMeters: distance
        )
        context.insert(journal)
        for trip in trips {
            trip.journal = journal
            context.insert(trip)
        }
        journal.trips = trips
        try? context.save()
        return journal
    }

    /// A wavy route near Izmir. Each trip leans a little differently so the routes fan out.
    static func coordinates(for index: Int) -> [CLLocationCoordinate2D] {
        let lean = Double(index % 11) * 0.0009
        return (0..<pointsPerRoute).map { step in
            let t = Double(step) / Double(pointsPerRoute - 1)
            return CLLocationCoordinate2D(
                latitude: origin.latitude + t * 0.03 + sin(t * .pi * 3) * 0.002,
                longitude: origin.longitude + lean + t * 0.01 + cos(t * .pi * 2 + Double(index)) * 0.0015
            )
        }
    }

    static func samples(for index: Int, startedAt: Date) -> [[RouteSample]] {
        let route = coordinates(for: index)
        let samples = route.enumerated().map { step, coordinate in
            // Slow, medium, and fast stretches, so the selected route shows every speed band.
            let phase = Double(step) / Double(max(route.count - 1, 1))
            let speed = phase < 0.33 ? 8.0 : (phase < 0.66 ? 17.0 : 28.0)
            return RouteSample(
                coordinate: coordinate,
                timestamp: startedAt.addingTimeInterval(Double(step) * 6),
                speedMps: speed
            )
        }
        return [samples]
    }

    static func routePayload(for trip: Trip) -> TripRoutePathPayload {
        let index = Int(trip.id.uuidString.suffix(12), radix: 16) ?? 0
        return TripRoutePathPayload.from(
            samples: samples(for: index, startedAt: trip.startedAt),
            fingerprint: TripRoutePathFingerprint.make(from: trip)
        )
    }
}
