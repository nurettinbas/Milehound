import CoreLocation
import MapKit
import SwiftData
import SwiftUI
import UIKit

enum TravelJournalPanelDetent: Equatable {
    case compact
    case expanded
}

/// Resting travel-detail sheet is a compact summary so the map stays the hero.
/// Drag snaps between compact and a list detent that still leaves a map peek.
enum TravelJournalPanelLayout {
    static let compactHeightFraction: CGFloat = 0.32
    static let expandedHeightFraction: CGFloat = 0.72
    static let compactMinimum: CGFloat = 292
    static let rubberBand: CGFloat = 28

    static func compactHeight(
        containerHeight: CGFloat,
        fraction: CGFloat = compactHeightFraction,
        minimum: CGFloat = compactMinimum
    ) -> CGFloat {
        guard containerHeight > 0 else { return 0 }
        let preferred = containerHeight * fraction
        let ceiling = containerHeight * 0.40
        return min(max(preferred, minimum), ceiling)
    }

    static func expandedHeight(
        containerHeight: CGFloat,
        mapPeek: CGFloat,
        fraction: CGFloat = expandedHeightFraction
    ) -> CGFloat {
        guard containerHeight > 0 else { return 0 }
        let preferred = containerHeight * fraction
        let capped = max(0, containerHeight - max(mapPeek, 0))
        return min(preferred, capped)
    }

    static func height(
        for detent: TravelJournalPanelDetent,
        containerHeight: CGFloat,
        mapPeek: CGFloat,
        compactFraction: CGFloat = compactHeightFraction,
        compactFloor: CGFloat = compactMinimum,
        expandedFraction: CGFloat = expandedHeightFraction
    ) -> CGFloat {
        switch detent {
        case .compact:
            return compactHeight(
                containerHeight: containerHeight,
                fraction: compactFraction,
                minimum: compactFloor
            )
        case .expanded:
            return expandedHeight(
                containerHeight: containerHeight,
                mapPeek: mapPeek,
                fraction: expandedFraction
            )
        }
    }

    /// `translation` is SwiftUI drag translation: positive Y shrinks the bottom sheet.
    static func draggedHeight(
        detent: TravelJournalPanelDetent,
        translation: CGFloat,
        containerHeight: CGFloat,
        mapPeek: CGFloat,
        compactFraction: CGFloat = compactHeightFraction,
        compactFloor: CGFloat = compactMinimum,
        expandedFraction: CGFloat = expandedHeightFraction
    ) -> CGFloat {
        let compact = compactHeight(
            containerHeight: containerHeight,
            fraction: compactFraction,
            minimum: compactFloor
        )
        let expanded = expandedHeight(
            containerHeight: containerHeight,
            mapPeek: mapPeek,
            fraction: expandedFraction
        )
        let base = height(
            for: detent,
            containerHeight: containerHeight,
            mapPeek: mapPeek,
            compactFraction: compactFraction,
            compactFloor: compactFloor,
            expandedFraction: expandedFraction
        )
        return clampedHeight(base - translation, compact: compact, expanded: expanded)
    }

    static func clampedHeight(_ height: CGFloat, compact: CGFloat, expanded: CGFloat) -> CGFloat {
        min(max(height, compact - rubberBand), expanded + rubberBand)
    }

    static func snappedDetent(
        predictedTranslation: CGFloat,
        from detent: TravelJournalPanelDetent,
        containerHeight: CGFloat,
        mapPeek: CGFloat,
        compactFraction: CGFloat = compactHeightFraction,
        compactFloor: CGFloat = compactMinimum,
        expandedFraction: CGFloat = expandedHeightFraction
    ) -> TravelJournalPanelDetent {
        let compact = compactHeight(
            containerHeight: containerHeight,
            fraction: compactFraction,
            minimum: compactFloor
        )
        let expanded = expandedHeight(
            containerHeight: containerHeight,
            mapPeek: mapPeek,
            fraction: expandedFraction
        )
        let base = height(
            for: detent,
            containerHeight: containerHeight,
            mapPeek: mapPeek,
            compactFraction: compactFraction,
            compactFloor: compactFloor,
            expandedFraction: expandedFraction
        )
        let projected = clampedHeight(base - predictedTranslation, compact: compact, expanded: expanded)
        let mid = (compact + expanded) / 2
        if predictedTranslation < -240 { return .expanded }
        if predictedTranslation > 240 { return .compact }
        return projected >= mid ? .expanded : .compact
    }
}

/// iPad travel card in the bottom-trailing corner.
enum TravelJournalPadCardMetrics {
    /// Share of the screen width.
    static let widthFraction: CGFloat = 0.44
    /// Portrait open height, as a share of the space under the top chrome.
    static let portraitOpenFraction: CGFloat = 0.48

    static func width(screenWidth: CGFloat) -> CGFloat {
        screenWidth * widthFraction
    }

    /// Landscape reaches the middle of the page. Portrait stays under half the open span.
    static func expandedHeight(
        pageHeight: CGFloat,
        openSpan: CGFloat,
        compact: CGFloat,
        landscape: Bool,
        bottomInset: CGFloat
    ) -> CGFloat {
        let raw = landscape
            ? pageHeight / 2 - bottomInset
            : openSpan * portraitOpenFraction
        return max(compact + 1, raw)
    }
}
/// Split landscape frames the route in the trailing pane. A bottom sheet still
/// shortens the phone and the narrow landscape card.
enum TravelJournalMapFit {
    static func padding(
        style: TripDetailStyle,
        mapExpanded: Bool,
        mapSize: CGSize,
        topChrome: CGFloat,
        bottomChrome: CGFloat,
        sheetHeight: CGFloat,
        trailingCover: CGFloat,
        homeIndicator: CGFloat,
        coverCardWidth: CGFloat = 0,
        coverCardHeight: CGFloat = 0,
        coverCardIsTrailing: Bool = true
    ) -> UIEdgeInsets {
        if coverCardWidth > 0, !mapExpanded {
            let horizontal = max(mapSize.width * 0.06, 16)
            let cardSide = coverCardWidth + GlassTokens.TravelCornerCardMetrics.tabGap
            let top = max(topChrome, 54)
            let bottom = max(coverCardHeight, 0) + GlassTokens.panelHorizontalInset + max(homeIndicator, 12)
            let leading = horizontal + (coverCardIsTrailing ? 0 : cardSide)
            let trailing = horizontal + (coverCardIsTrailing ? cardSide : 0) + max(trailingCover, 0)
            return UIEdgeInsets(top: top, left: leading, bottom: bottom, right: trailing)
        }
        if style == .split, !mapExpanded {
            return TripDetailMapFraming.edgeInsets(
                TripDetailMapFraming.Input(
                    posture: .duoSplit,
                    mapSize: mapSize,
                    topChrome: topChrome,
                    bottomCardHeight: 0,
                    trailingCover: trailingCover,
                    leadingInset: 0,
                    homeIndicator: homeIndicator
                )
            )
        }
        let horizontal = max(mapSize.width * 0.06, 16)
        if mapExpanded {
            let top = max(topChrome, 96)
            let bottom = max(bottomChrome, 83) + 16
            return UIEdgeInsets(top: top, left: horizontal, bottom: bottom, right: horizontal)
        }
        let top = max(topChrome, 96)
        let bottom = max(sheetHeight, 0) + 24
        return UIEdgeInsets(top: top, left: horizontal, bottom: bottom, right: horizontal)
    }
}

