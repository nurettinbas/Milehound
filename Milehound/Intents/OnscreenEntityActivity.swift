import AppIntents
import SwiftUI

extension View {
    /// Tells Siri and Apple Intelligence which trip is on screen ("share this", "what is this trip").
    /// Skipped while App Lock hides data so a locked screen never advertises a trip.
    func tripOnscreenActivity(tripID: UUID, title: String) -> some View {
        userActivity(OnscreenEntityActivity.viewTripType, isActive: AppDataAccessPolicy.mayRevealPrivateData) { activity in
            activity.title = title
            activity.isEligibleForSearch = false
            activity.isEligibleForPrediction = false
            if #available(iOS 18.2, *) {
                activity.appEntityIdentifier = EntityIdentifier(for: TripEntity.self, identifier: tripID)
            }
        }
    }
}

enum OnscreenEntityActivity {
    static let viewTripType = "com.milehound.app.viewTrip"
}
