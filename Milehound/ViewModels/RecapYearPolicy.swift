import Foundation
import SwiftData

enum RecapYearPolicy {
    /// The story is always the last completed calendar year — never year-to-date.
    static func displayYear(now: Date = RecapClock.now(), calendar: Calendar = .current) -> Int {
        calendar.component(.year, from: now) - 1
    }

    static func seenKey(for year: Int) -> String {
        "recap.seen.\(year)"
    }

    static func shouldPresent(_ snapshot: YearRecapSnapshot?) -> Bool {
        snapshot?.hasData == true
    }

    /// Cached snapshot first; otherwise daily rollups (no trip scan).
    @MainActor
    static func yearHasData(_ year: Int, in context: ModelContext, calendar: Calendar = .current) -> Bool {
        if let cached = YearRecapCache.load(year: year) {
            return cached.hasData
        }
        guard
            let yearStart = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
            let yearEnd = calendar.date(byAdding: .year, value: 1, to: yearStart)
        else { return false }
        let descriptor = FetchDescriptor<TripDailyRollup>(
            predicate: #Predicate { rollup in
                rollup.dayStart >= yearStart && rollup.dayStart < yearEnd
            }
        )
        let rollups = (try? context.fetch(descriptor)) ?? []
        let tripCount = rollups.reduce(0) { $0 + $1.tripCount }
        let distance = rollups.reduce(0.0) { $0 + $1.distanceMeters }
        return tripCount > 0 && distance > 0
    }
}

/// The Recap tab shows the story hub only in the January window (1–7 Jan), first on the tab.
/// Links (notification, inbox, `milehound://stats/recap`) still open the story any time.
enum RecapStoryWindowPolicy {
    /// `hasData` runs only inside the window, so the rest of the year costs a date compare.
    static func isHubVisible(
        now: Date = RecapClock.now(),
        calendar: Calendar = .current,
        hasData: () -> Bool
    ) -> Bool {
        let year = RecapYearPolicy.displayYear(now: now, calendar: calendar)
        guard RecapPromoPolicy.isWithinWindow(now: now, recapYear: year, calendar: calendar) else { return false }
        return hasData()
    }

    /// The snapshot is built in January only: the window plus the late-January catch-up invitation.
    static func buildsSnapshot(
        now: Date = RecapClock.now(),
        calendar: Calendar = .current,
        pendingPlay: Bool
    ) -> Bool {
        pendingPlay || RecapPromoPolicy.isJanuary(now: now, calendar: calendar)
    }
}

/// Wall clock for recap timing. UI tests pin it so the January window never flakes.
enum RecapClock {
    static func now() -> Date {
        UITestSupport.recapNowOverride ?? Date()
    }
}

enum RecapPromoPolicy {
    static let windowDays = 7

    static func dismissedKey(for year: Int) -> String {
        "recap.promo.dismissed.\(year)"
    }

    static func catchUpPresentedKey(for year: Int) -> String {
        "recap.promo.catchUpPresented.\(year)"
    }

    /// 1 January 00:00 local of the year after `year`.
    static func windowStart(forRecapYear year: Int, calendar: Calendar = .current) -> Date? {
        calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1))
    }

    static func isJanuary(now: Date = RecapClock.now(), calendar: Calendar = .current) -> Bool {
        calendar.component(.month, from: now) == 1
    }

    /// Inclusive of 1 Jan 00:00, exclusive of 8 Jan 00:00.
    static func isWithinWindow(
        now: Date = RecapClock.now(),
        recapYear: Int,
        calendar: Calendar = .current
    ) -> Bool {
        guard let start = windowStart(forRecapYear: recapYear, calendar: calendar),
              let end = calendar.date(byAdding: .day, value: windowDays, to: start)
        else { return false }
        return now >= start && now < end
    }

    static func shouldPresent(
        hasData: Bool,
        dismissed: Bool,
        catchUpPresented: Bool,
        recapYear: Int,
        now: Date = RecapClock.now(),
        calendar: Calendar = .current
    ) -> Bool {
        guard hasData, !dismissed else { return false }
        guard isJanuary(now: now, calendar: calendar) else { return false }
        guard RecapYearPolicy.displayYear(now: now, calendar: calendar) == recapYear else { return false }
        if isWithinWindow(now: now, recapYear: recapYear, calendar: calendar) {
            return true
        }
        return !catchUpPresented
    }

    static func noteDismissed(year: Int, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: dismissedKey(for: year))
    }

    static func noteCatchUpPresented(year: Int, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: catchUpPresentedKey(for: year))
    }
}

enum RecapNotificationPolicy {
    static func notifiedKey(for year: Int) -> String {
        "recap.notified.\(year)"
    }

    /// Previous calendar year — only during January, when that recap is complete.
    static func catchUpYear(now: Date = Date(), calendar: Calendar = .current) -> Int? {
        calendar.component(.month, from: now) == 1
            ? calendar.component(.year, from: now) - 1
            : nil
    }

    /// 1 January 09:00 local of the year after `year`.
    static func fireDate(forRecapYear year: Int, calendar: Calendar = .current) -> Date? {
        calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1, hour: 9, minute: 0))
    }

    static func shouldNotify(hasData: Bool, seen: Bool, alreadyNotified: Bool) -> Bool {
        hasData && !seen && !alreadyNotified
    }
}

/// Identifiable wrapper so the recap cover is never presented empty.
/// `fullScreenCover(isPresented:)` + `if let snapshot` draws a blank white
/// screen when SwiftUI builds the cover before the optional is copied in.
struct RecapStorySession: Identifiable, Equatable {
    let id: UUID
    let snapshot: YearRecapSnapshot
    let startPage: RecapStoryPage?

    init(snapshot: YearRecapSnapshot, startPage: RecapStoryPage? = nil) {
        self.id = UUID()
        self.snapshot = snapshot
        self.startPage = startPage
    }
}
