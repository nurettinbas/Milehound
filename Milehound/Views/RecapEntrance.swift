import SwiftUI

// MARK: - Card entrance

/// Cards that already came in during this visit to the tab. A lazy stack rebuilds cards while
/// scrolling, and a rebuilt card must not play its entrance again.
@MainActor
final class RecapEntranceMemory {
    fileprivate var arrived = Set<String>()
}

enum RecapEntranceStyle {
    /// First visit this launch: rise out of a blur, one after another.
    case full
    /// Coming back to the tab: a short lift.
    case quick
    /// Reduce Motion, VoiceOver, and UI tests.
    case none

    var animation: Animation {
        self == .full ? .spring(response: 0.62, dampingFraction: 0.82) : .spring(response: 0.36, dampingFraction: 0.9)
    }

    var lift: CGFloat { self == .full ? 36 : 12 }
    var scale: CGFloat { self == .full ? 0.93 : 0.985 }
    var blur: CGFloat { self == .full ? 10 : 0 }
    var stepMilliseconds: Int { self == .full ? 90 : 35 }
}

/// Where a card comes from, in multiples of the style's lift, so the quick entrance keeps the
/// card's direction at a smaller size.
struct CardEntranceMotion {
    var x: CGFloat
    var y: CGFloat
    /// Extra shrink on top of the style's own scale. Full entrance only.
    var extraScale: CGFloat = 0
    var anchor: UnitPoint = .top

    static let rise = CardEntranceMotion(x: 0, y: 1)
}

private struct RecapCardHasArrivedKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False until the card is on screen and its entrance has begun. Inner reveals wait for it.
    var recapCardHasArrived: Bool {
        get { self[RecapCardHasArrivedKey.self] }
        set { self[RecapCardHasArrivedKey.self] = newValue }
    }
}

/// Entrance of one Recap card: fade, lift, scale, and a blur that clears. It starts when the tab's
/// sequence has reached the card **and** the card is on screen, so a card below the fold comes in
/// as it is scrolled to. Render-only effects: layout and the expand anchors are final from frame one.
struct RecapCardEntrance: ViewModifier {
    let id: String
    var isReached: Bool
    var style: RecapEntranceStyle
    let memory: RecapEntranceMemory
    var motion: CardEntranceMotion = .rise

    @State private var isOnScreen = false
    @State private var hasArrived = false

    /// Skeleton → card.
    static let swap = Animation.easeOut(duration: 0.3)

    func body(content: Content) -> some View {
        let arrived = style == .none || hasArrived || memory.arrived.contains(id)
        let restScale = style.scale - (style == .full ? motion.extraScale : 0)
        content
            .environment(\.recapCardHasArrived, arrived && (style == .none || isOnScreen))
            .animation(style.animation) { view in
                view
                    .opacity(arrived ? 1 : 0)
                    .blur(radius: arrived ? 0 : style.blur)
                    .scaleEffect(arrived ? 1 : restScale, anchor: motion.anchor)
                    .offset(
                        x: arrived ? 0 : motion.x * style.lift,
                        y: arrived ? 0 : motion.y * style.lift
                    )
            }
            .onGeometryChange(for: Bool.self) { proxy in
                guard let visible = proxy.bounds(of: .scrollView) else { return true }
                return visible.maxY > min(120, proxy.size.height * 0.4)
            } action: { onScreen in
                if onScreen { isOnScreen = true }
                arriveIfReady()
            }
            .onChange(of: isReached) { _, _ in arriveIfReady() }
    }

    private func arriveIfReady() {
        guard isReached, isOnScreen, !hasArrived else { return }
        memory.arrived.insert(id)
        hasArrived = true
    }
}

// MARK: - Inner reveal

/// Plays a card's 0 → 1 artwork sweep once per launch, only after the card has arrived.
/// Until then `progress` rests at 0, so numbers never finish counting on a card nobody sees yet.
private struct RecapRevealModifier: ViewModifier {
    let id: String
    let isEnabled: Bool
    var delay: Double
    var animation: Animation
    @Binding var progress: CGFloat

    @Environment(\.recapCardHasArrived) private var hasArrived
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Trigger: Equatable {
        var id: String
        var isEnabled: Bool
        var hasArrived: Bool
    }

    func body(content: Content) -> some View {
        content
            .onAppear(perform: update)
            .onChange(of: Trigger(id: id, isEnabled: isEnabled, hasArrived: hasArrived)) { _, _ in update() }
    }

    private func update() {
        guard isEnabled else { return }
        guard RecapInsightReveal.isPending(id, reduceMotion: reduceMotion) else {
            if progress == 0 { progress = 1 }
            return
        }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { progress = 0 }
        guard hasArrived, RecapInsightReveal.claim(id, reduceMotion: reduceMotion) else { return }
        Task { @MainActor in
            // One frame at 0, or SwiftUI merges both writes and nothing animates.
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(animation.delay(delay)) { progress = 1 }
        }
    }
}

extension View {
    func recapReveal(
        _ id: String,
        isEnabled: Bool,
        delay: Double = 0.12,
        animation: Animation = RecapInsightReveal.sweep,
        progress: Binding<CGFloat>
    ) -> some View {
        modifier(RecapRevealModifier(id: id, isEnabled: isEnabled, delay: delay, animation: animation, progress: progress))
    }
}
