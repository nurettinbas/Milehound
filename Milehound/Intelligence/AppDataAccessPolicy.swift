import UIKit

/// Whether trips, places, expenses, or answers may leave the app (Siri, Spotlight, Shortcuts, model).
/// With App Lock on, a background launch starts with `isUnlocked == true` before any prompt,
/// so the app must also be active in the foreground.
@MainActor
enum AppDataAccessPolicy {
    static var mayRevealPrivateData: Bool {
        guard AppSettings.shared.appLockEnabled else { return true }
        return UIApplication.shared.applicationState == .active && AppServices.runtime.appLockService.isUnlocked
    }

    /// Spotlight keeps trips and places out of the index while App Lock is on.
    static var mayIndexPrivateEntities: Bool {
        !AppSettings.shared.appLockEnabled
    }
}
