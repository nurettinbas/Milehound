import SwiftUI

/// Settings → Privacy: on-device Apple Intelligence switch with a status line.
struct IntelligenceSettingsRow: View {
    @Bindable var settings: AppSettings
    @State private var gate = IntelligenceGate.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L10n.string("settings.intelligence.toggle"), isOn: $settings.intelligenceSuggestionsEnabled)
                .glassToggleStyle()
                .accessibilityIdentifier("settings.intelligence")
            Text(footnote)
                .font(.footnote)
                .glassSecondaryInk()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.intelligence.status")
        }
        .onAppear { gate.refresh() }
    }

    private var footnote: String {
        switch gate.status {
        case .available: L10n.string("settings.intelligence.footer.available")
        case .unsupportedOS, .deviceNotEligible: L10n.string("settings.intelligence.footer.unsupported")
        case .notEnabled: L10n.string("settings.intelligence.footer.not_enabled")
        case .modelNotReady: L10n.string("settings.intelligence.footer.not_ready")
        case .unsupportedLanguage: L10n.string("settings.intelligence.footer.language")
        }
    }
}
