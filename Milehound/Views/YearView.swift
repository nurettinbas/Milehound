import SwiftData
import SwiftUI

private enum YearListAnchor {
    static let badges = "year.badges.card"
}

enum RecapSection: String, CaseIterable, Hashable, Identifiable {
    case awards
    case badges
    case routes
    case forecast
    case recap
    case explore
    case records
    case fuel

    var id: String { rawValue }

    /// The story leads the tab during the January window; the rest of the year it is not drawn.
    static func order(storyHubVisible: Bool) -> [RecapSection] {
        storyHubVisible ? [.recap, .awards, .badges, .routes, .forecast] : [.awards, .badges, .routes, .forecast]
    }

    /// Every card in screen order, insight cards included. Drives the sticky tracker and the entrance.
    static func screenOrder(storyHubVisible: Bool) -> [RecapSection] {
        let cards: [RecapSection] = [.awards, .explore, .badges, .records, .routes, .fuel, .forecast]
        return storyHubVisible ? [.recap] + cards : cards
    }

    var title: String {
        switch self {
        case .awards: L10n.string("stats.awards.section")
        case .badges: L10n.string("premium.achievements.title")
        case .routes: L10n.string("premium.routes.title")
        case .forecast: L10n.string("premium.forecast.title")
        case .recap: L10n.tabYear
        case .explore: L10n.string("recap.explore.title")
        case .records: L10n.string("recap.records.title")
        case .fuel: L10n.string("recap.fuel.title")
        }
    }
}

/// Last Recap data seen this launch. A return to the tab paints real cards on the first frame
/// (stale-while-revalidate) instead of skeletons, with a shorter entrance.
@MainActor
enum RecapTabSessionCache {
    static var hasEntered = false
    static var achievements: [AchievementDisplay]?
    static var routeAggregates: [FrequentRouteAggregate]?
    static var forecast: MonthCostForecast?
    static var yearAwards: [Int: StatsYearAwardsSnapshot] = [:]
    static var insights: [Int: RecapInsightsSnapshot] = [:]

    /// Year totals for the first card, built off the main actor soon after launch, so the first
    /// visit opens with numbers instead of an empty tab. The visit itself still refreshes them.
    static func prewarm(container: ModelContainer) async {
        let year = Calendar.current.component(.year, from: Date())
        guard RecapInsightReveal.playsMotion, yearAwards[year] == nil else { return }
        let built = await StatsYearAwardsLoader(modelContainer: container)
            .snapshot(for: StatsYearAwardsRequest(storeVersion: 0, year: year))
        if yearAwards[year] == nil { yearAwards[year] = built }
    }
}

