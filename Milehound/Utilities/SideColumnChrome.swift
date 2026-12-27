import SwiftUI
import UIKit

enum SideColumnChromeID {
    static let notifications = "trips.notifications"
    static let merge = "trips.merge"
    static let newJournal = "trips.journal.new"
}

/// Where the bell and the Trips trailing action draw.
/// Toolbar and the side column read this together, so a rotation cannot show both.
enum SideColumnChromePlacement: Equatable {
    case toolbar
    /// Rotation or a missing platter. The toolbar keeps the buttons until the next platter.
    case pending
    /// `stackFrame` is in window coordinates. `below` is true when the camera
    /// would have covered the stack above the platter.
    case sideColumn(stackFrame: CGRect, below: Bool)

    var showsToolbarChrome: Bool {
        if case .toolbar = self { return true }
        return false
    }
}

struct SideColumnChromeMetrics: Equatable {
    var windowSize: CGSize
    var safeInsets: UIEdgeInsets
    var tabBarFrame: CGRect?
    var layoutDirection: LayoutDirection
    var buttonCount: Int
    var isTransitioning: Bool
    /// Bottom of the clock and Wi-Fi cluster, in window coordinates.
    /// Nil when `statusBarManager` did not report a frame.
    var statusClusterMaxY: CGFloat?
}

/// Pure placement for the side-column bell and merge (or new-travel) stack.
enum SideColumnChromeResolver {
    /// Clock and Wi-Fi bottom when the status bar is only a collapsed strip.
    /// Landscape keeps the stack inside the column inset. Portrait top-aligns it,
    /// then the Wi-Fi hangs one status row below. The glyph's dots extend past
    /// that edge, so the capsule starts clear of them.
    static func collapsedStatusBottom(columnInset: CGFloat, portrait: Bool) -> CGFloat {
        let statusRow: CGFloat = 54
        let glyphOverhang: CGFloat = 12
        let cluster = portrait ? columnInset + statusRow : columnInset
        return cluster + glyphOverhang
    }

    /// Bottom of the clock and Wi-Fi cluster. Nil when the status bar frame was not measured.
    /// The safe top is included only as the other measured edge, never as a guess.
    static func measuredStatusClusterMaxY(statusBarMaxY: CGFloat?, safeTop: CGFloat) -> CGFloat? {
        guard let statusBarMaxY, statusBarMaxY > 1 else { return nil }
        let bottom = max(statusBarMaxY, safeTop)
        return bottom > 1 ? bottom : nil
    }

    static func resolve(_ metrics: SideColumnChromeMetrics) -> SideColumnChromePlacement {
        if metrics.isTransitioning { return .pending }
        guard let bar = metrics.tabBarFrame, bar.width > 1, bar.height > 1 else { return .pending }
        if isSideTabBar(bar) {
            return resolveBesideSideTab(metrics, bar: bar)
        }
        return .toolbar
    }

    /// Side tab: the capsule shares that column's midX.
    private static func resolveBesideSideTab(
        _ metrics: SideColumnChromeMetrics,
        bar: CGRect
    ) -> SideColumnChromePlacement {
        // The platter frame is already in window coordinates. RTL does not mirror it.
        _ = metrics.layoutDirection
        guard metrics.buttonCount > 0 else {
            return .sideColumn(stackFrame: .zero, below: false)
        }
        guard let statusBottom = metrics.statusClusterMaxY, statusBottom >= 0 else { return .toolbar }
        let x = bar.midX - GlassTokens.toolbarControlCircleSide / 2
        // No clock on the cover. The punch hole occupies the top of this column,
        // and the system already drops the icon pill below it. Sit on that pill.
        let frame = statusBottom <= 1
            ? frameAboveIcons(metrics: metrics, x: x, bar: bar)
            : stackFrame(metrics: metrics, x: x, statusBottom: statusBottom)
        return accept(frame, metrics: metrics, bar: bar)
    }

    /// The pair rests one gap above the icon pill.
    private static func frameAboveIcons(metrics: SideColumnChromeMetrics, x: CGFloat, bar: CGRect) -> CGRect {
        let side = GlassTokens.toolbarControlCircleSide
        let height = side * CGFloat(metrics.buttonCount)
        return CGRect(
            x: x,
            y: bar.minY - GlassTokens.sideColumnChromeGap - height,
            width: side,
            height: height
        )
    }

