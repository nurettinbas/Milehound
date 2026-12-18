import SwiftUI

extension View {
    /// Numbers, plates, and codes: Writing Tools must not rewrite them.
    @ViewBuilder
    func writingToolsDisabledIfAvailable() -> some View {
        if #available(iOS 18.0, *) {
            writingToolsBehavior(.disabled)
        } else {
            self
        }
    }

    /// Free-text notes: full inline Writing Tools on devices with Apple Intelligence.
    @ViewBuilder
    func writingToolsCompleteIfAvailable() -> some View {
        if #available(iOS 18.0, *) {
            writingToolsBehavior(.complete)
        } else {
            self
        }
    }
}