struct YearView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable private var settings = AppSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.milehoundLayout) private var layout
    @Bindable private var tabSelection = TabSelection.shared

    @State private var storeVersion = 0
    @State private var earliestTripStart: Date?
    @State private var hasCompletedTrip: Bool?
    @State private var hasExpense: Bool?
    @State private var forecastLoader: MonthCostForecastLoader?
    @State private var forecast: MonthCostForecast = .empty
    @State private var recapLoader: YearRecapSnapshotLoader?
    @State private var recapSnapshot: YearRecapSnapshot?
    @State private var achievements: [AchievementDisplay] = []
    @State private var routeAggregates: [FrequentRouteAggregate] = []
    @State private var expandModel = RecapExpandModel()
    @State private var showForecastDetail = false
    @State private var forecastCardFrame: CGRect = .zero
    @State private var showAchievements = false
    @State private var badgesCardFrame: CGRect = .zero
    @State private var showRoutesMap = false
    @State private var routesCardFrame: CGRect = .zero
    @State private var pendingRecapPlay = false
    @State private var pendingRecapPlayAfterPromo = false
    @State private var recapStorySession: RecapStorySession?
    @State private var recapPromoSession: RecapStorySession?
    @State private var unlockQueue: [AchievementDisplay] = []
    @State private var yearAwardsLoader: StatsYearAwardsLoader?
    @State private var yearAwards: StatsYearAwardsSnapshot?
    @State private var selectedAwardsYear = Calendar.current.component(.year, from: Date())
    @State private var yearAwardsRefreshTask: Task<Void, Never>?
    @State private var badgeScrollRequest = 0
    @State private var storyHubVisible: Bool
    @State private var recapSectionTracker: StickySectionTracker<RecapSection>
    @State private var premiumLoaded: Bool
    @State private var insightsLoader: RecapInsightsLoader?
    @State private var insights: RecapInsightsSnapshot?
    @State private var insightFrames: [RecapCardExpandKind: CGRect] = [:]
    @State private var showExplore = false
    @State private var showRecords = false
    @State private var showFuel = false
    /// Cards the opening sequence has reached so far.
    @State private var entranceStep = 0
    @State private var entranceStyle: RecapEntranceStyle
    @State private var entranceMemory = RecapEntranceMemory()

    /// Decided before the first frame: a hub inserted above the anchored awards card would sit off-screen.
    init() {
        let visible = RecapStoryWindowPolicy.isHubVisible {
            YearRecapCache.load(year: RecapYearPolicy.displayYear())?.hasData == true
        }
        _storyHubVisible = State(initialValue: visible)
        _recapSectionTracker = State(initialValue: StickySectionTracker(order: RecapSection.screenOrder(storyHubVisible: visible)))
        // Seed from this launch's last visit so the first frame already has the cards.
        let year = Calendar.current.component(.year, from: Date())
        let cache = RecapTabSessionCache.self
        _achievements = State(initialValue: cache.achievements ?? [])
        _routeAggregates = State(initialValue: cache.routeAggregates ?? [])
        _forecast = State(initialValue: cache.forecast ?? .empty)
        _premiumLoaded = State(initialValue: cache.forecast != nil)
        _yearAwards = State(initialValue: cache.yearAwards[year])
        _insights = State(initialValue: cache.insights[year])
        let still = !RecapInsightReveal.playsMotion
            || UIAccessibility.isReduceMotionEnabled
            || UIAccessibility.isVoiceOverRunning
        _entranceStyle = State(initialValue: still ? .none : (cache.hasEntered ? .quick : .full))
    }

    var body: some View {
        Group {
            if EmptyLibraryPolicy.showsInsightsShowcase(hasCompletedTrip: hasCompletedTrip, hasExpense: hasExpense) {
                recapShowcase
            } else {
                yearList
            }
        }
            .glassListChrome()
            .navigationTitle(L10n.tabYear)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: handleYearAppear)
            .onStoreSave(ignoresRecordingBatches: true, perform: handleYearStoreSave)
            .onDisappear {
                yearAwardsRefreshTask?.cancel()
                RecapCardExpandPresenter.shared.dismissImmediately()
            }
            .onChange(of: tabSelection.selectedTab) { _, tab in
                guard tab != .year else { return }
                RecapCardExpandPresenter.shared.dismissImmediately()
            }
            .onChange(of: selectedAwardsYear) { _, _ in
                scheduleYearAwardsRefresh(delayMilliseconds: 0)
            }
            .onChange(of: earliestTripStart) { _, _ in
                clampSelectedAwardsYear()
            }
            .onChange(of: tabSelection.pendingStatsAnchor) { _, _ in
                consumeYearDeepLink()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                Task { @MainActor in handleDayChange() }
            }
            .onPreferenceChange(AchievementCardGlobalFrameKey.self) { frame in
                badgesCardFrame = frame
                expandModel.badgesAnchor = frame
            }
            .onPreferenceChange(FrequentRoutesCardGlobalFrameKey.self) { frame in
                routesCardFrame = frame
                expandModel.routesAnchor = frame
            }
            .onPreferenceChange(StatsForecastCardGlobalFrameKey.self) { frame in
                forecastCardFrame = frame
                expandModel.forecastAnchor = frame
            }
            .onPreferenceChange(RecapInsightCardFrameKey.self) { frames in
                insightFrames = frames
                expandModel.exploreAnchor = frames[.explore] ?? .zero
                expandModel.recordsAnchor = frames[.records] ?? .zero
                expandModel.fuelAnchor = frames[.fuel] ?? .zero
            }
            .onChange(of: settings.fuelCurrency) { _, currency in
                expandModel.currencyCode = currency.rawValue
            }
            .fullScreenCover(item: $recapStorySession) { session in
                YearRecapStoryView(snapshot: session.snapshot, startPage: session.startPage) {
                    RecapNotificationScheduler.noteRecapConsumed(year: session.snapshot.year)
                    recapStorySession = nil
                }
                .onAppear { RecapStoryOrientation.refreshIfLocked() }
                .interactiveDismissDisabled()
            }
            .fullScreenCover(item: $recapPromoSession) { session in
                YearRecapPromoView(
                    snapshot: session.snapshot,
                    onPlay: { playRecapAfterPromo(session.snapshot) },
                    onClose: { dismissRecapPromo(year: session.snapshot.year) }
                )
                .onAppear { RecapStoryOrientation.refreshIfLocked() }
                .presentationBackground(.clear)
                .interactiveDismissDisabled()
            }
            .onAppear { syncRecapStoryOrientation() }
            .onChange(of: recapStorySession?.id) { _, _ in
                syncRecapStoryOrientation()
            }
            .onChange(of: recapPromoSession?.id) { _, _ in
                syncRecapStoryOrientation()
            }
            .onChange(of: recapPromoSession?.id) { _, newID in
                guard newID == nil, pendingRecapPlayAfterPromo else { return }
                pendingRecapPlayAfterPromo = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    openRecapStory()
                }
            }
            .overlay {
                achievementUnlockOverlay
            }
    }

    @ViewBuilder
    private var yearList: some View {
        if pairsWideCards {
            ScrollView {
                MilehoundHingeCardStack {
                    if storyHubVisible {
                        wideRecapCard(.recap) {
                            recapCard
                        }
                    }
                    wideRecapCard(.awards) {
                        yearAwardsCard
                            .glassCard(
                                cornerRadius: StatsCardTokens.radius,
                                contentInset: StatsCardTokens.contentInset
                            )
                    }
                    wideRecapCard(.explore) {
                        exploreSlot
                            .glassCard(cornerRadius: StatsCardTokens.radius, contentInset: 0)
                    }
                    wideRecapCard(.badges) {
                        badgesSlot
                            .glassCard(
                                cornerRadius: StatsCardTokens.radius,
                                contentInset: StatsCardTokens.contentInset
                            )
                    }
                    wideRecapCard(.records) {
                        recordsSlot
                            .glassCard(
                                cornerRadius: StatsCardTokens.radius,
                                contentInset: StatsCardTokens.contentInset
                            )
                    }
                    wideRecapCard(.routes) {
                        routesSlot
                            .glassCard(
                                cornerRadius: StatsCardTokens.radius,
                                contentInset: StatsCardTokens.contentInset
                            )
                    }
                    wideRecapCard(.fuel) {
                        fuelSlot
                            .glassCard(
                                cornerRadius: StatsCardTokens.radius,
                                contentInset: StatsCardTokens.contentInset
                            )
                    }
                    wideRecapCard(.forecast) {
                        forecastSlot
                            .glassCard(cornerRadius: StatsCardTokens.radius, contentInset: 0)
                    }
                }
                .padding(16)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    if layout.packsPortraitRecapHalves {
                        portraitRecapHubGrid
                    } else {
                        if storyHubVisible {
                            recapStorySection
                        }
                        recapPinnedSection(.awards, title: RecapSection.awards.title) {
                            yearAwardsCard
                        }
                        exploreSection
                        badgesSection
                        recordsSection
                        routesSection
                        fuelSection
                        forecastSection
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, GlassTokens.panelHorizontalInset)
                .padding(.bottom, 8)
            }
            .glassCollapsingScroll()
            .scrollPosition(id: recapScrollPosition, anchor: .top)
            .onChange(of: badgeScrollRequest) { _, _ in
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    recapSectionTracker.beginTapScroll(to: .badges)
                    recapSectionTracker.endTapScroll()
                }
            }
        }
    }

    private var recapScrollPosition: Binding<RecapSection?> {
        Binding(
            get: { recapSectionTracker.visibleSection },
            set: { recapSectionTracker.applyScrollPosition($0) }
        )
    }

    @ViewBuilder
    private func recapPinnedSection<Content: View>(
        _ section: RecapSection,
        title: String,
        contentInset: CGFloat = StatsCardTokens.contentInset,
        applyCard: Bool = true,
        @ViewBuilder content: () -> Content
    ) -> some View {
        recapPinnedSection(
            section,
            title: title,
            contentInset: contentInset,
            applyCard: applyCard,
            trailing: { EmptyView() },
            content: content
        )
    }

    @ViewBuilder
    private func recapPinnedSection<Content: View, Trailing: View>(
        _ section: RecapSection,
        title: String,
        contentInset: CGFloat = StatsCardTokens.contentInset,
        applyCard: Bool = true,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        GlassCollapsingCard(
            title: title,
            accessibilityIdentifier: "recap.section.\(section.rawValue)",
            contentInset: contentInset,
            applyCard: applyCard,
            trailing: trailing,
            content: content
        )
        .modifier(entrance(for: section))
        .id(section)
    }

    /// Open book, a wide landscape phone, and iPad landscape. Cards pack down whichever side is shorter.
    private var pairsWideCards: Bool {
        layout.usesWidePanes
    }

    private func wideRecapCard<Content: View>(
        _ section: RecapSection,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .modifier(entrance(for: section))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("recap.section.\(section.rawValue)")
    }

    // MARK: Card slots (skeleton until the first build lands)

    private func entrance(for section: RecapSection) -> RecapCardEntrance {
        let index = RecapSection.screenOrder(storyHubVisible: storyHubVisible).firstIndex(of: section) ?? 0
        return RecapCardEntrance(
            id: section.rawValue,
            isReached: entranceStep > index,
            style: entranceStyle,
            memory: entranceMemory
        )
    }

    @ViewBuilder
    private var badgesSlot: some View {
        if premiumLoaded {
            badgesCard.transition(.opacity)
        } else {
            RecapCardSkeleton(height: 120, showsTitle: pairsWideCards)
        }
    }

    @ViewBuilder
    private var routesSlot: some View {
        if premiumLoaded {
            routesCard.transition(.opacity)
        } else {
            RecapCardSkeleton(height: 120, showsTitle: pairsWideCards)
        }
    }

    @ViewBuilder
    private var forecastSlot: some View {
        if premiumLoaded {
            forecastCard.transition(.opacity)
        } else {
            RecapCardSkeleton(showsTitle: pairsWideCards)
        }
    }

    @ViewBuilder
    private var exploreSlot: some View {
        if let insights {
            RecapExploreCard(
                summary: insights.explore,
                year: insights.year,
                isExpanded: showExplore,
                showsTitle: pairsWideCards,
                showsExpandControl: pairsWideCards,
                onOpen: openExplore
            )
            .glassMorphPanelSource(isHidden: showExplore)
            .recapInsightCardFrame(.explore)
            .transition(.opacity)
        } else {
            RecapCardSkeleton(height: RecapInsightMetrics.explorePosterHeight, showsTitle: pairsWideCards)
        }
    }

    @ViewBuilder
    private var recordsSlot: some View {
        if let insights {
            RecapRecordsCard(
                records: insights.records,
                isExpanded: showRecords,
                showsTitle: pairsWideCards,
                showsExpandControl: pairsWideCards,
                onOpen: openRecords
            )
            .glassMorphPanelSource(isHidden: showRecords)
            .recapInsightCardFrame(.records)
            .transition(.opacity)
        } else {
            RecapCardSkeleton(height: 112, showsTitle: pairsWideCards)
        }
    }

    @ViewBuilder
    private var fuelSlot: some View {
        if let insights {
            RecapFuelCard(
                summary: insights.fuel,
                currencyCode: settings.fuelCurrency.rawValue,
                year: insights.year,
                isExpanded: showFuel,
                showsTitle: pairsWideCards,
                showsExpandControl: pairsWideCards,
                onOpen: openFuel
            )
            .glassMorphPanelSource(isHidden: showFuel)
            .recapInsightCardFrame(.fuel)
            .transition(.opacity)
        } else {
            RecapCardSkeleton(height: 112, showsTitle: pairsWideCards)
        }
    }

    private var exploreSection: some View {
        recapPinnedSection(
            .explore,
            title: RecapSection.explore.title,
            contentInset: 0,
            trailing: { insightExpandButton("recap.insight.explore.expand", hidden: showExplore || insights == nil, action: openExplore) }
        ) {
            exploreSlot
        }
    }

    private var badgesSection: some View {
        recapPinnedSection(.badges, title: RecapSection.badges.title, trailing: { badgesExpandButton }) {
            badgesSlot
        }
    }

    private var recordsSection: some View {
        recapPinnedSection(
            .records,
            title: RecapSection.records.title,
            trailing: { insightExpandButton("recap.insight.records.expand", hidden: showRecords || insights == nil, action: openRecords) }
        ) {
            recordsSlot
        }
    }

    private var routesSection: some View {
        recapPinnedSection(.routes, title: RecapSection.routes.title, trailing: { routesExpandButton }) {
            routesSlot
        }
    }

    private var fuelSection: some View {
        recapPinnedSection(
            .fuel,
            title: RecapSection.fuel.title,
            trailing: { insightExpandButton("recap.insight.fuel.expand", hidden: showFuel || insights == nil, action: openFuel) }
        ) {
            fuelSlot
        }
    }

    private var forecastSection: some View {
        recapPinnedSection(
            .forecast,
            title: RecapSection.forecast.title,
            contentInset: 0,
            trailing: { forecastExpandButton }
        ) {
            forecastSlot
        }
    }

    private func insightExpandButton(_ identifier: String, hidden: Bool, action: @escaping () -> Void) -> some View {
        recapCornerExpandButton(identifier: identifier, hidden: hidden, action: action)
            .accessibilityHidden(true)
    }

    private var recapStorySection: some View {
        recapPinnedSection(.recap, title: RecapSection.recap.title, applyCard: false) {
            recapCard
        }
    }

    /// Equal columns that pack from the top. A short Badges card must not leave
    /// a hole above This month’s forecast. In the January window the story leads the
    /// leading column; full width would push the hubs below the upright Duo fold.
    private var portraitRecapHubGrid: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 12) {
                if storyHubVisible {
                    recapStorySection
                }
                recapPinnedSection(.awards, title: RecapSection.awards.title) {
                    yearAwardsCard
                }
                exploreSection
                routesSection
                fuelSection
            }
            .frame(maxWidth: .infinity, alignment: .top)
            VStack(spacing: 12) {
                badgesSection
                recordsSection
                forecastSection
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private var yearAwardsCard: some View {
        RecapYearOverviewCard(
            snapshot: yearAwards,
            currencyCode: settings.fuelCurrency.rawValue,
            years: awardsYears,
            selectedYear: $selectedAwardsYear,
            showsSectionTitle: pairsWideCards
        )
    }

    private var badgesCard: some View {
        StatsAchievementsStrip(
            achievements: achievements,
            isExpanded: showAchievements,
            showsTitle: pairsWideCards,
            showsExpandControl: pairsWideCards,
            onOpen: openAchievements
        )
        .id(YearListAnchor.badges)
        .glassMorphPanelSource(isHidden: showAchievements)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: AchievementCardGlobalFrameKey.self,
                    value: proxy.frame(in: .global)
                )
            }
        }
    }

    private var routesCard: some View {
        FrequentRoutesPreviewCard(
            aggregates: routeAggregates,
            isExpanded: showRoutesMap,
            showsTitle: pairsWideCards,
            showsExpandControl: pairsWideCards,
            onOpen: openRoutesMap
        )
        .glassMorphPanelSource(isHidden: showRoutesMap)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: FrequentRoutesCardGlobalFrameKey.self,
                    value: proxy.frame(in: .global)
                )
            }
        }
    }

    private var badgesExpandButton: some View {
        recapCornerExpandButton(
            identifier: "stats.premium.achievements",
            hidden: showAchievements || !premiumLoaded,
            action: openAchievements
        )
    }

    private var routesExpandButton: some View {
        recapCornerExpandButton(
            identifier: "stats.premium.routes",
            hidden: showRoutesMap || !premiumLoaded,
            action: openRoutesMap
        )
    }

    private var forecastExpandButton: some View {
        recapCornerExpandButton(
            identifier: "stats.premium.forecast.expand",
            hidden: showForecastDetail || !premiumLoaded,
            action: openForecastDetail
        )
        .accessibilityHidden(true)
    }

    private func recapCornerExpandButton(
        identifier: String,
        hidden: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            GlassToolbarSymbol(systemName: "arrow.up.left.and.arrow.down.right")
                .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.glassPlainHit)
        .accessibilityLabel(L10n.mapFullscreen)
        .accessibilityIdentifier(identifier)
        .glassMorphPanelSource(isHidden: hidden)
        .allowsHitTesting(!hidden)
    }

    private var forecastCard: some View {
        StatsForecastCard(
            forecast: forecast,
            currencyCode: settings.fuelCurrency.rawValue,
            isExpanded: showForecastDetail,
            showsTitle: pairsWideCards,
            showsExpandControl: pairsWideCards,
            onOpen: openForecastDetail
        )
        .glassMorphPanelSource(isHidden: showForecastDetail)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: StatsForecastCardGlobalFrameKey.self,
                    value: proxy.frame(in: .global)
                )
            }
        }
    }

    private var recapCard: some View {
        YearRecapHubCard(
            snapshot: recapSnapshot ?? .empty(year: RecapYearPolicy.displayYear()),
            onPlay: { openRecapStory() },
            onPlayPage: { openRecapStory(at: $0) }
        )
    }

    @ViewBuilder
    private var achievementUnlockOverlay: some View {
        ZStack {
            if let item = unlockQueue.first {
                Color.black.opacity(0.28).ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture {
                        advanceUnlockQueue(from: item)
                    }
                AchievementUnlockOverlay(item: item) {
                    advanceUnlockQueue(from: item)
                }
                .id(item.id)
                .transition(MilehoundMotion.badgeUnlockCardTransition(reduceMotion: reduceMotion))
            }
        }
        .animation(MilehoundMotion.badgeUnlock(reduceMotion: reduceMotion), value: unlockQueue.first?.id)
        .allowsHitTesting(unlockQueue.first != nil)
    }

    private var awardsYears: [Int] {
        StatsViewModel.selectableYears(earliestTripStart: earliestTripStart)
    }

    private func handleYearAppear() {
        if forecastLoader == nil {
            forecastLoader = MonthCostForecastLoader(modelContainer: modelContext.container)
        }
        if recapLoader == nil {
            recapLoader = YearRecapSnapshotLoader(modelContainer: modelContext.container)
        }
        if recapSnapshot == nil, RecapStoryWindowPolicy.buildsSnapshot(pendingPlay: false) {
            recapSnapshot = YearRecapCache.load(year: RecapYearPolicy.displayYear())
        }
        refreshStoryHubVisibility()
        refreshEarliestTripStart()
        runEntranceIfNeeded()
        scheduleYearAwardsRefresh(delayMilliseconds: 0)
        schedulePremiumRefresh()
        consumeYearDeepLink()
    }

    /// Cards come in one after another, each with its data already in place when the build is quick
    /// enough. A slow build does not hold the tab: past the deadline the skeleton comes in instead.
    private func runEntranceIfNeeded() {
        guard entranceStyle != .none, entranceStep == 0 else { return }
        RecapTabSessionCache.hasEntered = true
        let style = entranceStyle
        let sections = RecapSection.screenOrder(storyHubVisible: storyHubVisible)
        // Data already here: the first card starts with the tab's first frame.
        if let first = sections.first, hasData(for: first) { entranceStep = 1 }
        Task { @MainActor in
            let deadline = ContinuousClock.now + .milliseconds(450)
            for (index, section) in sections.enumerated() {
                while !hasData(for: section), ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(16))
                }
                entranceStep = max(entranceStep, index + 1)
                try? await Task.sleep(for: .milliseconds(style.stepMilliseconds))
            }
            // The story hub can join late and shift every index by one.
            entranceStep = Int.max
        }
    }

    private func hasData(for section: RecapSection) -> Bool {
        switch section {
        case .recap: true
        case .awards: yearAwards != nil
        case .explore, .records, .fuel: insights != nil
        case .badges, .routes, .forecast: premiumLoaded
        }
    }

    private func handleYearStoreSave() {
        refreshEarliestTripStart()
        storeVersion &+= 1
        schedulePremiumRefresh()
        scheduleYearAwardsRefresh(delayMilliseconds: 0)
    }

    private func schedulePremiumRefresh() {
        let forecastActor = forecastLoader ?? MonthCostForecastLoader(modelContainer: modelContext.container)
        if forecastLoader == nil { forecastLoader = forecastActor }
        let recapActor = recapLoader ?? YearRecapSnapshotLoader(modelContainer: modelContext.container)
        if recapLoader == nil { recapLoader = recapActor }
        let year = RecapYearPolicy.displayYear()
        let version = storeVersion
        let request = MonthCostForecastRequest(
            storeVersion: version,
            selectedVehicleID: nil,
            now: Date()
        )
        if RecapStoryWindowPolicy.buildsSnapshot(pendingPlay: pendingRecapPlay) {
            Task {
                let builtRecap = await recapActor.snapshot(year: year, storeVersion: version)
                await MainActor.run {
                    recapSnapshot = builtRecap
                    applyStoryHubVisibility(RecapStoryWindowPolicy.isHubVisible { builtRecap.hasData })
                    if pendingRecapPlay {
                        pendingRecapPlay = false
                        if RecapYearPolicy.shouldPresent(builtRecap) {
                            recapStorySession = RecapStorySession(snapshot: builtRecap)
                        }
                    } else {
                        maybePresentRecapPromo()
                    }
                }
            }
        }
        // The first card waits for the year totals; the heavier forecast must not queue ahead of them.
        let firstTotals = yearAwards == nil ? yearAwardsLoader : nil
        let totalsRequest = StatsYearAwardsRequest(storeVersion: version, year: selectedAwardsYear)
        Task {
            _ = await firstTotals?.snapshot(for: totalsRequest)
            let builtForecast = await forecastActor.forecast(for: request)
            await MainActor.run {
                if !UITestSupport.isEnabled {
                    _ = AchievementEvaluator.replayUnlockCelebrationsIfNeeded(in: modelContext)
                }
                let builtAchievements = AchievementEvaluator.displays(in: modelContext)
                let builtRoutes = FrequentRouteAggregateService.topAggregates(in: modelContext)
                withAnimation(premiumLoaded ? nil : RecapCardEntrance.swap) {
                    forecast = builtForecast
                    achievements = builtAchievements
                    routeAggregates = builtRoutes
                    premiumLoaded = true
                }
                RecapTabSessionCache.forecast = builtForecast
                RecapTabSessionCache.achievements = builtAchievements
                RecapTabSessionCache.routeAggregates = builtRoutes
                syncExpandModel()
                let pending = achievements.filter(\.needsCelebration)
                unlockQueue = AchievementUnlockQueue.merging(queued: unlockQueue, pending: pending)
                PremiumWidgetBridge.sync(in: modelContext, forecast: builtForecast)
            }
        }
    }

    private func scheduleYearAwardsRefresh(delayMilliseconds: Int) {
        yearAwardsRefreshTask?.cancel()
        let loader = yearAwardsLoader ?? StatsYearAwardsLoader(modelContainer: modelContext.container)
        if yearAwardsLoader == nil {
            yearAwardsLoader = loader
        }
        clampSelectedAwardsYear()
        let insightsActor = insightsLoader ?? RecapInsightsLoader(modelContainer: modelContext.container)
        if insightsLoader == nil {
            insightsLoader = insightsActor
        }
        let request = StatsYearAwardsRequest(storeVersion: storeVersion, year: selectedAwardsYear)
        yearAwardsRefreshTask = Task {
            if delayMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled else { return }
            let built = await loader.snapshot(for: request)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                yearAwards = built
                RecapTabSessionCache.yearAwards[request.year] = built
            }
            // Insights follow the awards build so the two never compete for the store.
            let builtInsights = await insightsActor.snapshot(
                for: RecapInsightsRequest(storeVersion: request.storeVersion, year: request.year)
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(insights == nil ? RecapCardEntrance.swap : nil) {
                    insights = builtInsights
                }
                RecapTabSessionCache.insights[request.year] = builtInsights
                expandModel.insights = builtInsights
            }
        }
    }

    private func refreshStoryHubVisibility() {
        let year = RecapYearPolicy.displayYear()
        applyStoryHubVisibility(RecapStoryWindowPolicy.isHubVisible {
            recapSnapshot.map { $0.year == year && $0.hasData }
                ?? RecapYearPolicy.yearHasData(year, in: modelContext)
        })
    }

    /// A hub that appears while the list rests on its first card scrolls into view;
    /// a reader further down keeps their place.
    private func applyStoryHubVisibility(_ visible: Bool) {
        guard visible != storyHubVisible else { return }
        let order = RecapSection.screenOrder(storyHubVisible: visible)
        let wasAtTop = recapSectionTracker.visibleSection == recapSectionTracker.order.first
        storyHubVisible = visible
        recapSectionTracker.updateOrder(order)
        if visible, wasAtTop {
            recapSectionTracker.applyScrollPosition(.recap)
        }
    }

    private func handleDayChange() {
        refreshStoryHubVisibility()
        if recapSnapshot == nil {
            schedulePremiumRefresh()
        }
    }

    private func refreshEarliestTripStart() {
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil },
            sortBy: [SortDescriptor(\.startedAt, order: .forward)]
        )
        descriptor.fetchLimit = 1
        earliestTripStart = (try? modelContext.fetch(descriptor))?.first?.startedAt
        hasCompletedTrip = earliestTripStart != nil
        hasExpense = ((try? modelContext.fetchCount(FetchDescriptor<VehicleExpense>())) ?? 0) > 0
    }

    private var recapShowcase: some View {
        GlassShowcasePane { size in
            GlassShowcaseEmptyState(
                emblem: .symbol("trophy.fill"),
                title: L10n.emptyRecapTitle,
                message: L10n.emptyRecapMessage,
                highlights: [
                    GlassShowcaseHighlight(systemImage: "medal.fill", title: L10n.emptyRecapHighlightAwards),
                    GlassShowcaseHighlight(systemImage: "seal.fill", title: L10n.string("premium.achievements.title")),
                    GlassShowcaseHighlight(
                        systemImage: "point.topleft.down.to.point.bottomright.curvepath.fill",
                        title: L10n.emptyRecapHighlightRoutes
                    )
                ],
                available: size,
                accessibilityIdentifier: "recap.empty"
            ) {
                Button {
                    tabSelection.openTrips()
                } label: {
                    Label(L10n.emptyGoTrips, systemImage: "car.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .milehoundGlassButton()
                .accessibilityIdentifier("recap.empty.goTrips")
            }
        }
    }

    private func clampSelectedAwardsYear() {
        let years = awardsYears
        if !years.contains(selectedAwardsYear) {
            selectedAwardsYear = years.first ?? Calendar.current.component(.year, from: Date())
        }
    }

    private func openAchievements() {
        expandModel.clearSpotlight()
        presentRecapCard(.achievements, sourceHidden: $showAchievements, anchor: badgesCardFrame, startsShown: false)
    }

    /// Notification opens the badges page already grown. Close still shrinks toward the card.
    private func openAchievementsFromNotification() {
        guard !showAchievements, RecapCardExpandPresenter.shared.presentation == nil else { return }
        expandModel.requestSpotlight()
        presentRecapCard(.achievements, sourceHidden: $showAchievements, anchor: badgesCardFrame, startsShown: true)
        badgeScrollRequest += 1
    }

    private func openRoutesMap() {
        presentRecapCard(.routes, sourceHidden: $showRoutesMap, anchor: routesCardFrame, startsShown: false)
    }

    private func openForecastDetail() {
        presentRecapCard(.forecast, sourceHidden: $showForecastDetail, anchor: forecastCardFrame, startsShown: false)
    }

    private func openExplore() {
        guard insights != nil else { return }
        presentRecapCard(.explore, sourceHidden: $showExplore, anchor: insightFrames[.explore] ?? .zero, startsShown: false)
    }

    private func openRecords() {
        guard insights != nil else { return }
        presentRecapCard(.records, sourceHidden: $showRecords, anchor: insightFrames[.records] ?? .zero, startsShown: false)
    }

    private func openFuel() {
        guard insights != nil else { return }
        presentRecapCard(.fuel, sourceHidden: $showFuel, anchor: insightFrames[.fuel] ?? .zero, startsShown: false)
    }

    /// The card dissolves, then the root shell grows with the glass-panel motion.
    private func presentRecapCard(
        _ kind: RecapCardExpandKind,
        sourceHidden: Binding<Bool>,
        anchor: CGRect,
        startsShown: Bool
    ) {
        guard !sourceHidden.wrappedValue else { return }
        guard RecapCardExpandPresenter.shared.presentation == nil else { return }
        MilehoundHaptics.selection()
        syncExpandModel()
        let motion = reduceMotion
        withAnimation(MilehoundMotion.glassPanelSourceDissolve(reduceMotion: motion)) {
            sourceHidden.wrappedValue = true
        }
        RecapCardExpandPresenter.shared.present(
            kind: kind,
            anchor: anchor,
            startsShown: startsShown,
            model: expandModel,
            onWillDismiss: {
                withAnimation(MilehoundMotion.glassPanelSourceDissolve(reduceMotion: motion)) {
                    sourceHidden.wrappedValue = false
                }
            },
            onDismissed: {
                sourceHidden.wrappedValue = false
            }
        )
    }

    private func consumeYearDeepLink() {
        guard let pending = tabSelection.pendingStatsAnchor else { return }
        switch pending {
        case .goal:
            return
        case .forecast, .recap, .routes, .achievements:
            break
        }
        guard let anchor = tabSelection.consumePendingStatsAnchor() else { return }
        switch anchor {
        case .goal:
            break
        case .forecast:
            openForecastDetail()
        case .recap:
            playRecapWhenReady()
        case .routes:
            openRoutesMap()
        case .achievements:
            openAchievementsFromNotification()
        }
    }

    private func playRecapWhenReady() {
        if RecapYearPolicy.shouldPresent(recapSnapshot) {
            openRecapStory()
            return
        }
        pendingRecapPlay = true
        schedulePremiumRefresh()
    }

    private func syncRecapStoryOrientation() {
        let visible = recapStorySession != nil || recapPromoSession != nil
        RecapStoryOrientation.setCoverVisible(visible, layoutClass: layout.layoutClass)
    }

    private func openRecapStory(at page: RecapStoryPage? = nil) {
        guard let recapSnapshot, recapSnapshot.hasData else { return }
        recapStorySession = RecapStorySession(snapshot: recapSnapshot, startPage: page)
    }

    private func dismissRecapPromo(year: Int) {
        RecapPromoPolicy.noteDismissed(year: year)
        recapPromoSession = nil
    }

    private func playRecapAfterPromo(_ snapshot: YearRecapSnapshot) {
        RecapPromoPolicy.noteDismissed(year: snapshot.year)
        pendingRecapPlayAfterPromo = true
        recapPromoSession = nil
    }

    private func maybePresentRecapPromo() {
        guard recapStorySession == nil, recapPromoSession == nil else { return }
        guard !UITestSupport.isEnabled, !UITestSupport.isUnitTesting else { return }
        guard RecapYearPolicy.shouldPresent(recapSnapshot), let recapSnapshot else { return }
        let year = RecapYearPolicy.displayYear()
        let defaults = UserDefaults.standard
        let dismissed = defaults.bool(forKey: RecapPromoPolicy.dismissedKey(for: year))
        let catchUpPresented = defaults.bool(forKey: RecapPromoPolicy.catchUpPresentedKey(for: year))
        guard RecapPromoPolicy.shouldPresent(
            hasData: true,
            dismissed: dismissed,
            catchUpPresented: catchUpPresented,
            recapYear: year
        ) else { return }
        if !RecapPromoPolicy.isWithinWindow(recapYear: year) {
            RecapPromoPolicy.noteCatchUpPresented(year: year)
        }
        recapPromoSession = RecapStorySession(snapshot: recapSnapshot)
    }

    private func advanceUnlockQueue(from item: AchievementDisplay) {
        guard unlockQueue.contains(where: { $0.id == item.id }) else { return }
        AchievementEvaluator.markSeen([item.id], in: modelContext)
        withAnimation(MilehoundMotion.badgeUnlock(reduceMotion: reduceMotion)) {
            unlockQueue.removeAll { $0.id == item.id }
        }
        try? modelContext.save()
        achievements = AchievementEvaluator.displays(in: modelContext)
        syncExpandModel()
    }

    private func syncExpandModel() {
        expandModel.achievements = achievements
        expandModel.routeAggregates = routeAggregates
        expandModel.forecast = forecast
        expandModel.currencyCode = settings.fuelCurrency.rawValue
        expandModel.badgesAnchor = badgesCardFrame
        expandModel.routesAnchor = routesCardFrame
        expandModel.forecastAnchor = forecastCardFrame
        expandModel.insights = insights
        expandModel.exploreAnchor = insightFrames[.explore] ?? .zero
        expandModel.recordsAnchor = insightFrames[.records] ?? .zero
        expandModel.fuelAnchor = insightFrames[.fuel] ?? .zero
    }
}