    private static func stackFrame(metrics: SideColumnChromeMetrics, x: CGFloat, statusBottom: CGFloat) -> CGRect {
        let side = GlassTokens.toolbarControlCircleSide
        return CGRect(
            x: x,
            y: statusBottom + GlassTokens.sideColumnChromeGap,
            width: side,
            height: side * CGFloat(metrics.buttonCount)
        )
    }

    private static func accept(
        _ frame: CGRect,
        metrics: SideColumnChromeMetrics,
        bar: CGRect
    ) -> SideColumnChromePlacement {
        let gap = GlassTokens.sideColumnChromeGap
        let camera = cameraRegion(windowSize: metrics.windowSize, safeInsets: metrics.safeInsets, column: bar)
        let clearsTab = frame.maxY + gap <= bar.minY + 0.5 && !frame.intersects(bar)
        if clearsTab, fits(frame, in: metrics.windowSize, avoiding: camera) {
            return .sideColumn(stackFrame: frame, below: false)
        }
        return .toolbar
    }

    /// Sensor band at the top of the column. The landscape side inset is the tab
    /// column itself, so it is not a camera and must not push the pair back to the toolbar.
    static func cameraRegion(windowSize: CGSize, safeInsets: UIEdgeInsets, column: CGRect) -> CGRect {
        guard windowSize.width > 1, windowSize.height > 1, column.width > 1 else { return .zero }
        let top = safeInsets.top
        guard top > 20 else { return .zero }
        let onLeft = column.midX < windowSize.width * 0.5
        let x = onLeft ? 0 : windowSize.width - top
        return CGRect(x: x, y: 0, width: top, height: top)
    }

    static func isSideTabBar(_ frame: CGRect) -> Bool {
        frame.width >= 44 && frame.height > 80 && frame.height > frame.width * 1.4
    }

    private static func fits(_ frame: CGRect, in window: CGSize, avoiding camera: CGRect) -> Bool {
        frame.minY >= 0
            && frame.maxY <= window.height
            && frame.minX >= 0
            && frame.maxX <= window.width
            && !frame.intersects(camera)
    }
}

/// One measurement of the tab platter. Toolbar items and the side-column overlay both read it.
@MainActor
@Observable
final class SideColumnChromeState {
    static let shared = SideColumnChromeState()

    private(set) var isTransitioning = false
    /// False while a cover hides the tab root. The overlay is off, so the toolbar keeps the pair.
    private(set) var rootClear = true
    /// Pushed Settings pages on the Duo side column. Back sits under the bell instead of beside it.
    private(set) var showsSettingsDetailBack = false
    private var settingsDetailBackAction: (@MainActor () -> Void)?
    /// The page that owns the back. A push can show the next page before the old one disappears.
    private var settingsDetailBackOwner: UUID?
    /// Back was tapped and the page is sliding away. The root probe can still read "covered"
    /// for a frame, so the capsule stays up until the root reads clear.
    private var poppingSettingsDetailOwner: UUID?

    /// Detail pages on screen whose back lives in the bar (a pane root, or a pushed page
    /// whose back cannot fit under the bell). The capsule would cover that back.
    private var visibleDetailOwners: Set<UUID> = []
    private(set) var detailPageVisible = false
    /// What the window overlay actually draws. The toolbar copy of the bell follows this,
    /// so the bell is in exactly one place: never both, never neither.
    private(set) var drawsStatusCapsule = false
    /// Trip detail draws the bell in its own trailing capsule. A turn can put the Trips
    /// root toolbar back on the bar, and that second bell stayed beside the capsule.
    private(set) var tripDetailOwnsBell = false
    /// Trip or Travel map is on screen. The wide header wash is cleared only then,
    /// so the Trips list keeps the glass behind Start, merge, and the bell.
    private(set) var mapDetailBareHeader = false
    private var mapDetailBareHeaderCount = 0

    func setTripDetailOwnsBell(_ owns: Bool) {
        guard tripDetailOwnsBell != owns else { return }
        tripDetailOwnsBell = owns
    }