struct TravelJournalDetailView: View {
    @Bindable var journal: TravelJournal
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented
    @Query private var places: [SavedPlace]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedTripID: UUID?
    /// Background routes. Rebuilt only when the members, palette, or scheme change.
    @State private var routeModel: TravelJournalRouteModel = .empty
    /// Full display samples per member, kept so a selection never reloads every route.
    @State private var routeSamples: [UUID: [[RouteSample]]] = [:]
    @State private var selectedRoute: TravelJournalSelectedRoute?
    @State private var selectedFallbackColor: UIColor = .systemBlue
    /// Bounds the camera frames: the selected route, or every route.
    @State private var fitRect: MKMapRect = .null
    @State private var fitRequest: TravelJournalMapFitRequest?
    @State private var fitVersion = 0
    /// Members, newest first. Cached so drags and re-renders do not sort the journal again.
    @State private var memberTrips: [Trip] = []
    @State private var memberDayGroups: [TravelJournalDayGroup] = []
    @State private var cachedWindowInsets: UIEdgeInsets?
    @State private var isMapExpanded = false
    @State private var claimedBareHeader = false
    @State private var isMapExpandTransitioning = false
    @State private var refitAfterTransition = false
    @State private var panelDetent: TravelJournalPanelDetent = .compact
    /// Live grabber drag. Read only by the sheet frame, so a drag never re-renders this view.
    @State private var drag = TravelJournalDragBox()
    @State private var panelRisen = false
    @State private var editorDraft: TravelJournalEditorDraft?
    @State private var mapStyleOverride: TripDetailMapStyle?
    @State private var mapViewportSize: CGSize = CGSize(width: 390, height: 844)
    @State private var mapTopChromePoints: CGFloat = 96
    @State private var mapBottomChromePoints: CGFloat = 83
    @State private var mapTrailingInset: CGFloat = 0
    @State private var mapHomeIndicator: CGFloat = 0
    @State private var mapRefitTask: Task<Void, Never>?
    @Environment(\.milehoundLayout) private var layout
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var cornerCardExpanded = false
    @State private var coverCardMeasuredHeight: CGFloat = 0
    @State private var floatingCardMeasuredHeight: CGFloat = 0
    @State private var floatingExpandedLimit: CGFloat = 0
    @State private var coverExpandedLimit: CGFloat = 0
    @State private var coverHeaderBottom: CGFloat?

    private var members: [Trip] { memberTrips }

    private func refreshMembers() {
        let trips = journal.trips.filter { $0.endedAt != nil }.sorted { $0.startedAt > $1.startedAt }
        memberTrips = trips
        memberDayGroups = TravelJournalDayGroup.groups(for: trips)
    }

    private var routeKey: TravelJournalRouteKey {
        TravelJournalRouteKey(
            journalID: journal.id,
            tripCount: journal.tripCount,
            memberCount: memberTrips.count,
            scheme: colorScheme,
            palette: AppSettings.shared.shellPalette.rawValue
        )
    }

    private var mapStyle: TripDetailMapStyle {
        mapStyleOverride ?? .matching(colorScheme)
    }

    private var panelVisible: Bool { panelRisen && !isMapExpanded }

    /// The split column already leads with the travel title.
    private var showsNavTitle: Bool { layout.tripDetailStyle != .split }

