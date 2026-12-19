import Foundation
import SwiftData
@preconcurrency import UserNotifications

/// Decisions for the Monday digest, kept pure for tests.
enum WeeklyDigestNotificationPolicy {
    static let weekday = 2 // Monday in the Gregorian calendar
    static let hour = 9

    /// Next Monday 09:00 strictly after `now`, in the calendar's time zone.
    static func fireDate(after now: Date, calendar: Calendar) -> Date? {
        calendar.nextDate(
            after: now,
            matching: DateComponents(hour: hour, minute: 0, second: 0, weekday: weekday),
            matchingPolicy: .nextTime
        )
    }

    /// The seven days that end at the start of the fire day: Monday to Sunday.
    static func windowEnd(forFireDate fire: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: fire)
    }

    /// `nil` means no notification. App Lock keeps numbers off the lock screen.
    static func body(hasTrips: Bool, appLocked: Bool, generated: String?, template: String) -> String? {
        guard hasTrips else { return nil }
        if appLocked { return L10n.string("weekly.notification.body.locked") }
        return generated ?? template
    }
}

/// One pending Monday 09:00 request, rebuilt when the app comes forward and when a trip ends,
/// so the body always counts the trips recorded so far.
@MainActor
enum WeeklyDigestNotificationScheduler {
    static let identifier = "milehound.weekly.digest"

    static func reschedule(in context: ModelContext, now: Date = Date(), calendar: Calendar = .current) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        guard AppSettings.shared.weeklyDigestNotificationEnabled,
              let fire = WeeklyDigestNotificationPolicy.fireDate(after: now, calendar: calendar) else { return }
        let end = WeeklyDigestNotificationPolicy.windowEnd(forFireDate: fire, calendar: calendar)
        let digest = WeeklyDigestBuilder.digest(endingAt: end, in: context, calendar: calendar)
        let template = WeeklyDigestBuilder.notificationTemplate(digest)
        let appLocked = AppSettings.shared.appLockEnabled
        guard let body = WeeklyDigestNotificationPolicy.body(
            hasTrips: digest.hasTrips,
            appLocked: appLocked,
            generated: WeeklyDigestNarrative.cachedSentence(for: digest, slot: .notification),
            template: template
        ) else { return }
        schedule(body: body, fire: fire, calendar: calendar)

        // A sentence written now replaces the template; the request id stays the same.
        guard !appLocked, WeeklyDigestNarrative.cachedSentence(for: digest, slot: .notification) == nil else { return }
        Task { @MainActor in
            guard let sentence = await WeeklyDigestNarrative.prepare(for: digest, slot: .notification),
                  AppSettings.shared.weeklyDigestNotificationEnabled, !AppSettings.shared.appLockEnabled else { return }
            schedule(body: sentence, fire: fire, calendar: calendar)
        }
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    private static func schedule(body: String, fire: Date, calendar: Calendar) {
        let content = UNMutableNotificationContent()
        content.title = L10n.string("weekly.notification.title")
        content.body = body
        content.sound = .default
        content.apply(.weeklyDigest)
        content.userInfo = [TripNotificationService.actionUserInfoKey: TripNotificationService.openTripsAction]
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
        UNUserNotificationCenter.current().add(request)
    }
}
