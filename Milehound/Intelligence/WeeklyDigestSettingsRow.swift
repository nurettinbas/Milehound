import SwiftData
import SwiftUI

/// Settings → Privacy: Monday 09:00 summary of the week before. Off by default.
struct WeeklyDigestSettingsRow: View {
    @Bindable var settings: AppSettings
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L10n.string("settings.weekly_digest.toggle"), isOn: $settings.weeklyDigestNotificationEnabled)
                .glassToggleStyle()
                .accessibilityIdentifier("settings.weeklyDigest")
            Text(L10n.string("settings.weekly_digest.footer"))
                .font(.footnote)
                .glassSecondaryInk()
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: settings.weeklyDigestNotificationEnabled) { _, isOn in
            guard !UITestSupport.isEnabled else { return }
            if isOn {
                TripNotificationService.requestAuthorizationIfNeeded()
                WeeklyDigestNotificationScheduler.reschedule(in: modelContext)
            } else {
                WeeklyDigestNotificationScheduler.cancel()
            }
        }
    }
}