    var body: some View {
        mapRoot
            .ignoresSafeArea(edges: .bottom)
            .glassNavigationChrome()
            .glassMapTopEdgeHidden()
            .onAppear {
                guard !claimedBareHeader else { return }
                claimedBareHeader = true
                SideColumnChromeState.shared.setMapDetailBareHeader(true)
            }
            .onDisappear {
                guard claimedBareHeader else { return }
                claimedBareHeader = false
                SideColumnChromeState.shared.setMapDetailBareHeader(false)
            }
            .navigationTitle(showsNavTitle ? journal.title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .mapDetailGlassBack(
                isPushed: isPresented,
                identifier: "journalDetail.back",
                action: popJournalDetail
            )
            .toolbar {
                if showsNavTitle {
                    GlassToolbarNavTitleItem(title: journal.title)
                }
                mapExpandToolbar
            }
            .sheet(item: $editorDraft) { draft in
                TravelJournalEditorSheet(draft: draft)
            }
            .task(id: journal.id) {
                await playPanelEntrance()
            }
            .onChange(of: journal.tripCount) { _, _ in
                refreshMembers()
            }
            .task(id: routeKey) {
                await loadBackgroundRoutes()
            }
            .task(id: SelectionKey(tripID: selectedTripID, modelKey: routeModel.key)) {
                await updateSelection()
            }
            .onChange(of: panelDetent) { _, _ in
                scheduleMapRefit(delayMilliseconds: 120)
            }
            .onChange(of: cornerCardExpanded) { _, _ in
                scheduleMapRefit(delayMilliseconds: 120)
            }
    }

    /// Pops this travel off `tripsPath`. `dismiss()` on a landscape detail can tear down
    /// the window instead of the page.
    private func popJournalDetail() {
        let tabs = TabSelection.shared
        guard !tabs.tripsPath.isEmpty else {
            dismiss()
            return
        }
        tabs.tripsPath.removeLast()
    }

    private var mapRoot: some View {
        ZStack {
            AtmosphericBackground()
            GeometryReader { geometry in
                mapAndPanel(in: geometry)
            }
        }
    }

    private var mapExpandIconName: String {
        isMapExpanded
            ? "arrow.down.right.and.arrow.up.left"
            : "arrow.up.left.and.arrow.down.right"
    }

    private var mapExpandAccessibilityLabel: String {
        isMapExpanded
            ? L10n.string("journal.map.collapse")
            : L10n.string("journal.map.expand")
    }

    /// iPad and the narrow landscape card grow and shrink from the grabber.
    /// The corner control only covered that same motion.
    private var showsMapExpandButton: Bool {
        layout.tripDetailStyle != .floatingPanel
    }

    @ToolbarContentBuilder
    private var mapExpandToolbar: some ToolbarContent {
        if showsMapExpandButton {
            ToolbarItem(placement: .topBarTrailing) {
                GlassToolbarCircleButton(
                    systemName: mapExpandIconName,
                    action: toggleMapExpanded
                )
                .accessibilityLabel(mapExpandAccessibilityLabel)
            }
            .hideSharedToolbarBackgroundIfAvailable()
        }
    }

    @ViewBuilder
    private func mapAndPanel(in geometry: GeometryProxy) -> some View {
        let mapPeek = mapTopChromePoints + 24
        let panelHeight = restingPanelHeight(
            containerHeight: geometry.size.height,
            mapPeek: mapPeek
        )
        if layout.tripDetailStyle == .split {
            if isMapExpanded {
                journalMap
                    .ignoresSafeArea()
                    .background { mapSizeReader }
            } else {
                MilehoundPaneSplit(
                    leadingFillsVertically: true,
                    focusFillsVertically: true,
                    focusBleedsTrailing: true
                ) {
                    journalColumn(in: geometry)
                } focus: {
                    journalMap
                        .ignoresSafeArea()
                        .background { mapSizeReader }
                }
            }
        } else if layout.isClosedCoverLandscape {
            coverCornerMap(in: geometry)
        } else if layout.tripDetailStyle == .floatingPanel {
            pullUpJournalSheet(in: geometry, cardWidth: GlassTokens.floatingPanelWidth)
        } else if layout.tripDetailStyle == .stacked {
            pullUpJournalSheet(in: geometry, cardWidth: nil)
        } else {
            ZStack(alignment: .bottom) {
                journalMap
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                editPanel(
                    height: panelHeight,
                    mapPeek: mapPeek,
                    containerHeight: geometry.size.height,
                    leadingInset: sheetLeadingInset(in: geometry)
                )
            }
            .onAppear {
                refreshMapChromeInsets(from: geometry)
            }
            .onChange(of: geometry.size) { _, _ in
                refreshMapChromeInsets(from: geometry)
                scheduleMapRefit(animated: false)
            }
        }
    }

    private var journalMap: some View {
        TravelJournalMapKitView(
            style: mapStyle,
            model: routeModel,
            bucketColors: bucketUIColors,
            colorsKey: colorsKey,
            selected: selectedRoute,
            selectedFallbackColor: selectedFallbackColor,
            fit: fitRequest
        )
        .equatable()
        .glassMapTopEdgeHidden()
    }

    private var bucketColors: [Color] {
        StatsChartTheme.sliceColors(
            durationStyle: false,
            palette: AppSettings.shared.shellPalette,
            scheme: colorScheme
        )
    }

    private var bucketUIColors: [UIColor] {
        bucketColors.map { UIColor($0) }
    }

    private var colorsKey: String {
        "\(AppSettings.shared.shellPalette.rawValue)-\(colorScheme == .dark ? "dark" : "light")"
    }



    /// Closed cover, landscape. Same pull-up sheet as the phone, at the corner width.
    /// It arrives as the summary. Pulling the grabber up lists the trips and can fill the screen.
    private func coverCornerMap(in geometry: GeometryProxy) -> some View {
        let anchorsTrailing = layoutDirection != .rightToLeft
        let width = GlassTokens.TravelCornerCardMetrics.compactWidth(screenWidth: geometry.size.width)
        let safe = geometry.safeAreaInsets
        // The card ends on the home-indicator inset, level with the bottom of the punch hole
        // under the side tab. With the camera at the top, it ends level with the side tab.
        let homeInset = max(safe.bottom, windowSafeInsets.bottom, 12)
        let bottomInset: CGFloat = {
            let chrome = SideColumnChromeState.shared
            guard let icons = chrome.tabBarFrame,
                  SideColumnChromeResolver.isSideTabBar(icons) else { return homeInset }
            let tab = chrome.sidePillFrame ?? icons
            let tabGap = geometry.frame(in: .global).maxY - tab.maxY
            guard tabGap > 0 else { return homeInset }
            return min(homeInset, tabGap)
        }()
        // Expanded stops just under the navigation bar. The bar is measured in the window,
        // because this reader's top inset does not match where the bar ends on the cover.
        let headerBottom = coverHeaderBottom.map { max($0 - geometry.frame(in: .global).minY, 0) } ?? safe.top
        let topLimit = headerBottom + 8
        let compactCard = coverCompactHeight
        let expandedHeight = max(compactCard + 1, geometry.size.height - topLimit - bottomInset)
        let base = cornerCardExpanded ? expandedHeight : compactCard
        let card = TravelJournalLiveHeight(
            drag: drag,
            base: base,
            lower: compactCard - TravelJournalPanelLayout.rubberBand,
            upper: expandedHeight + TravelJournalPanelLayout.rubberBand,
            width: width
        ) {
            coverCornerCard
        }
            .padding(.bottom, bottomInset)
            .padding(.trailing, anchorsTrailing ? GlassTokens.TravelCornerCardMetrics.tabGap : 0)
            .padding(.leading, anchorsTrailing ? 0 : GlassTokens.TravelCornerCardMetrics.tabGap)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: anchorsTrailing ? .bottomTrailing : .bottomLeading)
            .offset(y: panelRisen ? 0 : 28)
            .opacity(panelRisen && !isMapExpanded ? 1 : 0)
            .animation(reduceMotion ? nil : MilehoundMotion.sheetRise, value: panelRisen)
            .animation(reduceMotion ? nil : MilehoundMotion.sheetRise, value: cornerCardExpanded)
            .animation(reduceMotion ? nil : mapExpandAnimation, value: isMapExpanded)
            .allowsHitTesting(panelVisible && !isMapExpanded)

        return ZStack {
            journalMap
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { mapSizeReader }
            card
        }
        .onAppear {
            coverExpandedLimit = expandedHeight
            refreshMapChromeInsets(from: geometry)
            measureCoverHeader()
        }
        .onChange(of: geometry.size) { _, _ in
            coverExpandedLimit = expandedHeight
            refreshMapChromeInsets(from: geometry)
            scheduleMapRefit(animated: false)
            measureCoverHeader()
        }
        .onChange(of: expandedHeight) { _, height in
            coverExpandedLimit = height
        }
    }

