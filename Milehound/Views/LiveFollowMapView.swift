import CoreLocation
import MapKit
import SwiftData
import SwiftUI
import UIKit

/// Optional full-screen live follow while a trip is recording.
///
/// Presented from the trips list; does not own recording lifecycle. Open fades the map in
/// while the road vehicle mark flies into the nav puck. Close expands the HUD then rises.
struct LiveFollowMapView: View {
    var vehiclePhoto: UIImage?
    var vehicleSystemImage: String = "car.fill"
    /// Card + road-vehicle frames for close morph / open hero flight.
    var cardAnchor: RecordingCardAnchor
    /// Split / fold pane. The map fills that pane; the HUD stays inside it.
    var fillsPane: Bool = false
    /// Upright fold only. The Apple Maps mark sits in the pane's bottom corner, on the hinge.
    var pinsAttributionToBottomCorner: Bool = false
    /// False while another tab is selected. The trips page stays mounted.
    var isSceneVisible: Bool = true
    var onClose: () -> Void
    var onStop: (RecordingCardAnchor) -> Void

    @Environment(TripRecordingService.self) private var recordingService
    @Environment(LocationService.self) private var locationService
    @Environment(NetworkMonitor.self) private var networkMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette
    @Environment(\.milehoundLayout) private var layout
    @Environment(\.foldPaneHeaderBottom) private var foldHeaderBottom
    @Environment(\.layoutDirection) private var layoutDirection
    @Bindable private var settings = AppSettings.shared

    @State private var session = LiveFollowSession()
    @State private var isFollowing = true
    @State private var mapClarity: Double = 0
    @State private var chromeReveal: Double = 0
    /// 0 = road vehicle at list card; 1 = nav puck on the map.
    @State private var heroFlight: CGFloat = 0
    @State private var heroOpacity: Double = 1
    /// Keeps the SwiftUI hero mounted during the open handoff crossfade.
    @State private var showHeroOverlay = true
    @State private var puckRevealed = false
    /// MapKit puck alpha — crossfades with `heroOpacity` at handoff.
    @State private var puckAlpha: CGFloat = 1
    @State private var puckFadeToken = 0
    /// Map-projected puck circle center (overlay-local). Locked once before the open flight.
    @State private var projectedHeroDest: CGPoint?
    @State private var lockProjectedHeroDest = false
    @State private var mapMounted = false
    @State private var isClosing = false
    /// After open handoff finishes — MapKit puck pulse / chrome settle. Follow camera
    /// already runs during the hero flight so the landing cannot drift at speed.
    @State private var openSettled = false
    @State private var hudAnchorBox = RecordingCardAnchorBox()
    /// HUD and route card on screen, for the card's height budget and the turn moment's free square.
    @State private var hudFrameGlobal: CGRect = .zero
    @State private var routeCardFrameGlobal: CGRect = .zero
    @State private var displayLink = DisplayLinkClock()
    @State private var pausePinCoordinates: [CLLocationCoordinate2D] = []
    @State private var wasPaused = false
    @State private var idleLockHeld = false
    /// Local 2D/3D mirror — avoids rebuilding the MapKit host on every settings write.
    @State private var uses3DLocal = true
    /// Bumped to ask MapKit to fit start + traveled path + puck (north-up 2D).
    @State private var overviewRequestToken = 0
    @State private var recenterRequestToken = 0
    /// First recorded breadcrumb — kept for the cover's lifetime so the start flag
    /// cannot vanish if the live array is briefly empty.
    @State private var latchedStartCoordinate: CLLocationCoordinate2D?
    @State private var showsDestinationSheet = false
    @State private var routeCardCollapsed = false
    @Namespace private var destinationZoom
    @Environment(\.modelContext) private var modelContext

    private var uses3D: Bool { uses3DLocal }

    private var isPaused: Bool {
        recordingService.state == .paused
    }

    private var tipCoordinate: CLLocationCoordinate2D? {
        session.vehicleCoordinate
            ?? locationService.lastLocation?.coordinate
            ?? recordingService.liveBreadcrumbCoordinates.last
    }

    private var startPinCoordinate: CLLocationCoordinate2D? {
        // Read the fallback only when needed — touching `lastLocation` here would
        // subscribe the whole body to every GPS fix.
        if let latched = latchedStartCoordinate { return latched }
        return LiveFollowMapPinBuilder.resolvedStartCoordinate(
            latched: nil,
            breadcrumbStart: recordingService.liveBreadcrumbCoordinates.first,
            fallback: locationService.lastLocation?.coordinate
        )
    }

    private var tripStopCoordinates: [CLLocationCoordinate2D] {
        recordingService.liveStopCoordinates
    }

    private var mapPins: [LiveFollowMapPin] {
        LiveFollowMapPinBuilder.pins(
            startCoordinate: startPinCoordinate,
            pauseCoordinates: pausePinCoordinates,
            tripStopCoordinates: tripStopCoordinates,
            destinationCoordinate: recordingService.plannedRoute.destination?.coordinate
        )
    }

    /// Hero overlay while flying / crossfading onto the map puck.
    private var showHeroFlight: Bool {
        showHeroOverlay
    }

