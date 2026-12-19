import SwiftUI

/// One generated sentence under the Stats summary explaining a clear distance change.
/// Built from the finished snapshot after it loads; hidden when the model is off or the guard rejects it.
struct StatsWhyLineView: View {
    let input: StatsWhyInput

    @State private var sentence: String?

    var body: some View {
        Group {
            if let sentence {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sentence)
                        .font(.footnote)
                        .glassPrimaryInk()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("stats.why")
                    GlassIntelligenceAttribution()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .padding(.top, 8)
                .transition(.opacity)
            }
        }
        .task(id: input, priority: .utility) {
            sentence = nil
            guard let facts = IntelligenceFactsBuilder.statsWhy(input) else { return }
            sentence = await IntelligenceService.shared.text(for: .statsWhy, facts: facts)
        }
    }
}