    /// Bottom of the visible navigation bar, in window coordinates. Read again after
    /// the bar settles from a rotation.
    private func measureCoverHeader() {
        coverHeaderBottom = visibleNavigationBarBottom() ?? coverHeaderBottom
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            if let bottom = visibleNavigationBarBottom() {
                coverHeaderBottom = bottom
            }
        }
    }

    private func visibleNavigationBarBottom() -> CGFloat? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        guard let window else { return nil }
        var bottom: CGFloat?
        func walk(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let bar = view as? UINavigationBar {
                let frame = bar.convert(bar.bounds, to: window)
                if frame.height > 1, frame.intersects(window.bounds) {
                    bottom = max(bottom ?? 0, frame.maxY)
                }
                return
            }
            for subview in view.subviews {
                walk(subview)
            }
        }
        walk(window)
        return bottom
    }

    private var coverCornerCard: some View {
        let mode: TravelJournalCornerMode = cornerCardExpanded ? .expanded : .compact
        return TravelJournalEditPanel(
            journal: journal,
            trips: members,
            dayGroups: memberDayGroups,
            selectedTripID: selectedTripID,
            places: places,
            restHeight: 0,
            isExpanded: cornerCardExpanded,
            cornerMode: mode,
            reduceMotion: reduceMotion,
            onSelectTrip: { selectedTripID = $0 },
            onOpenTrip: { TabSelection.shared.appendTrip($0) },
            onRemoveTrip: removeFromJournal,
            onEdit: { editorDraft = .edit(journal) },
            onToggleExpanded: toggleCornerCard,
            onGrabberDragChanged: { [drag] translation in
                drag.translation = translation
            },
            onGrabberDragEnded: { predicted in
                snapCornerCard(predictedTranslation: predicted)
            },
            onCornerSummaryHeight: noteCoverCardHeight
        )
        .background {
            AtmosphericBackground(style: .lightweight)
        }
        .clipShape(RoundedRectangle(cornerRadius: GlassTokens.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("journal.cornerCard")
    }

    /// The compact card is the grabber and summary only, never the expanded height.
    private var coverCompactHeight: CGFloat {
        coverCardMeasuredHeight > 0 ? coverCardMeasuredHeight : 148
    }

    /// Records the summary height. Expanded, the summary unwraps the title and note,
    /// so that taller height must not become the compact height.
    private func noteCoverCardHeight(_ height: CGFloat) {
        guard !cornerCardExpanded, height > 0 else { return }
        guard abs(height - coverCardMeasuredHeight) > 1 else { return }
        coverCardMeasuredHeight = height
        scheduleMapRefit(delayMilliseconds: 80)
    }

    private func toggleCornerCard() {
        MilehoundHaptics.selection()
        withAnimation(reduceMotion ? nil : MilehoundMotion.sheetRise) {
            cornerCardExpanded.toggle()
            drag.translation = 0
        }
    }

    private func snapCornerCard(predictedTranslation: CGFloat) {
        let compact = coverCompactHeight
        let expanded = max(coverExpandedLimit, compact + 1)
        let base = cornerCardExpanded ? expanded : compact
        let projected = min(max(base - predictedTranslation, compact), expanded)
        let mid = (compact + expanded) / 2
        let next: Bool
        if predictedTranslation < -240 {
            next = true
        } else if predictedTranslation > 240 {
            next = false
        } else {
            next = projected >= mid
        }
        if next != cornerCardExpanded {
            MilehoundHaptics.selection()
        }
        withAnimation(reduceMotion ? nil : MilehoundMotion.sheetRise) {
            cornerCardExpanded = next
            drag.translation = 0
        }
    }

    /// iPad keeps the card in the bottom-trailing corner, 44% of the screen width.
    /// Portrait opens to 48% of the screen height. Landscape opens until the card
    /// top meets the middle of the page. A narrow landscape phone keeps the trailing width.
    /// The card starts as the summary. Pulling the grabber up lists the trips.
    private func pullUpJournalSheet(in geometry: GeometryProxy, cardWidth: CGFloat?) -> some View {
        let anchorsTrailing = layoutDirection != .rightToLeft
        let padCorner = layout.layoutClass == .pad
        let bottomInset = max(geometry.safeAreaInsets.bottom, windowSafeInsets.bottom, 12)
        let topLimit = max(geometry.safeAreaInsets.top, windowSafeInsets.top, 54) + 8
        let compactCard = floatingCompactHeight
        let openSpan = max(compactCard + 1, geometry.size.height - topLimit - bottomInset - 12)
        let expandedHeight: CGFloat = if padCorner {
            TravelJournalPadCardMetrics.expandedHeight(
                pageHeight: geometry.size.height,
                openSpan: openSpan,
                compact: compactCard,
                landscape: layout.isLandscape,
                bottomInset: bottomInset
            )
        } else {
            openSpan
        }
        let resolvedWidth = padCorner
            ? TravelJournalPadCardMetrics.width(screenWidth: geometry.size.width)
            : cardWidth
        let expanded = panelDetent == .expanded
        let base = expanded ? expandedHeight : compactCard
        let alignment: Alignment = resolvedWidth == nil
            ? .bottom
            : (anchorsTrailing ? .bottomTrailing : .bottomLeading)
        let card = TravelJournalLiveHeight(
            drag: drag,
            base: base,
            lower: compactCard - TravelJournalPanelLayout.rubberBand,
            upper: expandedHeight + TravelJournalPanelLayout.rubberBand,
            width: resolvedWidth
        ) {
            floatingJournalCard
                .frame(maxWidth: resolvedWidth == nil ? .infinity : nil, alignment: .top)
        }
            .padding(.bottom, bottomInset)
            .padding(.horizontal, resolvedWidth == nil ? 16 : 0)
            .padding(.trailing, resolvedWidth != nil && anchorsTrailing ? 16 : 0)
            .padding(.leading, resolvedWidth != nil && !anchorsTrailing ? 16 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .offset(y: panelRisen ? 0 : 28)
            .opacity(panelVisible ? 1 : 0)
            .animation(reduceMotion ? nil : MilehoundMotion.sheetRise, value: panelRisen)
            .animation(reduceMotion ? nil : MilehoundMotion.sheetRise, value: panelDetent)
            .allowsHitTesting(panelVisible)

        return ZStack {
            journalMap
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { mapSizeReader }
            card
        }
        .onAppear {
            floatingExpandedLimit = expandedHeight
            refreshMapChromeInsets(from: geometry)
        }
        .onChange(of: geometry.size) { _, _ in
            floatingExpandedLimit = expandedHeight
            refreshMapChromeInsets(from: geometry)
            scheduleMapRefit(animated: false)
        }
        .onChange(of: expandedHeight) { _, height in
            floatingExpandedLimit = height
        }
    }

    private var floatingCompactHeight: CGFloat {
        floatingCardMeasuredHeight > 0 ? floatingCardMeasuredHeight : 168
    }

    private var floatingJournalCard: some View {
        let expanded = panelDetent == .expanded
        let mode: TravelJournalCornerMode = expanded ? .expanded : .compact
        return TravelJournalEditPanel(
            journal: journal,
            trips: members,
            dayGroups: memberDayGroups,
            selectedTripID: selectedTripID,
            places: places,
            restHeight: 0,
            isExpanded: expanded,
            cornerMode: mode,
            reduceMotion: reduceMotion,
            onSelectTrip: { selectedTripID = $0 },
            onOpenTrip: { TabSelection.shared.appendTrip($0) },
            onRemoveTrip: removeFromJournal,
            onEdit: { editorDraft = .edit(journal) },
            onToggleExpanded: { togglePanelDetent() },
            onGrabberDragChanged: { [drag] translation in
                drag.translation = translation
            },
            onGrabberDragEnded: { predicted in
                snapFloatingCard(predictedTranslation: predicted)
            },
            onCornerSummaryHeight: noteFloatingCardHeight
        )
        .background {
            AtmosphericBackground(style: .lightweight)
        }
        .clipShape(RoundedRectangle(cornerRadius: GlassTokens.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("journal.floatingCard")
    }

    private func noteFloatingCardHeight(_ height: CGFloat) {
        guard panelDetent == .compact, height > 0 else { return }
        guard abs(height - floatingCardMeasuredHeight) > 1 else { return }
        floatingCardMeasuredHeight = height
        scheduleMapRefit(delayMilliseconds: 80)
    }

    private func snapFloatingCard(predictedTranslation: CGFloat) {
        let compact = floatingCompactHeight
        let expanded = max(floatingExpandedLimit, compact + 1)
        let base = panelDetent == .expanded ? expanded : compact
        let projected = min(max(base - predictedTranslation, compact), expanded)
        let mid = (compact + expanded) / 2
        let next: TravelJournalPanelDetent
        if predictedTranslation < -240 {
            next = .expanded
        } else if predictedTranslation > 240 {
            next = .compact
        } else {
            next = projected >= mid ? .expanded : .compact
        }
        if next != panelDetent {
            MilehoundHaptics.selection()
        }
        withAnimation(reduceMotion ? nil : MilehoundMotion.sheetRise) {
            panelDetent = next
            drag.translation = 0
        }
    }

    /// Leading pane on the wide landscape book. One atmosphere, trips open, no sheet plate.
    private func journalColumn(in geometry: GeometryProxy) -> some View {
        let measuredTop = max(geometry.safeAreaInsets.top, windowSafeInsets.top)
        // Landscape puts the island on the side, so the top inset can be 0 while the
        // inline bar still covers the first row once the pane fills the screen.
        let top = measuredTop + (measuredTop > 20 ? 8 : 44)
        let bottom = max(geometry.safeAreaInsets.bottom, windowSafeInsets.bottom, 12) + 12
        return TravelJournalEditPanel(
            journal: journal,
            trips: members,
            dayGroups: memberDayGroups,
            selectedTripID: selectedTripID,
            places: places,
            restHeight: geometry.size.height,
            isExpanded: true,
            fillsColumn: true,
            columnTopInset: top,
            columnBottomInset: bottom,
            reduceMotion: reduceMotion,
            onSelectTrip: { selectedTripID = $0 },
            onOpenTrip: { TabSelection.shared.appendTrip($0) },
            onRemoveTrip: removeFromJournal,
            onEdit: { editorDraft = .edit(journal) },
            onToggleExpanded: {},
            onGrabberDragChanged: { _ in },
            onGrabberDragEnded: { _ in }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var mapSizeReader: some View {
        GeometryReader { geo in
            Color.clear
                .onAppear { noteJournalMap(geo) }
                .onChange(of: geo.size) { _, _ in
                    noteJournalMap(geo)
                }
        }
        .allowsHitTesting(false)
    }

    /// Side-tab column on this Duo sheet. The leading gap copies that trailing inset.
    private func sheetLeadingInset(in geometry: GeometryProxy) -> CGFloat {
        let trailing = MilehoundSideTabGap.trailing(in: geometry, layoutDirection: layoutDirection)
        return layout.duoSheetLeadingInset(matchingTrailingSafeArea: trailing)
    }

    private func editPanel(
        height: CGFloat,
        mapPeek: CGFloat,
        containerHeight: CGFloat,
        embedded: Bool = false,
        leadingInset: CGFloat = 0
    ) -> some View {
        let resolvedLeading = embedded ? 0 : leadingInset
        let bounds = panelBounds(containerHeight: containerHeight, mapPeek: mapPeek)
        return HStack(alignment: .bottom, spacing: 0) {
            if resolvedLeading > 0 {
                Color.clear
                    .frame(width: resolvedLeading, height: 0)
                    .allowsHitTesting(false)
            }
            TravelJournalLiveHeight(
                drag: drag,
                base: height,
                lower: bounds.compact - TravelJournalPanelLayout.rubberBand,
                upper: bounds.expanded + TravelJournalPanelLayout.rubberBand,
                width: nil
            ) {
            TravelJournalEditPanel(
                journal: journal,
                trips: members,
                dayGroups: memberDayGroups,
                selectedTripID: selectedTripID,
                places: places,
                restHeight: 0,
                isExpanded: panelDetent == .expanded,
                reduceMotion: reduceMotion,
                onSelectTrip: { selectedTripID = $0 },
                onOpenTrip: { TabSelection.shared.appendTrip($0) },
                onRemoveTrip: removeFromJournal,
                onEdit: { editorDraft = .edit(journal) },
                onToggleExpanded: { togglePanelDetent() },
                onGrabberDragChanged: { [drag] translation in
                    drag.translation = translation
                },
                onGrabberDragEnded: { predicted in
                    snapPanel(
                        predictedTranslation: predicted,
                        containerHeight: containerHeight,
                        mapPeek: mapPeek
                    )
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background {
                AtmosphericBackground(style: .lightweight)
            }
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: embedded ? GlassTokens.cardRadius : 18,
                    bottomLeadingRadius: embedded ? GlassTokens.cardRadius : (resolvedLeading > 0 ? 18 : 0),
                    bottomTrailingRadius: embedded ? GlassTokens.cardRadius : (resolvedLeading > 0 ? 18 : 0),
                    topTrailingRadius: embedded ? GlassTokens.cardRadius : 18,
                    style: .continuous
                )
            )
            }
        }
        .offset(y: embedded || panelVisible ? 0 : height + 24)
        .opacity(embedded || panelVisible ? 1 : 0)
        .animation(reduceMotion ? nil : MilehoundMotion.sheetRise, value: panelRisen)
        .animation(reduceMotion ? nil : mapExpandAnimation, value: isMapExpanded)
        .allowsHitTesting(embedded || panelVisible)
    }

    private var mapExpandAnimation: Animation {
        isMapExpanded ? MilehoundMotion.mapExpand : MilehoundMotion.mapCollapse
    }

    @MainActor
    private func playPanelEntrance() async {
        panelRisen = false
        panelDetent = .compact
        drag.translation = 0
        refreshMembers()
        // The sheet rises at once. Routes load beside it (`loadBackgroundRoutes`).
        await Task.yield()
        withAnimation(reduceMotion ? nil : MilehoundMotion.sheetRise) {
            panelRisen = true
        }
        scheduleMapRefit(delayMilliseconds: 80)
    }

    /// Upright Duo, open or the closed cover. The pulled-up list stops at half the page.
    private var pinsTravelSheetToDuo: Bool {
        layout.isClosedCoverPortrait
            || (layout.layoutClass == .duoOpen && layout.tripDetailStyle == .overlay)
    }

    /// Upright Duo card was a tall phone sheet, so the summary sat on a large empty band.
    private var duoCompactFraction: CGFloat {
        pinsTravelSheetToDuo ? 0.24 : TravelJournalPanelLayout.compactHeightFraction
    }

    /// Pulled-up travel sheet on the upright Duo. Half the window, not the phone's 0.72.
    private var duoExpandedFraction: CGFloat {
        pinsTravelSheetToDuo ? 0.5 : TravelJournalPanelLayout.expandedHeightFraction
    }

    private var duoCompactFloor: CGFloat {
        pinsTravelSheetToDuo ? 220 : TravelJournalPanelLayout.compactMinimum
    }

    /// Sheet height at rest. The live drag is added by `TravelJournalLiveHeight`.
    private func restingPanelHeight(containerHeight: CGFloat, mapPeek: CGFloat) -> CGFloat {
        TravelJournalPanelLayout.height(
            for: panelDetent,
            containerHeight: containerHeight,
            mapPeek: mapPeek,
            compactFraction: duoCompactFraction,
            compactFloor: duoCompactFloor,
            expandedFraction: duoExpandedFraction
        )
    }

    private func panelBounds(containerHeight: CGFloat, mapPeek: CGFloat) -> (compact: CGFloat, expanded: CGFloat) {
        let compact = TravelJournalPanelLayout.compactHeight(
            containerHeight: containerHeight,
            fraction: duoCompactFraction,
            minimum: duoCompactFloor
        )
        let expanded = TravelJournalPanelLayout.expandedHeight(
            containerHeight: containerHeight,
            mapPeek: mapPeek,
            fraction: duoExpandedFraction
        )
        return (compact, expanded)
    }

    private func togglePanelDetent() {
        MilehoundHaptics.selection()
        withAnimation(reduceMotion ? nil : MilehoundMotion.sheetRise) {
            panelDetent = panelDetent == .compact ? .expanded : .compact
            drag.translation = 0
        }
    }

    private func snapPanel(
        predictedTranslation: CGFloat,
        containerHeight: CGFloat,
        mapPeek: CGFloat
    ) {
        let next = TravelJournalPanelLayout.snappedDetent(
            predictedTranslation: predictedTranslation,
            from: panelDetent,
            containerHeight: containerHeight,
            mapPeek: mapPeek,
            compactFraction: duoCompactFraction,
            compactFloor: duoCompactFloor,
            expandedFraction: duoExpandedFraction
        )
        if next != panelDetent {
            MilehoundHaptics.selection()
        }
        withAnimation(reduceMotion ? nil : MilehoundMotion.sheetRise) {
            panelDetent = next
            drag.translation = 0
        }
    }

    private func toggleMapExpanded() {
        let expanding = !isMapExpanded
        MilehoundHaptics.selection()
        let motion = expanding ? MilehoundMotion.mapExpand : MilehoundMotion.mapCollapse
        if reduceMotion {
            isMapExpandTransitioning = false
            isMapExpanded = expanding
            scheduleMapRefit(delayMilliseconds: 40)
            return
        }
        isMapExpandTransitioning = true
        refitAfterTransition = false
        withAnimation(motion) {
            isMapExpanded = expanding
        }
        // One camera move for the whole transition. Size changes while the panel moves
        // are held back and settled once it stops, so two animations never overlap.
        scheduleMapRefit(delayMilliseconds: 40, duringTransition: true)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(expanding ? 1400 : 1100))
            isMapExpandTransitioning = false
            if refitAfterTransition {
                refitAfterTransition = false
                scheduleMapRefit(delayMilliseconds: 0)
            }
        }
    }

    private func removeFromJournal(_ trip: Trip) {
        TravelJournalTotals.assign(trip: trip, to: nil, in: modelContext)
        if selectedTripID == trip.id {
            selectedTripID = nil
        }
        try? modelContext.save()
        ToastPresenter.shared.show(.deleted)
    }

    /// Most route files read at once. Cache hits return at once; misses decode off the main actor.
    private static let maxConcurrentPathLoads = 8

    /// Loads every member path once, in parallel, and builds the colored background off the
    /// main actor. Runs again only when `routeKey` changes; a newer run cancels this one.
    private func loadBackgroundRoutes() async {
        let trips = members
        guard !trips.isEmpty else {
            routeSamples = [:]
            routeModel = .empty
            selectedRoute = nil
            fitRect = .null
            return
        }
        let requests = trips.map { TravelJournalPathRequest(id: $0.id, fingerprint: .make(from: $0)) }
        let samples = await Self.loadPaths(requests, container: modelContext.container)
        guard !Task.isCancelled else { return }

        let inputs: [TravelJournalRouteInput] = trips.compactMap { trip in
            guard let pieces = samples[trip.id] else { return nil }
            return TravelJournalRouteInput(id: trip.id, coordinates: pieces.flatMap { $0.map(\.coordinate) })
        }
        let colorCount = bucketColors.count
        let suffix = colorsKey
        let model = await Task.detached(priority: .userInitiated) {
            TravelJournalMapBudget.buildModel(routes: inputs, colorCount: colorCount, keySuffix: suffix)
        }.value
        guard !Task.isCancelled else { return }

        routeSamples = samples
        routeModel = model
        // Setting both here starts one selection pass with the final values.
        if selectedTripID == nil {
            selectedTripID = model.orderedIDs.first
        }
    }

    /// Loads paths in batches of `maxConcurrentPathLoads`. The cache is main-actor bound and
    /// does its disk reads and builds off the main actor, so a batch overlaps that work.
    @MainActor
    private static func loadPaths(
        _ requests: [TravelJournalPathRequest],
        container: ModelContainer
    ) async -> [UUID: [[RouteSample]]] {
        var result: [UUID: [[RouteSample]]] = [:]
        var start = 0
        while start < requests.count, !Task.isCancelled {
            let end = min(start + maxConcurrentPathLoads, requests.count)
            let batch = requests[start..<end].map { request in
                (request.id, Task { @MainActor in
                    await TripRoutePathCache.shared.path(
                        tripID: request.id,
                        fingerprint: request.fingerprint,
                        container: container
                    )
                })
            }
            for (id, task) in batch {
                let path = await task.value
                if path.contains(where: { $0.count >= 2 }) {
                    result[id] = path
                }
            }
            start = end
        }
        return result
    }

    /// Selection only swaps the highlighted route and the camera. The background stays.
    private func updateSelection() async {
        let hadRoute = selectedRoute != nil
        guard !routeModel.isEmpty else {
            selectedRoute = nil
            return
        }
        guard let id = selectedTripID,
              let pieces = routeSamples[id],
              let rect = routeModel.rects[id]
        else {
            selectedRoute = nil
            fitRect = routeModel.unionRect
            applyFittedCamera(animated: hadRoute)
            return
        }
        let segments = SpeedColoredSegmentBuilder.build(pieces: pieces)
        guard !Task.isCancelled else { return }
        let colorIndex = TravelJournalMapBudget.colorIndices(
            for: routeModel.orderedIDs,
            colorCount: bucketColors.count
        )[id] ?? 0
        selectedFallbackColor = UIColor(bucketColors[colorIndex % max(bucketColors.count, 1)])
        selectedRoute = TravelJournalSelectedRoute(
            tripID: id,
            segments: segments,
            fallback: pieces.flatMap { $0.map(\.coordinate) }
        )
        fitRect = rect
        applyFittedCamera(animated: hadRoute)
    }

    private func noteJournalMap(_ geo: GeometryProxy) {
        guard geo.size.width > 1, geo.size.height > 1 else { return }
        let previous = mapViewportSize
        mapViewportSize = geo.size
        cachedWindowInsets = Self.readWindowSafeInsets()
        let window = windowSafeInsets
        let topSafe = max(geo.safeAreaInsets.top, window.top)
        mapTopChromePoints = topSafe + 44
        mapBottomChromePoints = max(geo.safeAreaInsets.bottom, window.bottom, 12)
        mapTrailingInset = MilehoundSideTabGap.trailing(in: geo, layoutDirection: layoutDirection)
        mapHomeIndicator = max(geo.safeAreaInsets.bottom, window.bottom, 12)
        let changed = abs(previous.width - geo.size.width) > 1
            || abs(previous.height - geo.size.height) > 1
        guard changed else { return }
        scheduleMapRefit(animated: false)
    }

    private func refreshMapChromeInsets(from geometry: GeometryProxy) {
        mapViewportSize = geometry.size
        cachedWindowInsets = Self.readWindowSafeInsets()
        let window = windowSafeInsets
        let topSafe = max(geometry.safeAreaInsets.top, window.top, 54)
        mapTopChromePoints = topSafe + 44
        mapBottomChromePoints = max(window.bottom, 34) + 49
    }

    /// Read once per layout change. Scanning every scene's windows on each drag frame was costly.
    private var windowSafeInsets: UIEdgeInsets {
        cachedWindowInsets ?? Self.readWindowSafeInsets()
    }

    private static func readWindowSafeInsets() -> UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let inset = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.safeAreaInsets {
            return inset
        }
        return scenes.flatMap(\.windows).first?.safeAreaInsets
            ?? UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    }

    /// Height of the corner card, so the route centers in the map above it.
    private var coverCardHeightForFit: CGFloat {
        guard layout.isClosedCoverLandscape, !isMapExpanded else { return 0 }
        if cornerCardExpanded { return coverExpandedLimit }
        return coverCompactHeight
    }

    /// Width of the corner card, so the route centers in the map beside it.
    private var coverCardWidthForFit: CGFloat {
        guard layout.isClosedCoverLandscape, !isMapExpanded else { return 0 }
        return GlassTokens.TravelCornerCardMetrics.compactWidth(screenWidth: mapViewportSize.width)
    }

    /// Trailing travel card. On iPad it is the bottom-corner card, 44% of the screen width.
    private var floatingCardWidthForFit: CGFloat {
        guard !isMapExpanded else { return 0 }
        if layout.layoutClass == .pad,
           layout.tripDetailStyle == .floatingPanel || layout.tripDetailStyle == .stacked {
            return TravelJournalPadCardMetrics.width(screenWidth: mapViewportSize.width)
        }
        guard layout.tripDetailStyle == .floatingPanel else { return 0 }
        return GlassTokens.floatingPanelWidth
    }

    private var floatingCardHeightForFit: CGFloat {
        guard !isMapExpanded else { return 0 }
        let padCorner = layout.layoutClass == .pad
            && (layout.tripDetailStyle == .floatingPanel || layout.tripDetailStyle == .stacked)
        guard padCorner || layout.tripDetailStyle == .floatingPanel else { return 0 }
        if panelDetent == .expanded {
            return max(floatingExpandedLimit, floatingCompactHeight)
        }
        return floatingCompactHeight
    }

    private func applyFittedCamera(animated: Bool) {
        let pullUpHeight = panelDetent == .expanded
            ? max(floatingExpandedLimit, floatingCompactHeight)
            : floatingCompactHeight
        let sheetHeight = layout.tripDetailStyle == .stacked
            && layout.layoutClass != .pad
            && !isMapExpanded
            ? pullUpHeight
            : TravelJournalPanelLayout.height(
                for: panelDetent,
                containerHeight: mapViewportSize.height,
                mapPeek: mapTopChromePoints + 24,
                compactFraction: duoCompactFraction,
                compactFloor: duoCompactFloor,
                expandedFraction: duoExpandedFraction
            )
        let coverWidth = coverCardWidthForFit > 0 ? coverCardWidthForFit : floatingCardWidthForFit
        let coverHeight = coverCardHeightForFit > 0 ? coverCardHeightForFit : floatingCardHeightForFit
        let padding = TravelJournalMapFit.padding(
            style: layout.tripDetailStyle,
            mapExpanded: isMapExpanded,
            mapSize: mapViewportSize,
            topChrome: mapTopChromePoints,
            bottomChrome: mapBottomChromePoints,
            sheetHeight: sheetHeight,
            trailingCover: mapTrailingInset,
            homeIndicator: mapHomeIndicator,
            coverCardWidth: coverWidth,
            coverCardHeight: coverHeight,
            coverCardIsTrailing: layoutDirection != .rightToLeft
        )
        guard let region = TripDetailViewModel.regionFitting(
            coordinates: TravelJournalMapBudget.corners(of: fitRect),
            mapSize: mapViewportSize,
            edgePadding: padding,
            margin: isMapExpanded ? 1.18 : 1.2
        ) else { return }

        fitVersion += 1
        fitRequest = TravelJournalMapFitRequest(
            version: fitVersion,
            region: region,
            animated: animated && !reduceMotion
        )
    }

    private func scheduleMapRefit(
        animated: Bool = true,
        delayMilliseconds: UInt64 = 160,
        duringTransition: Bool = false
    ) {
        if isMapExpandTransitioning, !duringTransition {
            refitAfterTransition = true
            return
        }
        mapRefitTask?.cancel()
        mapRefitTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            guard !Task.isCancelled else { return }
            applyFittedCamera(animated: animated)
        }
    }
}


extension TravelJournalDetailView {
    /// Selection pass key. Re-runs when the trip changes or the background is rebuilt.
    struct SelectionKey: Equatable {
        let tripID: UUID?
        let modelKey: String
    }
}

/// Background route pass key. Members, palette, and scheme are what the background draws.
struct TravelJournalRouteKey: Equatable {
    let journalID: UUID
    let tripCount: Int
    let memberCount: Int
    let scheme: ColorScheme
    let palette: String
}

struct TravelJournalPathRequest: Sendable {
    let id: UUID
    let fingerprint: TripRoutePathFingerprint
}

/// Live grabber translation. Only `TravelJournalLiveHeight` reads it, so a drag re-renders
/// that frame and nothing else: not the map, not the trip list.
@MainActor
@Observable
final class TravelJournalDragBox {
    var translation: CGFloat = 0
}

/// Applies the rubber-banded drag height to a sheet or card built once by its parent.
struct TravelJournalLiveHeight<Content: View>: View {
    let drag: TravelJournalDragBox
    let base: CGFloat
    let lower: CGFloat
    let upper: CGFloat
    let width: CGFloat?
    let content: Content

    init(
        drag: TravelJournalDragBox,
        base: CGFloat,
        lower: CGFloat,
        upper: CGFloat,
        width: CGFloat?,
        @ViewBuilder content: () -> Content
    ) {
        self.drag = drag
        self.base = base
        self.lower = lower
        self.upper = upper
        self.width = width
        self.content = content()
    }

    static func height(base: CGFloat, translation: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        max(min(max(base - translation, lower), upper), 1)
    }

    var body: some View {
        content.frame(
            width: width,
            height: Self.height(base: base, translation: drag.translation, lower: lower, upper: upper),
            alignment: .top
        )
    }
}
