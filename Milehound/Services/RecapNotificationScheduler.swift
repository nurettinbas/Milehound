import Foundation
import SwiftData
@preconcurrency import UserNotifications

enum RecapNotificationScheduler {
    static let actionUserInfoKey = TripNotificationService.actionUserInfoKey
    static let yearUserInfoKey = TripNotificationService.targetUserInfoKey

    private static let idPrefix = "milehound.recap."

    static func notificationIdentifier(year: Int) -> String {
        "\(idPrefix)\(year)"
    }

    @MainActor
    static func reschedule(in context: ModelContext, now: Date = Date()) {
        TripNotificationService.requestAuthorizationIfNeeded()
        let calendar = Calendar.current
        let catchUp = RecapNotificationPolicy.catchUpYear(now: now, calendar: calendar)
        let inProgress = calendar.component(.year, from: now)
        let catchUpPlan = catchUp.map { year in
            RecapEnqueuePlan(
                year: year,
                seen: UserDefaults.standard.bool(forKey: RecapYearPolicy.seenKey(for: year)),
                notified: UserDefaults.standard.bool(forKey: RecapNotificationPolicy.notifiedKey(for: year)),
                hasData: RecapYearPolicy.yearHasData(year, in: context, calendar: calendar)
            )
        }
        let inProgressPlan = RecapEnqueuePlan(
            year: inProgress,
            seen: UserDefaults.standard.bool(forKey: RecapYearPolicy.seenKey(for: inProgress)),
            notified: UserDefaults.standard.bool(forKey: RecapNotificationPolicy.notifiedKey(for: inProgress)),
            hasData: RecapYearPolicy.yearHasData(inProgress, in: context, calendar: calendar)
        )
        UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { $0.hasPrefix(idPrefix) }
            if !ids.isEmpty {
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
            }
            Task { @MainActor in
                if let catchUpPlan {
                    enqueue(catchUpPlan, now: now, calendar: calendar)
                }
                enqueue(inProgressPlan, now: now, calendar: calendar)
            }
        }
    }

    static func noteRecapConsumed(year: Int) {
        UserDefaults.standard.set(true, forKey: RecapYearPolicy.seenKey(for: year))
        UserDefaults.standard.set(true, forKey: RecapNotificationPolicy.notifiedKey(for: year))
        let identifier = notificationIdentifier(year: year)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    static func markNotifiedIfNeeded(from userInfo: [AnyHashable: Any]) {
        guard let raw = userInfo[yearUserInfoKey] as? String, let year = Int(raw) else { return }
        UserDefaults.standard.set(true, forKey: RecapNotificationPolicy.notifiedKey(for: year))
    }

    @MainActor
    private static func enqueue(_ plan: RecapEnqueuePlan, now: Date, calendar: Calendar) {
        guard RecapNotificationPolicy.shouldNotify(
            hasData: plan.hasData,
            seen: plan.seen,
            alreadyNotified: plan.notified
        ) else { return }
        guard let fireDate = RecapNotificationPolicy.fireDate(forRecapYear: plan.year, calendar: calendar) else {
            return
        }

        if fireDate > now {
            schedule(year: plan.year, fireDate: fireDate, calendar: calendar, body: notificationBody(year: plan.year))
        } else if RecapNotificationPolicy.catchUpYear(now: now, calendar: calendar) == plan.year {
            deliverCatchUp(year: plan.year)
        }
    }

    /// Generated only while the app is in the foreground and unlocked; otherwise the fixed text.
    @MainActor
    private static func notificationBody(year: Int) -> String {
        YearRecapNarrative.cachedNotificationBody(year: year) ?? L10n.string("premium.recap.notification.body")
    }

    private static func schedule(year: Int, fireDate: Date, calendar: Calendar, body: String) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional else { return }
            let content = makeContent(year: year, body: body, inboxRecorded: false)
            var components = calendar.dateComponents([.year, .month, .day], from: fireDate)
            components.hour = 9
            components.minute = 0
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(
                identifier: notificationIdentifier(year: year),
                content: content,
                trigger: trigger
            )
            UNUserNotificationCenter.current().add(request)
        }
    }

    @MainActor
    private static func deliverCatchUp(year: Int) {
        UserDefaults.standard.set(true, forKey: RecapNotificationPolicy.notifiedKey(for: year))
        let title = L10n.recapNotificationTitle(year)
        let body = notificationBody(year: year)
        AppNotificationStore.shared.record(
            kind: .yearRecapReady,
            title: title,
            body: body,
            action: TripNotificationService.openRecapAction,
            target: String(year)
        )
        let content = makeContent(year: year, body: body, inboxRecorded: true)
        let request = UNNotificationRequest(
            identifier: notificationIdentifier(year: year),
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private static func makeContent(year: Int, body: String, inboxRecorded: Bool) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = L10n.recapNotificationTitle(year)
        content.body = body
        content.sound = .default
        content.apply(.recap)
        var userInfo: [String: Any] = [
            TripNotificationService.actionUserInfoKey: TripNotificationService.openRecapAction,
            yearUserInfoKey: String(year),
        ]
        if inboxRecorded {
            userInfo["milehound.inboxRecorded"] = true
        }
        content.userInfo = userInfo
        return content
    }
}

private struct RecapEnqueuePlan: Sendable {
    let year: Int
    let seen: Bool
    let notified: Bool
    let hasData: Bool
}