    /// `GeometryReader` under `.ignoresSafeArea()` reports zero insets — read the key window instead.
    private var windowSafeInsets: UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let inset = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.safeAreaInsets {
            return inset
        }
        return scenes.flatMap(\.windows).first?.safeAreaInsets ?? UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    }

    var body: some View {
        GeometryReader { geo in
            let safe = windowSafeInsets
            let topInset = max(geo.safeAreaInsets.top, safe.top)
            let bottomInset = max(geo.safeAreaInsets.bottom, safe.bottom)
            let containerGlobal = geo.frame(in: .global)
            let sourceGlobal = LiveFollowPresentation.sourceRect(
                from: cardAnchor,
                fallbackContainer: containerGlobal
            )
            let origin = containerGlobal.origin
            let heroSourceGlobal = LiveFollowPresentation.heroSourceRect(
                from: cardAnchor,
                cardFallback: sourceGlobal
            )
            let heroSourceLocal = heroSourceGlobal.offsetBy(dx: -origin.x, dy: -origin.y)
            let heroDest = projectedHeroDest
                ?? LiveFollowPresentation.heroDestCenter(in: geo.size, uses3D: uses3D)
            let dimOpacity = mapMounted ? 0.42 * (1 - mapClarity) : 0.0

            ZStack(alignment: .topLeading) {
                // Transparent cover must still eat taps so the trips list underneath cannot scroll.
                Color.clear
                    .ignoresSafeArea()
                    .contentShape(Rectangle())

                if mapMounted {
                    mapLayer
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea()
                        .opacity(mapClarity)

                    if isPaused {
                        pausedOverlay
                            .transition(.opacity)
                    }
                }

                Color.black.opacity(dimOpacity)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            // Chrome + hero above MapKit (Map often ignores sibling z-order).
            .overlay {
                ZStack {
                    settledChromeStack(
                        topInset: topInset,
                        bottomInset: bottomInset,
                        leadingInset: leadingChromeInset(safe: safe),
                        hudLeadingInset: hudLeadingInset(safe: safe),
                        gpsClearance: gpsCameraClearance(safe: safe),
                        controlLift: duoCoverControlLift(safe: safe),
                        container: containerGlobal,
                        puck: heroDest
                    )

                    TurnMomentLayer(
                        plannedRoute: recordingService.plannedRoute,
                        isPaused: isPaused,
                        isActive: openSettled && !isClosing,
                        container: containerGlobal,
                        cardFrame: routeCardFrameGlobal,
                        hudFrame: hudFrameGlobal,
                        puck: heroDest,
                        hinge: momentHinge(in: geo.size),
                        safe: safe,
                        isPad: layout.layoutClass == .pad
                    )
                    .zIndex(2.5)

                    CardExpandBackSwipeStrip(
                        enabled: !isClosing,
                        topClearance: topInset + CardExpandBackSwipe.headerClearance,
                        onClose: { beginClose() }
                    )
                    .zIndex(3)

                    if showHeroFlight {
                        LiveFollowVehicleHero(
                            progress: heroFlight,
                            sourceLocal: heroSourceLocal,
                            destCenter: heroDest,
                            vehiclePhoto: vehiclePhoto,
                            vehicleSystemImage: vehicleSystemImage,
                            plateColor: liveFollowPlateColor,
                            chevronColors: liveFollowChevronColors
                        )
                        .opacity(heroOpacity)
                        .allowsHitTesting(false)
                        .zIndex(40)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(isSceneVisible ? 1 : 0)
        .animation(nil, value: isSceneVisible)
        .allowsHitTesting(isSceneVisible)
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : MilehoundMotion.gentle, value: isPaused)
        .statusBarHidden(false)
        .onAppear {
            uses3DLocal = settings.liveFollowMap3DEnabled
            latchStartCoordinateIfNeeded()
            retainIdleLock()
            wasPaused = isPaused
            runOpenSequence()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1_800))
                guard !isClosing else { return }
                forceOpenSettledIfNeeded()
            }
        }
        .onDisappear {
            stopDisplayLink()
            releaseIdleLock()
        }
        .onChange(of: mapMounted) { _, mounted in
            if mounted {
                startDisplayLink()
            } else {
                stopDisplayLink()
            }
        }
        .onChange(of: isFollowing) { _, value in
            session.isFollowing = value
        }
        .onChange(of: openSettled) { _, value in
            session.openSettled = value
        }
        .onChange(of: isClosing) { _, value in
            session.isClosing = value
        }
        .onChange(of: isPaused) { _, paused in
            session.isPaused = paused
            handlePauseChromeChange(paused)
        }
        .onChange(of: reduceMotion) { _, value in
            session.reduceMotion = value
        }
        .onChange(of: recordingService.state.isActiveSession) { _, isActive in
            if !isActive {
                // Parent clears the cover; skip reverse morph (list card is gone).
                onClose()
            }
        }
        .onChange(of: settings.liveFollowMap3DEnabled) { _, enabled in
            guard mapMounted else { return }
            guard uses3DLocal != enabled else { return }
            uses3DLocal = enabled
            session.applyDimensionMode(enabled)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { beginClose() }
        .toolbar {
            if placesBackInHeader {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        MilehoundHaptics.selection()
                        beginClose()
                    } label: {
                        GlassToolbarSymbol(systemName: "chevron.backward")
                    }
                    .accessibilityLabel(L10n.string("onboarding.back"))
                    .accessibilityIdentifier("liveMap.close")
                }
            }
        }
        .sheet(isPresented: $showsDestinationSheet) {
            LiveFollowDestinationSheet(
                currentDestination: recordingService.plannedRoute.destination,
                searchCenter: routeOrigin,
                onPick: { destination in
                    recordingService.plannedRoute.setDestination(destination, origin: routeOrigin)
                    setDestinationSheet(false)
                },
                onClear: {
                    recordingService.plannedRoute.clear()
                    setDestinationSheet(false)
                },
                onDismiss: { setDestinationSheet(false) }
            )
            .environment(recordingService)
            .environment(\.milehoundLayout, layout)
            .environment(\.shellPalette, shellPalette)
            .modelContext(modelContext)
            .glassSheetZoom(from: LiveFollowDestinationSheet.zoomID, in: destinationZoom)
        }
    }

    private func setDestinationSheet(_ shown: Bool) {
        var transaction = Transaction()
        transaction[LiveFollowSheetTransition.self] = true
        withTransaction(transaction) {
            showsDestinationSheet = shown
        }
    }

    /// Where the planned route starts: the live vehicle, else the last fix or breadcrumb.
    /// UI tests on a simulator without GPS use a fixed seed origin.
    private var routeOrigin: CLLocationCoordinate2D? {
        tipCoordinate ?? (UITestSupport.seedsPlannedRoute ? UITestSupport.plannedRouteSeedOrigin : nil)
    }

    private func settledChromeStack(
        topInset: CGFloat,
        bottomInset: CGFloat,
        leadingInset: CGFloat,
        hudLeadingInset: CGFloat,
        gpsClearance: CGFloat,
        controlLift: CGFloat,
        container: CGRect,
        puck: CGPoint
    ) -> some View {
        let hudBottom = pinsHUDToLeadingCorner
            ? LiveFollowPresentation.settledBottomPadding + (landscapeDuoCover ? 10 : 28)
            : LiveFollowPresentation.settledBottomPadding + bottomInset
        let portraitCoverDrop: CGFloat = portraitDuoCover ? 16 : 0
        let chromeTop = topInset + 8 + portraitCoverDrop
        let coverCameraLeads = landscapeDuoCover && leadingInset > 12
        let backTop: CGFloat = if !landscapeDuoCover {
            chromeTop
        } else if coverCameraLeads {
            duoCoverBackTop(topInset: topInset, leadingInset: leadingInset)
        } else {
            max(topInset, 22)
        }
        let cardLeading = (landscapeDuoCover ? 10 : leadingInset) + 52
        // The title bar can sit below the safe top, and Back is in that bar.
        let cardTop: CGFloat = if coverCameraLeads {
            max(topInset, 32)
        } else if placesBackInHeader {
            max(backTop, foldHeaderBottom + 8)
        } else {
            backTop
        }
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
            topChrome(gpsClearance: gpsClearance, showsBack: !landscapeDuoCover && !placesBackInHeader)
                .padding(.leading, leadingInset)
                .padding(.trailing, GlassTokens.panelHorizontalInset)
                .padding(.top, chromeTop)
                .opacity(chromeReveal)
                .zIndex(2)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 6) {
            LiveFollowHUD(
                tight: layout.isLandscape || landscapeDuoCover,
                    isPaused: isPaused,
                    uses3D: uses3DLocal,
                    isFollowing: isFollowing,
                    stats: nil,
                    onPause: { togglePause() },
                    onStop: {
                        onStop(hudAnchorBox.value.width > 0 ? hudAnchorBox.value : cardAnchor)
                    },
                    onSelectDimension: { setDimensionMode($0) },
                    onOverview: { requestOverview() },
                    onRecenter: { requestRecenter() },
                    trailingColumnLift: controlLift
                ) {
                    EmptyView()
                }
                .background {
                    GeometryReader { geo in
                        let frame = geo.frame(in: .global)
                        Color.clear
                            .onAppear { updateHUDAnchor(frame) }
                            .onChange(of: frame.origin.y) { _, _ in updateHUDAnchor(frame) }
                            .onChange(of: frame.size.width) { _, _ in updateHUDAnchor(frame) }
                            .onChange(of: frame.size.height) { _, _ in updateHUDAnchor(frame) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, hudLeadingInset)
            .padding(.trailing, 12)
            .padding(.bottom, hudBottom)
                .opacity(chromeReveal)
            }
            destinationCard(
                top: cardTop,
                leading: cardLeading,
                trailing: landscapeDuoCover ? 12 : 76,
                heightBudget: routeCardHeightBudget(cardTop: cardTop, container: container, puck: puck)
            )
                .opacity(chromeReveal)
                .zIndex(2)

            if landscapeDuoCover {
                backButton
                    .padding(.leading, 10)
                    .padding(.top, backTop)
                    .opacity(chromeReveal)
                    .zIndex(3)
            }
        }
    }

    /// Portrait cover: 19% shorter than the gap between Back and the camera, centered in that gap.
    private struct PortraitCoverDestinationCenter: ViewModifier {
        var leading: CGFloat
        var camera: CGFloat
        var fraction: CGFloat

        func body(content: Content) -> some View {
            PortraitCoverDestinationLayout(leading: leading, camera: camera, fraction: fraction) {
                content
            }
        }
    }

    private struct PortraitCoverDestinationLayout: Layout {
        var leading: CGFloat
        var camera: CGFloat
        var fraction: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let child = subviews.first else { return .zero }
            let offered = proposal.width ?? child.sizeThatFits(.unspecified).width
            let slot = max(0, offered - leading - camera)
            let childWidth = slot * fraction
            let size = child.sizeThatFits(ProposedViewSize(width: childWidth, height: nil))
            return CGSize(width: offered, height: size.height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            guard let child = subviews.first else { return }
            let slot = max(0, bounds.width - leading - camera)
            let childWidth = slot * fraction
            let size = child.sizeThatFits(ProposedViewSize(width: childWidth, height: nil))
            let x = bounds.minX + leading + (slot - childWidth) / 2
            child.place(
                at: CGPoint(x: x, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: childWidth, height: size.height)
            )
        }
    }

    /// Closed portrait cover is a short phone. The corner camera sits lower than the status inset.
    private var portraitDuoCover: Bool {
        !layout.isLandscape
            && layout.layoutClass == .phone
            && layout.centersOnboardingColumn
    }

    /// Closed landscape cover: the card sits on the trailing side, its right edge on Stop’s inset.
    @ViewBuilder
    private func destinationCard(
        top: CGFloat,
        leading: CGFloat,
        trailing: CGFloat,
        heightBudget: CGFloat?
    ) -> some View {
        let card = LiveFollowRouteCard(
            plannedRoute: recordingService.plannedRoute,
            isCollapsed: $routeCardCollapsed,
            collapsedAlignment: landscapeDuoCover ? .trailing : .leading,
            isPaused: isPaused,
            heightBudget: heightBudget
        ) {
            setDestinationSheet(true)
        }
        .glassSheetZoomSource(id: LiveFollowDestinationSheet.zoomID, in: destinationZoom)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if !frame.equalTo(routeCardFrameGlobal) { routeCardFrameGlobal = frame }
        }
        if landscapeDuoCover {
            card
                .containerRelativeFrame(.horizontal) { width, _ in
                    max(0, width - 24) * 0.85 * 0.70
                }
                .fixedSize(horizontal: true, vertical: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 12)
                .padding(.top, top)
        } else if portraitDuoCover {
            card
                .modifier(
                    PortraitCoverDestinationCenter(
                        leading: leading,
                        camera: 92,
                        fraction: 0.81
                    )
                )
                .padding(.top, top)
        } else if placesBackInHeader {
            card
                .containerRelativeFrame(.horizontal) { width, _ in
                    max(0, width - leading - trailing) * 0.70 * 0.85
                }
                .fixedSize(horizontal: true, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 12)
                .padding(.top, top)
        } else {
            card
                .padding(.leading, leading)
                .padding(.trailing, trailing)
                .padding(.top, top)
        }
    }

    /// Closed landscape cover. Pause and Stop lift only when the punch hole is in the
    /// trailing corner. A top-leading camera leaves them on the bottom edge.
    private func duoCoverControlLift(safe: UIEdgeInsets) -> CGFloat {
        guard landscapeDuoCover else { return 0 }
        let trailing = layoutDirection == .rightToLeft ? safe.left : safe.right
        let leading = layoutDirection == .rightToLeft ? safe.right : safe.left
        return MilehoundLayoutSnapshot.closedCoverCameraLift(trailing: trailing, leading: leading)
    }

    /// Closed landscape cover: the punch hole owns the top corner. The circle sits under it.
    private func duoCoverBackTop(topInset: CGFloat, leadingInset: CGFloat) -> CGFloat {
        let holeBand = leadingInset > 12 ? leadingInset : 52
        return max(topInset, holeBand) + 6
    }

    private var mapLayer: some View {
        LiveFollowMapKitView(
            pinsAttributionToBottomCorner: pinsAttributionToBottomCorner,
            centersOnScreenMidpoint: true,
            session: session,
            isFollowing: isFollowing && !isClosing,
            isPaused: isPaused,
            hudAnchor: hudAnchorBox,
            overviewRequestToken: overviewRequestToken,
            recenterRequestToken: recenterRequestToken,
            pins: mapPins,
            vehiclePhoto: vehiclePhoto,
            vehicleSystemImage: vehicleSystemImage,
            puckRevealed: puckRevealed,
            puckAlpha: puckAlpha,
            puckFadeToken: puckFadeToken,
            isMoving: openSettled && !isPaused,
            onUserBreakFollow: {
                guard !isPaused, isFollowing else { return }
                isFollowing = false
                session.isFollowing = false
            },
            onPuckCircleScreenPoint: { point in
                guard !lockProjectedHeroDest else { return }
                Task { @MainActor in
                    guard !self.lockProjectedHeroDest else { return }
                    if self.projectedHeroDest == nil {
                        self.projectedHeroDest = point
                    } else if let current = self.projectedHeroDest,
                              abs(current.x - point.x) > 0.5
                                || abs(current.y - point.y) > 0.5
                    {
                        self.projectedHeroDest = point
                    }
                }
            },
            routeStrokeColor: LiveFollowRouteStrokeStyle.solidColor(
                for: shellPalette,
                scheme: colorScheme
            ),
            puckPlateColor: UIColor(liveFollowPlateColor),
            puckChevronColors: liveFollowChevronColors.map { UIColor($0) },
            themeSignature: "\(shellPalette.rawValue)-\(colorScheme == .dark ? "d" : "l")",
            isSceneVisible: isSceneVisible
        )
    }

    /// Full-screen wash + centered pause callout. Pass-through so Resume/Stop stay tappable.
    private var pausedOverlay: some View {
        ZStack {
            Color.orange.opacity(0.16)
                .ignoresSafeArea()

            pauseStatusChip(font: .title3.weight(.bold), iconSize: 22, horizontal: 18, vertical: 10)
                .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        }
        .allowsHitTesting(false)
    }

    /// Opaque amber + white type — glass + `.primary` washes out on a light map.
    private func pauseStatusChip(
        font: Font,
        iconSize: CGFloat,
        horizontal: CGFloat,
        vertical: CGFloat
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: iconSize, weight: .semibold))
            Text(L10n.recordingPaused)
                .font(font)
                .multilineTextAlignment(.center)
                .lineLimit(1)
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, horizontal)
        .padding(.vertical, vertical)
        .background(MilehoundBrandColors.paused, in: Capsule())
        .compositingGroup()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.recordingPaused)
    }

    private var backButton: some View {
        Button {
            MilehoundHaptics.selection()
            beginClose()
        } label: {
            GlassNavCircleIcon(systemName: "chevron.backward")
        }
        .buttonStyle(.glassPlainHit)
        .accessibilityLabel(L10n.string("onboarding.back"))
        .accessibilityIdentifier("liveMap.close")
    }

    private func topChrome(gpsClearance: CGFloat, showsBack: Bool) -> some View {
        HStack(spacing: 8) {
            if showsBack {
                backButton
            }

            if isPaused {
                pauseStatusChip(font: .caption.weight(.bold), iconSize: 13, horizontal: 8, vertical: 6)
                    .fixedSize(horizontal: true, vertical: true)
            }

            if showsGPSBadge, gpsBadgeLeads {
                gpsBadge
            }

            Spacer(minLength: 4)

            if !networkMonitor.isConnected, recordingService.plannedRoute.destination == nil {
                Text(L10n.tripMapOfflineHint)
                    .font(.caption2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .glassChrome(cornerRadius: 14)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            if showsGPSBadge, !gpsBadgeLeads {
                gpsBadge
                    .padding(.trailing, gpsClearance)
            }
        }
    }

    /// Phone and iPad: on the leading edge, beside Back. The open Duo and the
    /// closed landscape cover keep it trailing, clear of the corner camera.
    private var gpsBadgeLeads: Bool {
        layout.layoutClass != .duoOpen && !landscapeDuoCover
    }

    /// "GPS good" stays off the map. Weak and lost still show.
    private var showsGPSBadge: Bool {
        session.displayedGPSQuality != .good
    }

    private var gpsBadge: some View {
        GPSQualityBadge(quality: session.displayedGPSQuality, compact: true)
            .fixedSize(horizontal: true, vertical: true)
    }

    /// Camera hole on the leading edge: the top row clears it. The stat stack sits lower, beside empty bezel, so it does not.
    private func leadingChromeInset(safe: UIEdgeInsets) -> CGFloat {
        let hole = layoutDirection == .rightToLeft ? safe.right : safe.left
        if hole >= 44 { return hole + 8 }
        return 12
    }

    /// Duration, speed, and distance. Landscape keeps them on the pane edge in both rotations.
    private func hudLeadingInset(safe: UIEdgeInsets) -> CGFloat {
        if layout.isLandscape { return 8 }
        return leadingChromeInset(safe: safe)
    }

    /// The punch-hole sits in the trailing corner, and the map ignores that inset.
    /// Landscape reports it as the side safe area; portrait does not, so keep a fixed nudge.
    private func gpsCameraClearance(safe: UIEdgeInsets) -> CGFloat {
        let trailing = layoutDirection == .rightToLeft ? safe.left : safe.right
        if trailing >= 20 { return trailing + 36 }
        guard layout.pinsOverlayCloseLeading else { return 0 }
        return layout.isLandscape ? 64 : 72
    }

    private func togglePause() {
        let toggle = {
            if isPaused {
                recordingService.resumeRecording()
            } else {
                recordingService.pauseRecording()
            }
        }
        if reduceMotion {
            toggle()
        } else {
            withAnimation(MilehoundMotion.recordingToggle) {
                toggle()
            }
        }
    }

    private func setDimensionMode(_ enabled3D: Bool) {
        uses3DLocal = enabled3D
        settings.liveFollowMap3DEnabled = enabled3D
        session.applyDimensionMode(enabled3D)
    }

    private func requestOverview() {
        isFollowing = false
        session.isFollowing = false
        overviewRequestToken += 1
    }

    private func requestRecenter() {
        isFollowing = true
        session.isFollowing = true
        session.applyDimensionMode(uses3DLocal)
        recenterRequestToken += 1
    }

    /// Open upright Duo. The back circle belongs in the window title bar, not on the map.
    private var placesBackInHeader: Bool {
        layout.pinsRecordingCardToFold
    }

    /// Closed landscape Duo. The cover is the whole screen, so the card stays small and leading.
    private var landscapeDuoCover: Bool {
        !fillsPane && layout.layoutClass == .phoneLandscape && !layout.isPhoneBook
    }

    private var pinsHUDToLeadingCorner: Bool {
        layout.isLandscape || pinsAttributionToBottomCorner || landscapeDuoCover
    }

    @MainActor
    private func runOpenSequence() {
        // Lock camera to the follow pose BEFORE Map appears — never fade in from .automatic.
        openSettled = false
        mapClarity = 0
        chromeReveal = 0
        heroFlight = 0
        heroOpacity = 1
        showHeroOverlay = true
        puckRevealed = false
        puckAlpha = 1
        projectedHeroDest = nil
        lockProjectedHeroDest = false
        prepareMapMount()

        if reduceMotion {
            mapClarity = 1
            chromeReveal = 1
            heroFlight = 1
            heroOpacity = 0
            showHeroOverlay = false
            puckAlpha = 1
            puckRevealed = true
            openSettled = true
            lockProjectedHeroDest = true
            return
        }

        // One shared fade for map + hero so they stay synchronized (tiles can catch up underneath).
        Task { @MainActor in
            // Let MapKit paint the first frame at the final camera while still invisible,
            // and publish a projected landing pixel for the hero arc.
            try? await Task.sleep(for: .milliseconds(50))
            guard !isClosing else { return }
            try? await Task.sleep(for: .milliseconds(16))
            guard !isClosing else { return }
            lockProjectedHeroDest = true
            withAnimation(
                MilehoundMotion.liveFollowReveal,
                completionCriteria: .logicallyComplete
            ) {
                mapClarity = 1
                chromeReveal = 1
                heroFlight = 1
            } completion: {
                guard !self.isClosing else { return }
                Task { @MainActor in
                    await self.runOpenHandoff()
                }
            }
        }
    }

    /// Reveal MapKit puck under the hero and crossfade. Follow camera is already live.
    @MainActor
    private func runOpenHandoff() async {
        guard !isClosing else { return }
        // Add puck invisible under the hero; give MapKit a beat to materialize the view.
        puckAlpha = 0
        puckRevealed = true
        try? await Task.sleep(for: .milliseconds(32))
        guard !isClosing else { return }

        puckFadeToken += 1
        puckAlpha = 1
        withAnimation(
            MilehoundMotion.liveFollowHandoff,
            completionCriteria: .logicallyComplete
        ) {
            heroOpacity = 0
        } completion: {
            guard !self.isClosing else { return }
            self.showHeroOverlay = false
            self.openSettled = true
        }
    }

    /// If the open-handoff animation completion never fires, still reveal the map and unlock follow.
    @MainActor
    private func forceOpenSettledIfNeeded() {
        guard !isClosing else { return }
        if mapClarity < 1 { mapClarity = 1 }
        if chromeReveal < 1 { chromeReveal = 1 }
        if heroOpacity > 0 { heroOpacity = 0 }
        if showHeroOverlay { showHeroOverlay = false }
        if puckAlpha < 1 { puckAlpha = 1 }
        if !puckRevealed { puckRevealed = true }
        if !openSettled { openSettled = true }
        lockProjectedHeroDest = true
    }

    /// Inserts the map tree after the follow camera is already written (no world→local fly-in).
    @MainActor
    private func prepareMapMount() {
        guard !isClosing, !mapMounted else { return }
        bootstrapCamera()
        latchStartCoordinateIfNeeded()
        mapMounted = true
    }

    @MainActor
    private func beginClose() {
        guard !isClosing else { return }
        isClosing = true
        openSettled = false
        stopDisplayLink()
        releaseIdleLock()

        if reduceMotion {
            showHeroOverlay = true
            heroOpacity = 1
            heroFlight = 1
            puckRevealed = false
            puckAlpha = 1
            mapClarity = 0
            chromeReveal = 0
            heroFlight = 0
            mapMounted = false
            onClose()
            return
        }

        Task { @MainActor in
            await runCloseHandoffThenFlight()
        }
    }

    /// Crossfade MapKit puck → SwiftUI hero, then fly the hero back to the list card.
    @MainActor
    private func runCloseHandoffThenFlight() async {
        // Remount hero at the landing spot, invisible, then fade it in over the puck.
        showHeroOverlay = true
        heroFlight = 1
        heroOpacity = 0

        puckFadeToken += 1
        puckAlpha = 0
        withAnimation(
            MilehoundMotion.liveFollowHandoff,
            completionCriteria: .logicallyComplete
        ) {
            heroOpacity = 1
        } completion: {
            Task { @MainActor in
                guard self.isClosing else { return }
                self.puckRevealed = false
                self.puckAlpha = 1
                withAnimation(
                    MilehoundMotion.liveFollowReveal,
                    completionCriteria: .logicallyComplete
                ) {
                    self.mapClarity = 0
                    self.chromeReveal = 0
                    self.heroFlight = 0
                } completion: {
                    self.mapMounted = false
                    self.onClose()
                }
            }
        }
    }

    /// From the card's top to the HUD (and, on the upright open Duo, to the hinge), less the gap.
    /// Nil until the HUD has been measured; the card then keeps its own sizes.
    private func routeCardHeightBudget(cardTop: CGFloat, container: CGRect, puck: CGPoint) -> CGFloat? {
        guard hudFrameGlobal.height > 0, container.height > 0 else { return nil }
        var floor = hudFrameGlobal.minY - container.minY
        if placesBackInHeader {
            floor = min(floor, container.height / 2 - GlassTokens.hingeGutter / 2)
        }
        // A short landscape screen: the card spans the centre column, so it stops above the car.
        let card = routeCardFrameGlobal.offsetBy(dx: -container.minX, dy: -container.minY)
        if card.width > 0, card.minX < puck.x, card.maxX > puck.x {
            floor = min(floor, puck.y - RouteCardMetrics.puckClearance)
        }
        return max(0, floor - cardTop - RouteCardMetrics.obstacleGap)
    }

    /// The hinge inside the live map, when the map spans it: across the middle on the upright open Duo,
    /// down the middle when the open Duo shows the map over both panes.
    private func momentHinge(in size: CGSize) -> CGRect? {
        if placesBackInHeader {
            return CGRect(x: 0, y: size.height / 2 - GlassTokens.hingeGutter / 2, width: size.width, height: GlassTokens.hingeGutter)
        }
        if layout.layoutClass == .duoOpen, layout.isLandscape, !fillsPane {
            return MilehoundLayoutResolver.hingeFrame(in: size)
        }
        return nil
    }

    private func updateHUDAnchor(_ frame: CGRect) {
        guard frame.width > 0 else { return }
        if !frame.equalTo(hudFrameGlobal) { hudFrameGlobal = frame }
        hudAnchorBox.value = RecordingCardAnchor(
            minX: frame.minX,
            minY: frame.minY,
            width: frame.width,
            height: frame.height
        )
    }

    private func bootstrapCamera() {
        session.locationService = locationService
        session.recordingService = recordingService
        session.isPaused = isPaused
        session.isFollowing = isFollowing
        session.openSettled = openSettled
        session.isClosing = isClosing
        session.bootstrap(
            uses3D: uses3D,
            reduceMotion: reduceMotion,
            location: locationService.lastLocation,
            tip: recordingService.liveBreadcrumbCoordinates.last
        )
        session.setDisplayedGPSQuality(locationService.gpsQuality)
    }

    @MainActor
    private func startDisplayLink() {
        syncSessionFlags()
        displayLink.onTick = { [session] dt in
            session.handleDisplayTick(dt: dt)
            // Start pin fallback for a session opened before the first breadcrumb —
            // latched here (not via onChange) so the body never observes breadcrumbs.
            if latchedStartCoordinate == nil {
                latchStartCoordinateIfNeeded()
            }
        }
        displayLink.start()
    }

    @MainActor
    private func stopDisplayLink() {
        displayLink.stop()
        displayLink.onTick = nil
    }

    private func syncSessionFlags() {
        session.locationService = locationService
        session.recordingService = recordingService
        session.isPaused = isPaused
        session.isFollowing = isFollowing
        session.openSettled = openSettled
        session.isClosing = isClosing
        session.uses3D = uses3D
        session.reduceMotion = reduceMotion
    }

    private func handlePauseChromeChange(_ paused: Bool) {
        defer { wasPaused = paused }
        guard paused, !wasPaused else { return }
        if let coordinate = tipCoordinate {
            pausePinCoordinates.append(coordinate)
        }
    }

    private func retainIdleLock() {
        guard !idleLockHeld else { return }
        ScreenIdleLock.shared.retain()
        idleLockHeld = true
    }

    private func releaseIdleLock() {
        guard idleLockHeld else { return }
        ScreenIdleLock.shared.release()
        idleLockHeld = false
    }

    private func latchStartCoordinateIfNeeded() {
        if latchedStartCoordinate == nil,
           let first = recordingService.liveBreadcrumbCoordinates.first
        {
            latchedStartCoordinate = first
        }
    }

    private var liveFollowPlateColor: Color {
        shellPalette.tintColor(for: colorScheme)
    }

    private var liveFollowChevronColors: [Color] {
        let atm = shellPalette.atmosphere(for: colorScheme)
        return [atm.glow.color, atm.tint.color, atm.chrome.color]
    }

    /// Map recorded GPS runs onto polyline segments. Runs are already split at gaps;
    /// pieces with fewer than two points cannot form a stroke and are dropped.
    ///
    /// The live map no longer routes geometry through SwiftUI at all (the coordinator
    /// pulls it from the session on display ticks); this stays as the pure mapping
    /// used by tests and any future list-side consumers.
    static func polylineSegments(
        from liveSegments: [[CLLocationCoordinate2D]]
    ) -> [LiveFollowPolylineSegment] {
        liveSegments.enumerated().compactMap { index, coords in
            guard coords.count >= 2 else { return nil }
            return LiveFollowPolylineSegment(id: "live-\(index)-0", coordinates: coords)
        }
    }
}

/// Open hero: road vehicle mark flies from the recording card into the nav-puck look.
///
/// Arc placement uses `LiveFollowHeroArcPlacement` (`AnimatableModifier`) so SwiftUI
/// samples the Bezier each frame — a View-level `Animatable` conformance trips Swift 6
/// main-actor isolation with `UIImage`.
struct LiveFollowVehicleHero: View {
    var progress: CGFloat
    var sourceLocal: CGRect
    var destCenter: CGPoint
    var vehiclePhoto: UIImage?
    var vehicleSystemImage: String
    var plateColor: Color
    var chevronColors: [Color]

    private let puckCircle: CGFloat = 56
    private let chevronSize = CGSize(width: 52, height: 38)
    private let chevronOverlap: CGFloat = 18

    var body: some View {
        let t = LiveFollowPresentation.clampedProgress(progress)
        let side = LiveFollowPresentation.lerp(
            max(min(sourceLocal.width, sourceLocal.height) * 0.55, 36),
            puckCircle,
            t
        )
        let puckChrome = t
        let frameHeight = side + chevronSize.height - chevronOverlap * puckChrome + 14
        let frameWidth = max(side, chevronSize.width) + 24

        ZStack(alignment: .top) {
            Circle()
                .fill(Color.black.opacity(0.22 * puckChrome))
                .frame(width: side + 10, height: side + 10)

            ZStack {
                Circle()
                    .fill(plateColor)

                if let vehiclePhoto {
                    Image(uiImage: vehiclePhoto)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: vehicleSystemImage)
                        .font(.system(size: side * 0.38, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: side * (1 - 0.12 * puckChrome), height: side * (1 - 0.12 * puckChrome))
            .clipShape(Circle())
            .padding(LiveFollowPresentation.lerp(0, 8, t))
            .background {
                Circle()
                    .fill(plateColor)
            }
            .overlay {
                Circle()
                    .strokeBorder(Color.white.opacity(0.35 + 0.65 * puckChrome), lineWidth: 2 + 3 * puckChrome)
            }
            .frame(width: side, height: side)

            LiveFollowNavChevron()
                .fill(
                    LinearGradient(
                        colors: chevronColors,
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    LiveFollowNavChevron()
                        .stroke(
                            .white,
                            style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)
                        )
                }
                .frame(width: chevronSize.width, height: chevronSize.height)
                .offset(y: side - chevronOverlap * puckChrome)
                .opacity(puckChrome)
                .scaleEffect(0.7 + 0.3 * puckChrome, anchor: .top)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
        .frame(width: frameWidth, height: frameHeight)
        .modifier(
            LiveFollowHeroArcPlacement(
                progress: progress,
                from: CGPoint(x: sourceLocal.midX, y: sourceLocal.midY),
                to: destCenter,
                sourceSide: max(min(sourceLocal.width, sourceLocal.height) * 0.55, 36),
                puckSide: puckCircle,
                chevronHeight: chevronSize.height,
                chevronOverlap: chevronOverlap
            )
        )
        .accessibilityHidden(true)
    }
}

/// Samples the Bezier path as `progress` animates (avoids straight-line `.position` lerp).
private struct LiveFollowHeroArcPlacement: AnimatableModifier {
    var progress: CGFloat
    var from: CGPoint
    var to: CGPoint
    var sourceSide: CGFloat
    var puckSide: CGFloat
    var chevronHeight: CGFloat
    var chevronOverlap: CGFloat

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = LiveFollowPresentation.clampedProgress(progress)
        let circleCenter = LiveFollowPresentation.heroFlightPoint(from: from, to: to, progress: t)
        let side = LiveFollowPresentation.lerp(sourceSide, puckSide, t)
        let frameHeight = side + chevronHeight - chevronOverlap * t + 14
        let frameCenterY = circleCenter.y + (frameHeight / 2 - side / 2)
        content.position(x: circleCenter.x, y: frameCenterY)
    }
}

/// Circle photo badge with a filled heading chevron overlapping the bottom — matches the live-map puck.
struct LiveFollowPuckMark: View {
    var vehiclePhoto: UIImage?
    var vehicleSystemImage: String
    var isMoving: Bool
    var reduceMotion: Bool
    var plateColor: Color
    var chevronColors: [Color]

    private let circleSize: CGFloat = 56
    private let photoBorder: CGFloat = 5
    /// Air between the photo and the inner edge of the white ring.
    private let photoGap: CGFloat = 3
    private let chevronSize = CGSize(width: 52, height: 38)
    /// How far the chevron sits up onto the circle.
    private let chevronOverlap: CGFloat = 18

    var body: some View {
        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                photoBadge
                    .frame(width: circleSize, height: circleSize)

                filledChevron
                    .frame(width: chevronSize.width, height: chevronSize.height)
                    .offset(y: circleSize - chevronOverlap)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.36), radius: 6, y: 3)
        }
        .frame(
            width: max(circleSize, chevronSize.width) + 24,
            height: circleSize + chevronSize.height - chevronOverlap + 14
        )
        .offset(y: -circleSize / 2 + 8)
        .accessibilityHidden(true)
    }

    private var filledChevron: some View {
            LiveFollowNavChevron()
            .fill(
                LinearGradient(
                    colors: chevronColors,
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay {
                LiveFollowNavChevron()
                    .stroke(
                        .white,
                        style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)
                    )
            }
    }

    private var photoBadge: some View {
        ZStack {
            Circle()
                .fill(plateColor)

            photoContent
                .padding(photoBorder + photoGap)
                .clipShape(Circle())

            Circle()
                .strokeBorder(.white, lineWidth: photoBorder)
        }
    }

    @ViewBuilder
    private var photoContent: some View {
        if let vehiclePhoto {
            Image(uiImage: vehiclePhoto)
                .resizable()
                .scaledToFill()
        } else {
            Image(systemName: vehicleSystemImage)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// GPS puck: filled arrow pointing up, shallow notch at the bottom.
private struct LiveFollowNavChevron: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let points = [
            CGPoint(x: w * 0.50, y: h * 0.04),
            CGPoint(x: w * 0.97, y: h * 0.92),
            CGPoint(x: w * 0.50, y: h * 0.72),
            CGPoint(x: w * 0.03, y: h * 0.92)
        ]
        let radius = min(w, h) * 0.12
        let cg = CGMutablePath()
        let last = points[points.count - 1]
        let first = points[0]
        cg.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for index in points.indices {
            let current = points[index]
            let next = points[(index + 1) % points.count]
            cg.addArc(tangent1End: current, tangent2End: next, radius: radius)
        }
        cg.closeSubpath()
        return Path(cg)
    }
}

/// Marks the destination sheet's present and dismiss, and the route card's collapse. The live map
/// cover turns animations off for everything else, which would make them pop instead of moving.
struct LiveFollowSheetTransition: TransactionKey {
    static let defaultValue = false
}

/// One plate: the destination row on top, the next turn underneath. The row is the button.
/// Collapsed, the plate shrinks into one glass circle so the whole map shows; a tap widens it back.
struct LiveFollowRouteCard: View {
    var plannedRoute: PlannedRouteStore
    @Binding var isCollapsed: Bool
    /// Where the circle rests inside the card's slot.
    var collapsedAlignment: Alignment = .leading
    /// A paused trip keeps the card thin: no fill, no moment.
    var isPaused: Bool = false
    /// Room from the card's top to the first thing under it (HUD, hinge), gap included. Nil when unmeasured.
    var heightBudget: CGFloat?
    var action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @Environment(\.shellPalette) private var shellPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.glassForcesSolidPlate) private var forcesSolidPlate
    @Namespace private var morph

    /// The approach beat the card shows. Follows the store through a flagged transaction,
    /// because the live map cover turns plain animations off.
    @State private var presented = TurnApproachState()
    @State private var shownSlices = 0
    @State private var momentStartedAt: Date?
    @State private var cardWidth: CGFloat = 0

    init(
        plannedRoute: PlannedRouteStore,
        isCollapsed: Binding<Bool>,
        collapsedAlignment: Alignment = .leading,
        isPaused: Bool = false,
        heightBudget: CGFloat? = nil,
        widthHint: CGFloat = 0,
        action: @escaping () -> Void
    ) {
        self.plannedRoute = plannedRoute
        self._isCollapsed = isCollapsed
        self.collapsedAlignment = collapsedAlignment
        self.isPaused = isPaused
        self.heightBudget = heightBudget
        self.action = action
        // Reopening the map mid-approach starts on the current beat, not on a thin card that then grows.
        let initial = isPaused ? TurnApproachState() : plannedRoute.turnApproach
        self._presented = State(initialValue: initial)
        self._shownSlices = State(initialValue: initial.slices)
        self._cardWidth = State(initialValue: widthHint)
    }

    private static let morphID = "liveMap.routeCard"

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }

    /// Dark map glass is a mid blue plate; the palette tint disappears on it.
    /// The approach plate is a deep tint, so everything on it is white.
    private var bannerInk: Color {
        if onApproachPlate { return .white }
        return colorScheme == .dark ? Color.white : shellPalette.tintColor(for: colorScheme)
    }

    /// The open card has become the deep approach plate.
    private var onApproachPlate: Bool {
        presented.isExpanded && !isCollapsed
    }

    /// The store's approach, held in cruise while paused, missed, or rerouting.
    private var liveApproach: TurnApproachState {
        var state = plannedRoute.turnApproach
        if isPaused || plannedRoute.missedTurn || plannedRoute.isRerouting || plannedRoute.upcomingManeuver == nil {
            if state.phase != .turnMoment || isPaused {
                state.phase = .cruise
                state.slices = 0
            }
        }
        return state
    }

    private var typeScale: CGFloat {
        switch dynamicTypeSize {
        case .xSmall, .small, .medium, .large: return 1
        case .xLarge: return 1.08
        case .xxLarge: return 1.16
        case .xxxLarge: return 1.24
        default: return 1.36
        }
    }

    private func metrics(hasThen: Bool) -> RouteCardMetrics {
        RouteCardMetrics.resolve(
            cardWidth: cardWidth > 1 ? cardWidth : 260,
            heightBudget: heightBudget,
            typeScale: typeScale,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
            hasThen: hasThen
        )
    }

    /// Countdown and arrow keep moving between fixes only when nothing asks for stillness.
    private var animatesApproach: Bool {
        !reduceMotion && !forcesSolidPlate && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && !UITestSupport.isEnabled
    }

    /// Taller than the old bottom card: padding and type both grow by this much.
    private var heightScale: CGFloat { 1.25 }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let content = LiveFollowRouteChipHost.content(
                for: plannedRoute,
                now: plannedRoute.now(),
                locale: locale
            )
            let missed = plannedRoute.missedTurn
            let rerouting = plannedRoute.isRerouting
            let maneuver = (missed || rerouting) ? nil : plannedRoute.upcomingManeuver
            ZStack(alignment: collapsedAlignment) {
                if isCollapsed {
                    collapsedButton(content: content, missed: missed, rerouting: rerouting, maneuver: maneuver)
                        .matchedGeometryEffect(id: Self.morphID, in: morph)
                        .transition(.opacity)
                } else {
                    expandedCard(content: content, missed: missed, rerouting: rerouting, maneuver: maneuver)
                        .matchedGeometryEffect(id: Self.morphID, in: morph)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: collapsedAlignment)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if abs(width - cardWidth) > 0.5 { cardWidth = width }
        }
        .onAppear {
            presented = liveApproach
            shownSlices = liveApproach.slices
        }
        .onChange(of: liveApproach) { old, new in
            applyApproach(from: old, to: new)
        }
    }

    /// Moves the card to the store's beat: a spring when the phase changes, one slice pour per new slice,
    /// one haptic and one VoiceOver line when it grows, one firmer haptic at the junction.
    private func applyApproach(from old: TurnApproachState, to new: TurnApproachState) {
        let phaseChanged = old.phase != new.phase
        if new.phase == .turnMoment, old.phase != .turnMoment {
            momentStartedAt = Date()
        } else if new.phase != .turnMoment {
            momentStartedAt = nil
        }
        var phaseTransaction = Transaction(
            animation: reduceMotion || !phaseChanged
                ? nil
                : (new.isExpanded ? MilehoundMotion.turnApproachExpand : MilehoundMotion.turnApproachSettle)
        )
        phaseTransaction[LiveFollowSheetTransition.self] = true
        withTransaction(phaseTransaction) {
            presented = new
        }
        if new.slices != shownSlices {
            var sliceTransaction = Transaction(
                animation: reduceMotion || new.slices < shownSlices ? nil : MilehoundMotion.turnSliceFill
            )
            sliceTransaction[LiveFollowSheetTransition.self] = true
            withTransaction(sliceTransaction) {
                shownSlices = new.slices
            }
        }
        guard !UITestSupport.isEnabled else { return }
        if new.expansionToken != old.expansionToken, new.phase == .expanded {
            MilehoundHaptics.turnApproach()
            announceApproach()
        }
        if new.momentToken != old.momentToken, new.phase == .turnMoment {
            MilehoundHaptics.turnMoment()
        }
    }

    private func announceApproach() {
        guard UIAccessibility.isVoiceOverRunning, let maneuver = plannedRoute.upcomingManeuver else { return }
        let line = String(
            format: L10n.string("recording.live_map.route.approach.announcement"),
            DateFormatters.formatManeuverDistance(maneuver.distanceMeters, locale: locale),
            maneuver.kind.actionTitle
        )
        UIAccessibility.post(notification: .announcement, argument: line)
    }

    private func expandedCard(
        content: RecordingRouteChip.Content,
        missed: Bool,
        rerouting: Bool,
        maneuver: UpcomingManeuver?
    ) -> some View {
        let showsBanner = missed || rerouting || maneuver != nil
        return Group {
            if case .estimate = content {
                routeCard(content: content, showsBanner: showsBanner, missed: missed, rerouting: rerouting, maneuver: maneuver)
            } else if showsBanner {
                routeCard(content: content, showsBanner: true, missed: missed, rerouting: rerouting, maneuver: maneuver)
            } else {
                destinationCapsule(content: content)
            }
        }
    }

    /// No route yet: one glass capsule. Nothing to collapse.
    private func destinationCapsule(content: RecordingRouteChip.Content) -> some View {
        Button {
            MilehoundHaptics.selection()
            action()
        } label: {
            HStack(spacing: 10) {
                routeGlyph(content: content)
                Text(capsuleTitle(content))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(hudInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.forward")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(hudInk.opacity(0.55))
                    .accessibilityHidden(true)
            }
            .padding(.leading, (GlassTokens.toolbarControlCircleSide - Self.glyphSide) / 2)
            .padding(.trailing, 16)
            .frame(height: GlassTokens.toolbarControlCircleSide)
            .fixedSize()
            .contentShape(Capsule())
            .liveMapHUDPlate(Capsule(), interactive: true)
        }
        .buttonStyle(.glassPlainHit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(capsuleTitle(content))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("liveMap.destination")
    }

    /// Route set: minutes are the headline, distance and arrival the quiet second line.
    private func routeCard(
        content: RecordingRouteChip.Content,
        showsBanner: Bool,
        missed: Bool,
        rerouting: Bool,
        maneuver: UpcomingManeuver?
    ) -> some View {
        let approaching = onApproachPlate && maneuver != nil
        let sizes = metrics(hasThen: maneuver?.then != nil)
        let showsETA = !approaching || sizes.showsETA
        return VStack(spacing: 0) {
            if showsETA {
            Button {
                MilehoundHaptics.selection()
                action()
            } label: {
                HStack(spacing: Self.rowSpacing) {
                    routeGlyph(content: content)
                    routeHeadline(content: content)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(hudInk.opacity(0.55))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.glassPlainHit)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(routeAccessibilityText(content))
            .accessibilityHint(L10n.string("recording.live_map.destination.change"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(content == .setDestination ? "liveMap.destination" : "liveMap.eta")
            .padding(.horizontal, Self.cardInset)
            .padding(.top, Self.cardInset)
            .padding(.bottom, showsBanner ? 10 : 2)
            .transition(.opacity)
            }
            if showsBanner {
                if showsETA {
                    Rectangle()
                        .fill(hudInk.opacity(0.14))
                        .frame(height: 0.5)
                        .padding(.horizontal, Self.cardInset)
                }
                if approaching, let maneuver {
                    approachPanel(maneuver: maneuver, metrics: sizes)
                        .padding(.horizontal, Self.cardInset)
                        .padding(.top, showsETA ? 10 : Self.cardInset)
                        .padding(.bottom, 2)
                        .transition(.opacity)
                } else {
                    banner(missed: missed, rerouting: rerouting, maneuver: maneuver, metrics: sizes)
                        .padding(.horizontal, Self.cardInset)
                        .padding(.top, 8)
                        .padding(.bottom, 2)
                        .transition(.opacity)
                }
            }
            Button {
                setCollapsed(true)
            } label: {
                LiveMapGrabber()
            }
            .buttonStyle(.glassPlainHit)
            .accessibilityLabel(L10n.string("recording.live_map.route.hide"))
            .accessibilityIdentifier("liveMap.route.collapse")
        }
        .frame(maxWidth: .infinity)
        .background { approachFill(active: approaching) }
        .clipShape(shape)
        .liveMapHUDPlate(shape)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                let lift = -value.translation.height
                guard lift > 24, lift > abs(value.translation.width) else { return }
                setCollapsed(true)
            }
        )
    }

    /// The one accent on the card: a small theme disc. Everything else is HUD ink.
    @ViewBuilder
    private func routeGlyph(content: RecordingRouteChip.Content) -> some View {
        ZStack {
            MilehoundTintCapsule()
            switch content {
            case .loading:
                ProgressView()
                    .controlSize(.mini)
                    .tint(Color.white)
            default:
                Image(systemName: glyphSymbol(content))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
            }
        }
        .frame(width: Self.glyphSide, height: Self.glyphSide)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func routeHeadline(content: RecordingRouteChip.Content) -> some View {
        if case let .estimate(distance, countdown, arrival) = content {
            VStack(alignment: .leading, spacing: 1) {
                Text(countdown)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(hudInk)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("\(distance) · ~\(arrival)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(hudInk.opacity(0.62))
                    .monospacedDigit()
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        } else {
            Text(capsuleTitle(content))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(hudInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func glyphSymbol(_ content: RecordingRouteChip.Content) -> String {
        switch content {
        case .setDestination: return "flag.fill"
        case .offline: return "wifi.slash"
        case .failed: return "exclamationmark.triangle.fill"
        case .loading, .estimate: return "flag.checkered"
        }
    }

    private func capsuleTitle(_ content: RecordingRouteChip.Content) -> String {
        switch content {
        case .setDestination: return L10n.string("recording.live_map.destination")
        case .loading: return L10n.string("recording.live_map.route.loading")
        case .offline: return L10n.string("recording.live_map.route.offline")
        case .failed: return L10n.string("recording.live_map.route.failed")
        case let .estimate(distance, countdown, arrival):
            return "\(countdown) · \(distance) · ~\(arrival)"
        }
    }

    private func routeAccessibilityText(_ content: RecordingRouteChip.Content) -> String {
        if case let .estimate(distance, countdown, arrival) = content {
            return String(
                format: L10n.string("recording.live_map.route.eta.accessibility"),
                distance,
                countdown,
                arrival
            )
        }
        return capsuleTitle(content)
    }

    private var hudInk: Color {
        if onApproachPlate { return .white }
        return LiveFollowHUDInk.primary(scheme: colorScheme, palette: shellPalette, reduceTransparency: reduceTransparency)
    }

    /// Same tint disc as the destination row, inside one HUD glass plate. The glyph is the card's state.
    /// With an estimate the plate is a chip: the red minutes left and the distance. Otherwise a circle.
    private func collapsedButton(
        content: RecordingRouteChip.Content,
        missed: Bool,
        rerouting: Bool,
        maneuver: UpcomingManeuver?
    ) -> some View {
        let side = GlassTokens.toolbarControlCircleSide
        let disc = ZStack {
            MilehoundTintCapsule()
                .frame(width: Self.collapsedDiscSide, height: Self.collapsedDiscSide)
            if rerouting || content == .loading {
                ProgressView()
                    .controlSize(.small)
                    .tint(Color.white)
            } else if !missed, let maneuver {
                ManeuverGlyph(
                    kind: presented.phase == .turnMoment ? (presented.momentKind ?? maneuver.kind) : maneuver.kind,
                    side: 24,
                    ink: .white,
                    roadInk: .white,
                    motion: presented.isExpanded
                        ? .loop(period: MilehoundMotion.turnGlyphExpandedPeriod)
                        : (presented.phase == .prepare ? .loop(period: MilehoundMotion.turnGlyphPreparePeriod) : .still)
                )
            } else {
                Image(systemName: collapsedSymbol(content: content, missed: missed, maneuver: maneuver))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
            }
        }
        .overlay {
            if presented.isExpanded {
                ApproachSliceRing(filled: shownSlices, side: Self.collapsedDiscSide + 7, ink: hudInk)
                    .transition(.opacity)
            }
        }
        return Button {
            setCollapsed(false)
        } label: {
            if case let .estimate(distance, countdown, _) = content {
                HStack(spacing: 8) {
                    disc
                    HStack(spacing: 0) {
                        Text(countdown)
                            .foregroundStyle(hudInk)
                        Text(" · \(distance)")
                            .foregroundStyle(hudInk.opacity(0.62))
                    }
                    .font(.system(size: 14, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                }
                .padding(.leading, (side - Self.collapsedDiscSide) / 2)
                .padding(.trailing, 14)
                .frame(height: side)
                .contentShape(Capsule())
                .liveMapHUDPlate(Capsule(), interactive: true)
                .milehoundTapRipple(Capsule())
            } else {
                disc
                    .frame(width: side, height: side)
                    .contentShape(Circle())
                    .liveMapHUDPlate(Circle(), interactive: true)
                    .milehoundTapRipple(Circle())
            }
        }
        .buttonStyle(.glassPlainHit)
        .accessibilityLabel(L10n.string("recording.live_map.route.show"))
        .accessibilityValue(collapsedAccessibilityValue(content))
        .accessibilityIdentifier("liveMap.route.expand")
    }

    private func collapsedAccessibilityValue(_ content: RecordingRouteChip.Content) -> String {
        guard case let .estimate(distance, countdown, _) = content else { return "" }
        return "\(countdown), \(distance)"
    }

    private func collapsedSymbol(
        content: RecordingRouteChip.Content,
        missed: Bool,
        maneuver: UpcomingManeuver?
    ) -> String {
        if missed { return "arrow.turn.up.right" }
        if let maneuver { return maneuver.kind.systemImage }
        switch content {
        case .setDestination: return "flag.fill"
        case .offline: return "wifi.slash"
        case .failed: return "exclamationmark.triangle.fill"
        case .loading, .estimate: return "flag.checkered"
        }
    }

    private static let collapsedDiscSide: CGFloat = 34
    private static let glyphSide: CGFloat = 30
    private static let rowSpacing: CGFloat = 10
    private static let cardInset: CGFloat = 10

    /// The live map turns animations off; this flag lets the morph through.
    private func setCollapsed(_ collapsed: Bool) {
        MilehoundHaptics.selection()
        var transaction = Transaction(
            animation: reduceMotion
                ? nil
                : (collapsed ? MilehoundMotion.liveMapHintCollapse : MilehoundMotion.liveMapHintPop)
        )
        transaction[LiveFollowSheetTransition.self] = true
        withTransaction(transaction) {
            isCollapsed = collapsed
        }
    }

    @ViewBuilder
    private func banner(
        missed: Bool,
        rerouting: Bool,
        maneuver: UpcomingManeuver?,
        metrics: RouteCardMetrics
    ) -> some View {
        VStack(spacing: 4) {
            if missed {
                bannerRow(
                    L10n.string("recording.live_map.route.missed_turn"),
                    leading: AnyView(symbolGlyph("arrow.turn.up.right", metrics: metrics)),
                    identifier: "liveMap.route.missed",
                    metrics: metrics
                )
            }
            if rerouting {
                bannerRow(
                    L10n.string("recording.live_map.route.rerouting"),
                    leading: AnyView(ProgressView().controlSize(.mini)),
                    identifier: "liveMap.route.rerouting",
                    metrics: metrics
                )
            }
            if let maneuver {
                if presented.phase == .prepare {
                    prepareRow(maneuver: maneuver, metrics: metrics)
                } else {
                    bannerRow(
                        String(
                            format: L10n.string("recording.live_map.route.maneuver"),
                            DateFormatters.formatManeuverDistance(maneuver.distanceMeters, locale: locale),
                            maneuver.instruction
                        ),
                        leading: AnyView(
                            ManeuverGlyph(kind: maneuver.kind, side: metrics.bannerGlyph, ink: bannerInk)
                        ),
                        identifier: "liveMap.route.maneuver",
                        metrics: metrics,
                        lineLimit: 2
                    )
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func symbolGlyph(_ systemImage: String, metrics: RouteCardMetrics) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: metrics.bannerFont - 0.75, weight: .semibold))
            .foregroundStyle(bannerInk)
    }

    /// 500 m out: same height as cruise, but the distance leads in bold and the arrow starts to flow.
    private func prepareRow(maneuver: UpcomingManeuver, metrics: RouteCardMetrics) -> some View {
        HStack(alignment: .center, spacing: Self.rowSpacing) {
            ManeuverGlyph(
                kind: maneuver.kind,
                side: metrics.bannerGlyph,
                ink: bannerInk,
                motion: .loop(period: MilehoundMotion.turnGlyphPreparePeriod)
            )
            VStack(alignment: .leading, spacing: 0) {
                Text(DateFormatters.formatManeuverDistance(maneuver.distanceMeters, locale: locale))
                    .font(.system(size: metrics.bannerFont + 3, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(maneuver.kind.actionTitle)
                    .font(.system(size: metrics.bannerFont - 1, weight: .semibold))
                    .opacity(0.82)
            }
            .foregroundStyle(bannerInk)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            String(
                format: L10n.string("recording.live_map.route.maneuver"),
                DateFormatters.formatManeuverDistance(maneuver.distanceMeters, locale: locale),
                maneuver.instruction
            )
        )
        .accessibilityIdentifier("liveMap.route.maneuver")
    }

    private func bannerRow(
        _ title: String,
        leading: AnyView,
        identifier: String,
        metrics: RouteCardMetrics,
        lineLimit: Int = 1
    ) -> some View {
        HStack(alignment: .center, spacing: Self.rowSpacing) {
            leading
                .frame(width: metrics.bannerGlyph)
            Text(title)
                .font(.system(size: metrics.bannerFont, weight: .semibold))
                .foregroundStyle(bannerInk)
                .multilineTextAlignment(.leading)
                .lineLimit(lineLimit)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    // MARK: Approach plate

    /// 100 m out (more at speed): the glyph leads, the distance counts down, the sentence stays readable.
    @ViewBuilder
    private func approachPanel(maneuver: UpcomingManeuver, metrics: RouteCardMetrics) -> some View {
        let moment = presented.phase == .turnMoment
        let kind = moment ? (presented.momentKind ?? maneuver.kind) : maneuver.kind
        let motion: ManeuverGlyphMotion = if moment, let momentStartedAt {
            .once(start: momentStartedAt, duration: MilehoundMotion.turnGlyphMomentFlow)
        } else {
            .loop(period: MilehoundMotion.turnGlyphExpandedPeriod)
        }
        let glyph = ManeuverGlyph(
            kind: kind,
            side: metrics.heroGlyph,
            ink: .white,
            roadInk: .white,
            motion: motion
        )
        let headline = VStack(alignment: .leading, spacing: 0) {
            approachDistance(moment: moment, metrics: metrics)
            Text(kind.actionTitle)
                .font(.system(size: metrics.actionFont, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
            .foregroundStyle(Color.white)
        // A folded U-turn's sentence is the action itself; it is not repeated under the headline.
        let showsSentence = metrics.showsSentence && !moment && maneuver.instruction != kind.actionTitle

        VStack(alignment: .leading, spacing: 6) {
            switch metrics.layout {
            case .stacked:
                HStack(alignment: .center, spacing: 12) {
                    glyph
                    headline
                    Spacer(minLength: 0)
                }
                if showsSentence {
                    sentence(maneuver.instruction, metrics: metrics)
                }
            case .inline:
                HStack(alignment: .center, spacing: 14) {
                    glyph
                    headline
                        .fixedSize(horizontal: true, vertical: false)
                    if showsSentence {
                        Rectangle()
                            .fill(Color.white.opacity(0.22))
                            .frame(width: 0.5, height: metrics.heroGlyph * 0.8)
                        sentence(maneuver.instruction, metrics: metrics)
                    }
                    Spacer(minLength: 0)
                }
            }
            if metrics.showsThen, let then = maneuver.then, !moment || then.isClose {
                thenChip(then, metrics: metrics)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            moment
                ? kind.actionTitle
                : String(
                    format: L10n.string("recording.live_map.route.maneuver"),
                    DateFormatters.formatManeuverDistance(maneuver.distanceMeters, locale: locale),
                    maneuver.instruction
                )
        )
        .accessibilityIdentifier("liveMap.route.approach")
    }

    /// Whole metres between fixes, eased on by speed; the store only publishes 10 m steps.
    @ViewBuilder
    private func approachDistance(moment: Bool, metrics: RouteCardMetrics) -> some View {
        let font = Font.system(size: metrics.distanceFont, weight: .bold, design: .rounded)
        if moment {
            Text(L10n.string("recording.live_map.maneuver.now"))
                .font(font)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } else {
            let smooth = animatesApproach && presented.phase == .expanded
            TimelineView(.animation(minimumInterval: 0.1, paused: !smooth)) { timeline in
                let meters = smooth ? presented.estimatedDistance(at: timeline.date) : presented.fixDistance
                Text(DateFormatters.formatManeuverDistance(meters.rounded(), locale: locale))
                    .font(font)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
    }

    private func sentence(_ text: String, metrics: RouteCardMetrics) -> some View {
        Text(text)
            .font(.system(size: metrics.sentenceFont, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.8))
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Then keep left": a second junction close behind the first.
    /// A close one (under 60 m) is louder: bolder words, a brighter capsule, and it stays through the moment.
    private func thenChip(_ then: FollowingManeuver, metrics: RouteCardMetrics) -> some View {
        HStack(spacing: 6) {
            Text(L10n.string("recording.live_map.maneuver.then"))
                .font(.system(size: 12, weight: then.isClose ? .bold : .semibold))
                .foregroundStyle(Color.white.opacity(then.isClose ? 0.9 : 0.72))
            ManeuverGlyph(kind: then.kind, side: then.isClose ? 20 : 18, ink: .white, roadInk: .white)
            Text(then.kind.actionTitle)
                .font(.system(size: then.isClose ? 13 : 12, weight: then.isClose ? .bold : .semibold))
                .foregroundStyle(Color.white)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 10)
        .frame(height: RouteCardMetrics.thenChipHeight)
        .background(Capsule().fill(Color.white.opacity(then.isClose ? 0.28 : 0.16)))
        .overlay {
            if then.isClose {
                Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("liveMap.route.then")
    }

    /// Deep theme plate, and ten slices that pour in from the leading edge as the junction nears.
    @ViewBuilder
    private func approachFill(active: Bool) -> some View {
        if active {
            let tint = shellPalette.atmosphere(for: colorScheme).tint
            let grow: UnitPoint = layoutDirection == .rightToLeft ? .trailing : .leading
            ZStack {
                TurnFillPalette.plate(from: tint).color
                    .opacity(reduceTransparency ? 1 : 0.96)
                HStack(spacing: 0) {
                    ForEach(0..<TurnApproach.sliceCount, id: \.self) { index in
                        let filled = index < shownSlices
                        TurnFillPalette.slice(from: tint, index: index, filled: shownSlices).color
                            // A hairline seam between slices: the ten steps read, the plate stays calm.
                            .overlay(alignment: grow == .leading ? .trailing : .leading) {
                                if filled, index < shownSlices - 1 {
                                    Color.white.opacity(0.07).frame(width: 0.5)
                                }
                            }
                            .scaleEffect(x: filled ? 1 : 0.001, y: 1, anchor: grow)
                            .opacity(filled ? 1 : 0)
                    }
                }
            }
            .transition(.opacity)
            .accessibilityHidden(true)
        }
    }
}

/// Ten segments around the collapsed disc: the approach fill when the card is folded away.
struct ApproachSliceRing: View {
    var filled: Int
    var side: CGFloat
    /// HUD ink: the ring sits on the glass plate around the disc, not on the disc.
    var ink: Color

    var body: some View {
        let count = TurnApproach.sliceCount
        let gap = 0.012
        ZStack {
            ForEach(0..<count, id: \.self) { index in
                let start = Double(index) / Double(count) + gap
                let end = Double(index + 1) / Double(count) - gap
                Circle()
                    .trim(from: start, to: end)
                    .stroke(
                        ink.opacity(index < filled ? 1 : 0.24),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                    )
            }
        }
        .rotationEffect(.degrees(-90))
        .frame(width: side, height: side)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

/// Glanceable notes: the next turn, or a missed turn and the recalculation under it.
/// Not buttons: nothing to tap while moving.
struct LiveFollowRouteNotices: View {
    var missedTurn: Bool
    var isRerouting: Bool
    var maneuver: UpcomingManeuver? = nil

    var body: some View {
        if missedTurn || isRerouting || maneuver != nil {
            VStack(alignment: .center, spacing: 4) {
                if missedTurn {
                    notice(
                        L10n.string("recording.live_map.route.missed_turn"),
                        systemImage: "arrow.turn.up.right",
                        showsProgress: false,
                        identifier: "liveMap.route.missed"
                    )
                }
                if isRerouting {
                    notice(
                        L10n.string("recording.live_map.route.rerouting"),
                        systemImage: nil,
                        showsProgress: true,
                        identifier: "liveMap.route.rerouting"
                    )
                }
                if let maneuver, !missedTurn, !isRerouting {
                    notice(
                        String(
                            format: L10n.string("recording.live_map.route.maneuver"),
                            DateFormatters.formatManeuverDistance(maneuver.distanceMeters),
                            maneuver.instruction
                        ),
                        systemImage: maneuver.kind.systemImage,
                        showsProgress: false,
                        identifier: "liveMap.route.maneuver",
                        lineLimit: 2
                    )
                    .frame(maxWidth: 280)
                }
            }
            .fixedSize(horizontal: true, vertical: true)
        }
    }

    private func notice(
        _ title: String,
        systemImage: String?,
        showsProgress: Bool,
        identifier: String,
        lineLimit: Int = 1
    ) -> some View {
        HStack(alignment: .top, spacing: 4) {
            if showsProgress {
                ProgressView()
                    .controlSize(.mini)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
            }
            Text(title)
                .font(.caption2.weight(.bold))
                .lineLimit(lineLimit)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .glassChrome(cornerRadius: 14)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}

/// Reads the planned-route store in its own body, so a remaining-distance change re-renders
/// this chip and not the whole live map.
struct LiveFollowRouteChipHost: View {
    var plannedRoute: PlannedRouteStore
    var action: () -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            RecordingRouteChip(
                content: Self.content(for: plannedRoute, now: plannedRoute.now(), locale: locale),
                action: action,
                wide: true
            )
        }
    }

    static func content(
        for store: PlannedRouteStore,
        now: Date,
        locale: Locale = DateFormatters.currentLocale
    ) -> RecordingRouteChip.Content {
        guard store.destination != nil else { return .setDestination }
        switch store.status {
        case .idle, .loading:
            return .loading
        case .offline:
            return .offline
        case .failed:
            return .failed
        case .ready:
            if store.showsRecalculatingETA {
                return .loading
            }
            guard let meters = store.remainingMeters, let time = store.displayedRemaining(at: now) else {
                return .loading
            }
            return .estimate(
                distance: DateFormatters.formatDistance(meters, locale: locale),
                countdown: LiveFollowCountdown.label(seconds: time),
                arrival: DateFormatters.tripTimeFormatter(locale: locale).string(from: now.addingTimeInterval(time))
            )
        }
    }
}

/// Remaining minutes on the destination button. Whole minutes, at least one while any time is left.
enum LiveFollowCountdown {
    static func label(seconds: TimeInterval) -> String {
        let minutes = max(seconds > 0 ? 1 : 0, Int((seconds / 60).rounded()))
        if minutes < 60 {
            return String(format: L10n.string("recording.live_map.route.minutes"), minutes)
        }
        let hours = minutes / 60
        let remain = minutes % 60
        if remain == 0 {
            return String(format: L10n.string("recording.live_map.route.hours"), hours)
        }
        return String(format: L10n.string("recording.live_map.route.hours_minutes"), hours, remain)
    }
}

struct LiveFollowPolylineSegment: Identifiable {
    let id: String
    let coordinates: [CLLocationCoordinate2D]
}
