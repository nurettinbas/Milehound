import UserNotifications

/// One place for interruption level, relevance and grouping, so the notification summary
/// ranks Milehound alerts consistently. No `.timeSensitive`: that needs an entitlement.
enum NotificationRelevance {
    /// Trip started / saved banners.
    case tripActivity
    /// A trip that needs the user (stale or orphaned recording).
    case tripAttention
    /// Service, inspection and fuel reminders.
    case vehicleCare
    /// Year recap teaser.
    case recap
    /// Monday summary of the week before.
    case weeklyDigest

    var interruptionLevel: UNNotificationInterruptionLevel {
        switch self {
        case .tripActivity, .tripAttention, .vehicleCare: return .active
        case .recap, .weeklyDigest: return .passive
        }
    }

    var score: Double {
        switch self {
        case .tripAttention: return 0.8
        case .vehicleCare: return 0.7
        case .tripActivity: return 0.6
        case .recap: return 0.5
        case .weeklyDigest: return 0.4
        }
    }

    var threadIdentifier: String {
        switch self {
        case .tripActivity, .tripAttention: return "milehound.trip"
        case .vehicleCare: return "milehound.care"
        case .recap: return "milehound.recap"
        case .weeklyDigest: return "milehound.weekly"
        }
    }
}

extension UNMutableNotificationContent {
    func apply(_ relevance: NotificationRelevance) {
        interruptionLevel = relevance.interruptionLevel
        relevanceScore = relevance.score
        threadIdentifier = relevance.threadIdentifier
    }
}