    func setMapDetailBareHeader(_ visible: Bool) {
        mapDetailBareHeaderCount += visible ? 1 : -1
        if mapDetailBareHeaderCount < 0 { mapDetailBareHeaderCount = 0 }
        let on = mapDetailBareHeaderCount > 0
        guard mapDetailBareHeader != on else { return }
        mapDetailBareHeader = on
        if on {
            // The bar hider may have finished its passes before this page claimed the flag.
            DispatchQueue.main.async {
                MapHeaderPlateClear.applyToKeyWindow()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                MapHeaderPlateClear.applyToKeyWindow()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                MapHeaderPlateClear.applyToKeyWindow()
            }
        } else {
            MapHeaderPlateClear.restore()
        }
    }

    func setDetailVisible(_ visible: Bool, owner: UUID) {
        if visible {
            visibleDetailOwners.insert(owner)
        } else {
            visibleDetailOwners.remove(owner)
        }
        let any = !visibleDetailOwners.isEmpty
        if detailPageVisible != any { detailPageVisible = any }
    }

    func setDrawsStatusCapsule(_ draws: Bool) {
        guard drawsStatusCapsule != draws else { return }
        drawsStatusCapsule = draws
    }

    /// Window frame of the capsule the overlay draws, nil when it is off. The column-cover
    /// walk skips it: counting the capsule's own glass circles as clock/Wi-Fi pushed the
    /// stack below itself, the capsule no longer fit, and the cached value kept it off.
    private(set) var drawnCapsuleFrame: CGRect?

    func setDrawnCapsuleFrame(_ frame: CGRect?) {
        guard drawnCapsuleFrame != frame else { return }
        drawnCapsuleFrame = frame
    }

    /// The window overlay keeps the capsule while a Settings page owns the back or is popping.
    var holdsSideColumnCapsule: Bool {
        showsSettingsDetailBack || poppingSettingsDetailOwner != nil
    }
    private(set) var windowSize: CGSize = .zero
    private(set) var safeInsets: UIEdgeInsets = .zero
    private(set) var tabBarFrame: CGRect?
    /// Visible glass pill of a side tab. Nil for a bottom tab or before it is found.
    private(set) var sidePillFrame: CGRect?
    private(set) var layoutDirection: LayoutDirection = .leftToRight
    private(set) var statusClusterMaxY: CGFloat?

    func beginTransition() {
        isTransitioning = true
    }

    func endTransition() {
        isTransitioning = false
    }

    func setRootClear(_ clear: Bool) {
        if clear, poppingSettingsDetailOwner != nil { poppingSettingsDetailOwner = nil }
        guard rootClear != clear else { return }
        rootClear = clear
    }

    func claimSettingsDetailBack(owner: UUID, _ action: @escaping @MainActor () -> Void) {
        settingsDetailBackOwner = owner
        settingsDetailBackAction = action
        if poppingSettingsDetailOwner != nil { poppingSettingsDetailOwner = nil }
        if !showsSettingsDetailBack { showsSettingsDetailBack = true }
    }

    func releaseSettingsDetailBack(owner: UUID) {
        if poppingSettingsDetailOwner == owner, rootClear { poppingSettingsDetailOwner = nil }
        guard settingsDetailBackOwner == owner else { return }
        settingsDetailBackOwner = nil
        settingsDetailBackAction = nil
        showsSettingsDetailBack = false
    }

    func performSettingsDetailBack() {
        settingsDetailBackAction?()
    }

    /// The back leaves the capsule on the tap, while the page slides. Waiting for
    /// `onDisappear` left a tall capsule on the root that snapped shut after the pop.
    func beginSettingsDetailPop(owner: UUID) {
        guard settingsDetailBackOwner == owner else { return }
        poppingSettingsDetailOwner = owner
        settingsDetailBackOwner = nil
        settingsDetailBackAction = nil
        showsSettingsDetailBack = false
    }

    func update(
        windowSize: CGSize,
        safeInsets: UIEdgeInsets,
        tabBarFrame: CGRect?,
        sidePillFrame: CGRect? = nil,
        layoutDirection: LayoutDirection,
        statusClusterMaxY: CGFloat?
    ) {
        if self.windowSize != windowSize { self.windowSize = windowSize }
        if self.safeInsets != safeInsets { self.safeInsets = safeInsets }
        if !sameFrame(self.tabBarFrame, tabBarFrame) { self.tabBarFrame = tabBarFrame }
        if !sameFrame(self.sidePillFrame, sidePillFrame) { self.sidePillFrame = sidePillFrame }
        if self.layoutDirection != layoutDirection { self.layoutDirection = layoutDirection }
        if self.statusClusterMaxY != statusClusterMaxY { self.statusClusterMaxY = statusClusterMaxY }
    }

    private func sameFrame(_ lhs: CGRect?, _ rhs: CGRect?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (lhs?, rhs?):
            return abs(lhs.minX - rhs.minX) < 0.5
                && abs(lhs.minY - rhs.minY) < 0.5
                && abs(lhs.width - rhs.width) < 0.5
                && abs(lhs.height - rhs.height) < 0.5
        default:
            return false
        }
    }

    func placement(buttonCount: Int) -> SideColumnChromePlacement {
        SideColumnChromeResolver.resolve(
            SideColumnChromeMetrics(
                windowSize: windowSize,
                safeInsets: safeInsets,
                tabBarFrame: tabBarFrame,
                layoutDirection: layoutDirection,
                buttonCount: buttonCount,
                isTransitioning: isTransitioning,
                statusClusterMaxY: statusClusterMaxY
            )
        )
    }

    /// How many hits the Trips capsule reserves. The landscape book stacks bell, plus, and merge.
    func duoCapsuleButtonCount(tripsTab: Bool, splitPair: Bool, singleTrailing: Bool) -> Int {
        guard tripsTab else { return 1 }
        if splitPair { return 3 }
        return singleTrailing ? 2 : 1
    }

    /// Duo only, and only while the tab bar is a vertical column. The stack shares
    /// that column, above the icons. A bottom tab keeps the horizontal toolbar pair.
    /// iPad stays in the toolbar. The full stack has to fit, so the bell does not
    /// jump to a spot the Trips actions cannot stand.
    func uprightDuoCapsuleFrame(buttonCount: Int, layout: MilehoundLayoutSnapshot) -> CGRect? {
        guard layout.layoutClass != .pad else { return nil }
        guard buttonCount > 0 else { return nil }
        let required = (layout.layoutClass == .duoOpen && layout.isLandscape) ? 3 : 2
        guard case .sideColumn = placement(buttonCount: max(buttonCount, required)) else { return nil }
        guard case .sideColumn(let frame, _) = placement(buttonCount: buttonCount) else { return nil }
        guard frame.width > 1, frame.height > 1 else { return nil }
        return frame
    }

    /// Pending keeps the toolbar copy. Hiding both is how the buttons vanished.
    var showsToolbarChrome: Bool {
        switch placement(buttonCount: 1) {
        case .toolbar, .pending:
            return true
        case .sideColumn:
            return false
        }
    }
}

extension SideColumnChromeState {
    /// Bell plus back fit in the side column. A page that hides its bar back must check
    /// the pair, or a short column drops the capsule and leaves no back at all.
    func parksDetailBack(layout: MilehoundLayoutSnapshot) -> Bool {
        uprightDuoCapsuleFrame(buttonCount: 2, layout: layout) != nil
    }
}

/// A pushed page on a side tab column (open Duo, closed cover). iOS parks the bar's back
/// control where the side-column bell draws, so the two overlapped. The back moves into
/// the capsule under the bell. `onBack` gets the pop and decides when to run it, e.g. after
/// confirming unsaved edits.
private struct SideColumnDetailBack: ViewModifier {
    /// The page hides the bar back for its own reason too. One modifier owns the flag.
    var hidesBarBack: Bool
    /// Off for a page that is not actually pushed (a pane root with its host's back).
    /// A flag, not a conditional modifier, so flipping it never rebuilds the page.
    var enabled: Bool = true
    var onBack: (@MainActor (_ pop: @escaping @MainActor () -> Void) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.milehoundLayout) private var layout
    @Bindable private var chrome = SideColumnChromeState.shared
    @State private var owner = UUID()
    @State private var isVisible = false

    private var parksBackUnderBell: Bool {
        enabled && isVisible && chrome.parksDetailBack(layout: layout)
    }

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(parksBackUnderBell || hidesBarBack)
            .onAppear {
                isVisible = true
                sync()
            }
            .onDisappear {
                isVisible = false
                sync()
            }
            .onChange(of: parksBackUnderBell) { _, _ in sync() }
            .onChange(of: enabled) { _, _ in sync() }
    }

    private func sync() {
        chrome.setDetailVisible(enabled && isVisible, owner: owner)
        if parksBackUnderBell {
            let onBack = onBack
            let dismiss = dismiss
            let chrome = chrome
            let owner = owner
            let pop: @MainActor () -> Void = {
                chrome.beginSettingsDetailPop(owner: owner)
                dismiss()
            }
            chrome.claimSettingsDetailBack(owner: owner) {
                if let onBack { onBack(pop) } else { pop() }
            }
        } else {
            chrome.releaseSettingsDetailBack(owner: owner)
        }
    }
}

/// Back for a pushed map detail (trip, travel): the glass circle, except where a side tab
/// column owns the back (the capsule, or the leading column's system chevron). At the root
/// of a standalone pane the host draws the chevron, so adding the circle there would show
/// a second, dead back button.
///
/// `isPushed` settles only after the push, so it must never change the view's structure:
/// rebuilding the content would remove `NavigationDismissProbe` from its parent, which
/// reads as a pop and ends the trip session. Only leaf values follow it here.
private struct MapDetailGlassBack: ViewModifier {
    let isPushed: Bool
    let identifier: String
    let action: () -> Void

    @Environment(\.milehoundLayout) private var layout
    @Bindable private var chrome = SideColumnChromeState.shared

    /// A bottom tab bar (phone, wide landscape phone, iPad) keeps the system back: hiding
    /// it turns off Apple's edge swipe-back on Trip and Travel detail.
    /// Trailing side tab column whose capsule cannot hold Back (landscape book, a turn).
    /// iOS parks the system back beside that column, and next to Share, map and bell it
    /// falls into the "…" overflow. A leading glass back stays visible instead.
    /// A leading column is the opposite: iOS parks the leading item in it, where the
    /// system back draws as a chevron but a custom item becomes "…". It keeps the system back.
    private var drawsLeadingBack: Bool {
        guard isPushed, let bar = chrome.tabBarFrame else { return false }
        guard SideColumnChromeResolver.isSideTabBar(bar) else { return false }
        let window = chrome.windowSize
        guard window.width > 1 else { return false }
        let columnOnTrailingEdge = bar.midX > window.width / 2
        return columnOnTrailingEdge && !chrome.parksDetailBack(layout: layout)
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // On a side tab column (open Duo, closed cover) iOS parks the bar's back
            // under the bell capsule; this moves it into the capsule instead.
            content
                .sideColumnDetailBack(hidesBarBack: drawsLeadingBack, enabled: isPushed)
                .background {
                    if drawsLeadingBack {
                        // Hiding the system back turns the edge swipe off on iOS 26.
                        NavigationInteractivePopEnabler(restoresEdgePopWithHiddenBack: true)
                    }
                }
                .toolbar {
                    if drawsLeadingBack {
                        ToolbarItem(placement: .topBarLeading) {
                            GlassToolbarBackButton(action: action)
                                .accessibilityIdentifier(identifier)
                        }
                        .hideSharedToolbarBackgroundIfAvailable()
                    }
                }
        } else {
            content
                .navigationBarBackButtonHidden(isPushed)
                .background {
                    if isPushed {
                        NavigationInteractivePopEnabler()
                    }
                }
                .toolbar {
                    if isPushed {
                        ToolbarItem(placement: .topBarLeading) {
                            GlassToolbarBackButton(action: action)
                                .accessibilityIdentifier(identifier)
                        }
                        .hideSharedToolbarBackgroundIfAvailable()
                    }
                }
        }
    }
}

extension View {
    func mapDetailGlassBack(
        isPushed: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        modifier(MapDetailGlassBack(isPushed: isPushed, identifier: identifier, action: action))
    }

    /// Every pushed page under a tab uses this, or the side-column bell covers its back.
    func sideColumnDetailBack(
        hidesBarBack: Bool = false,
        enabled: Bool = true,
        onBack: (@MainActor (_ pop: @escaping @MainActor () -> Void) -> Void)? = nil
    ) -> some View {
        modifier(SideColumnDetailBack(hidesBarBack: hidesBarBack, enabled: enabled, onBack: onBack))
    }
}
