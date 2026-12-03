import CoreLocation
import SwiftData
import SwiftUI

/// A saved place or a search hit the user can drive to.
struct LiveFollowDestinationOption: Identifiable, Equatable {
    let id: String
    let name: String
    let subtitle: String?
    let systemImage: String
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var destination: PlannedRouteDestination {
        PlannedRouteDestination(id: id, name: name, coordinate: coordinate)
    }

    init(
        id: String,
        name: String,
        subtitle: String?,
        systemImage: String,
        coordinate: CLLocationCoordinate2D
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
    }

    init(place: SavedPlace, visits: Int = 0) {
        let kindName = place.kind.displayName
        let subtitle = visits > 0
            ? "\(kindName) · \(L10n.destinationSheetTrips(visits))"
            : kindName
        self.init(
            id: "place.\(place.id.uuidString)",
            name: place.name,
            subtitle: subtitle,
            systemImage: place.kind.systemImage,
            coordinate: place.coordinate
        )
    }

    init(result: NearbyPlaceOption, idPrefix: String = "search") {
        self.init(
            id: "\(idPrefix).\(result.id)",
            name: result.name,
            subtitle: result.subtitle,
            systemImage: "mappin.and.ellipse",
            coordinate: result.coordinate
        )
    }
}

/// Live-map destination picker. Saved places and search stay available while the trip continues.
struct LiveFollowDestinationSheet: View {
    var currentDestination: PlannedRouteDestination?
    var searchCenter: CLLocationCoordinate2D?
    var onPick: (PlannedRouteDestination) -> Void
    var onClear: () -> Void
    var onDismiss: () -> Void

    @Environment(TripRecordingService.self) private var recordingService
    @Environment(\.milehoundLayout) private var layout
    @Query private var places: [SavedPlace]
    @Query private var routeAggregates: [FrequentRouteAggregate]

    @State private var query = ""
    @State private var results: [LiveFollowDestinationOption] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var nearbyPlaces: [LiveFollowDestinationOption] = []
    /// Frozen when the sheet opens so a route rebuild cannot move rows under the finger.
    @State private var orderedIDs: [UUID] = []
    @State private var frozenVisitTotal: Int?

    private let geocodingService = GeocodingService()

    private var visitSources: [SavedPlaceVisit] {
        routeAggregates.map {
            SavedPlaceVisit(
                startLatitude: $0.startLatitude,
                startLongitude: $0.startLongitude,
                endLatitude: $0.endLatitude,
                endLongitude: $0.endLongitude,
                count: $0.count
            )
        }
    }

    private var orderedPlaces: [SavedPlace] {
        let sorted = SavedPlaceDestinationOrdering.sorted(places: places, visits: visitSources)
        let ids = orderedIDs.isEmpty
            ? sorted.map(\.id)
            : SavedPlaceDestinationOrdering.mergedIDs(previous: orderedIDs, sorted: sorted)
        return SavedPlaceDestinationOrdering.ordered(places: places, ids: ids)
    }

    private func applyOrder(resorting: Bool) {
        let sorted = SavedPlaceDestinationOrdering.sorted(places: places, visits: visitSources)
        if resorting || orderedIDs.isEmpty {
            orderedIDs = sorted.map(\.id)
        } else {
            orderedIDs = SavedPlaceDestinationOrdering.mergedIDs(previous: orderedIDs, sorted: sorted)
        }
        frozenVisitTotal = visitSources.reduce(0) { $0 + max($1.count, 0) }
    }

    static let zoomID = "liveMap.destination"
    static let nearbySuggestionLimit = 4
    static let nearbySuggestionRadius: CLLocationDistance = 1_500

    /// Open Duo and iPad get a centered form; phones keep the bottom sheet.
    static func usesFormSizing(_ layout: MilehoundLayoutSnapshot) -> Bool {
        switch layout.layoutClass {
        case .duoOpen, .pad:
            return true
        case .phone, .phoneLandscape:
            return false
        }
    }

    private var allowsSearch: Bool {
        DestinationEntryPolicy.allowsSearch(
            speedMps: UITestSupport.plannedRouteSpeedOverrideMps ?? recordingService.displaySpeedMps,
            isPaused: recordingService.state == .paused
        )
    }

    var body: some View {
        LiveFollowDestinationSheetContent(
            savedPlaces: orderedDestinationOptions,
            currentDestinationName: currentDestination?.name,
            currentDestinationID: currentDestination?.id,
            allowsSearch: allowsSearch,
            query: Binding(
                get: { query },
                set: { query = DestinationEntryPolicy.sanitizedQuery($0) }
            ),
            results: results,
            isSearching: isSearching,
            nearbyPlaces: nearbyPlaces,
            onPick: { option in
                onPick(option.destination)
            },
            onClear: onClear,
            onDismiss: onDismiss
        )
        .modifier(
            LiveFollowDestinationPresentation(
                formSizing: Self.usesFormSizing(layout),
                opensFull: !layout.isLandscape
            )
        )
        .task(id: allowsSearch) {
            await loadNearbyPlaces()
        }
        .onChange(of: query) { _, _ in
            scheduleSearch()
        }
        .onAppear {
            applyOrder(resorting: true)
        }
        .onChange(of: places.map(\.id)) { _, _ in
            applyOrder(resorting: false)
        }
        .onChange(of: routeAggregates.map(\.count)) { _, counts in
            let total = counts.reduce(0, +)
            if frozenVisitTotal == 0, total > 0 {
                applyOrder(resorting: true)
            }
        }
        .onDisappear {
            cancelSearch()
        }
    }

    private var orderedDestinationOptions: [LiveFollowDestinationOption] {
        let counts = SavedPlaceDestinationOrdering.visitCounts(places: orderedPlaces, visits: visitSources)
        return orderedPlaces.map { place in
            LiveFollowDestinationOption(place: place, visits: counts[place.id] ?? 0)
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard allowsSearch, trimmed.count >= 2 else {
            results = []
            isSearching = false
            return
        }
        isSearching = true
        let center = searchCenter
        searchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let found: [NearbyPlaceOption]
            if let center {
                found = await geocodingService.searchPlaces(query: trimmed, near: center)
            } else {
                found = await geocodingService.searchPlaces(
                    query: trimmed,
                    near: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                    regionSpan: 90
                )
            }
            guard !Task.isCancelled else { return }
            results = found.map { LiveFollowDestinationOption(result: $0) }
            isSearching = false
        }
    }

    private func loadNearbyPlaces() async {
        guard allowsSearch, nearbyPlaces.isEmpty, let center = searchCenter else { return }
        let found = await geocodingService.nearbyPointsOfInterest(
            around: center,
            radius: Self.nearbySuggestionRadius
        )
        guard !Task.isCancelled else { return }
        nearbyPlaces = found
            .prefix(Self.nearbySuggestionLimit)
            .map { LiveFollowDestinationOption(result: $0, idPrefix: "nearby") }
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
        results = []
    }
}

/// Stateless body so snapshots render it without SwiftData, GPS, or network.
struct LiveFollowDestinationSheetContent: View {
    var savedPlaces: [LiveFollowDestinationOption]
    var currentDestinationName: String?
    var currentDestinationID: String? = nil
    var allowsSearch: Bool
    @Binding var query: String
    var results: [LiveFollowDestinationOption]
    var isSearching: Bool
    var nearbyPlaces: [LiveFollowDestinationOption] = []
    var onPick: (LiveFollowDestinationOption) -> Void
    var onClear: () -> Void
    var onDismiss: () -> Void

    @FocusState private var searchFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.milehoundLayout) private var layout
    @ScaledMetric(relativeTo: .body) private var rowHeight = DestinationListSizing.rowHeight
    @State private var measuredHeights: [String: CGFloat] = [:]

    private var showsSavedPlaces: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).count < 2
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                    .measureHeight("header")
                if let currentDestinationName {
                    currentRow(name: currentDestinationName)
                        .measureHeight("current")
                }
                if showsSavedPlaces {
                    savedSection
                }
                searchSection
                if showsNearby {
                    nearbySection
                        .measureHeight("nearby")
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 28)
            .milehoundReadableColumn()
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .measureHeight("sheet")
        .onPreferenceChange(DestinationSheetHeightKey.self) { measuredHeights = $0 }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string("recording.live_map.destination.sheet.title"))
                    .font(.title3.weight(.semibold))
                    .glassPrimaryInk()
                Text(L10n.string("recording.live_map.destination.sheet.subtitle"))
                    .font(.caption)
                    .glassSecondaryInk()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            GlassToolbarCircleButton(systemName: "xmark", action: onDismiss)
                .accessibilityLabel(L10n.actionClose)
                .accessibilityIdentifier("destinationSheet.close")
        }
    }

    private func currentRow(name: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    currentLabel(name: name)
                    clearButton
                }
            } else {
                HStack(spacing: 12) {
                    currentLabel(name: name)
                    Spacer(minLength: 8)
                    clearButton
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func currentLabel(name: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "flag.checkered")
                .font(.body.weight(.semibold))
                .glassPrimaryInk()
                .accessibilityHidden(true)
            Text(name)
                .font(.body.weight(.semibold))
                .glassPrimaryInk()
                .lineLimit(2)
        }
    }

    private var clearButton: some View {
        Button(L10n.string("recording.live_map.destination.clear")) {
            MilehoundHaptics.selection()
            onClear()
        }
        .milehoundCompactDestructiveButton()
        .accessibilityIdentifier("liveMap.destination.clear")
    }

    private var savedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L10n.string("recording.live_map.destination.sheet.saved"))
                .measureHeight("savedTitle")
            if savedPlaces.isEmpty {
                Text(L10n.string("recording.live_map.destination.sheet.saved.empty"))
                    .font(.subheadline)
                    .glassSecondaryInk()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard()
            } else {
                optionList(
                    savedPlaces,
                    identifierPrefix: "destinationSheet.place",
                    scrollID: "destinationSheet.saved.list"
                )
            }
        }
    }

    @ViewBuilder
    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle(L10n.string("recording.live_map.destination.sheet.search"))
                if allowsSearch {
                    searchField
                    if isSearching {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(L10n.placePickerSearchLoading)
                                .font(.subheadline)
                                .glassSecondaryInk()
                        }
                        .padding(.vertical, 4)
                    } else if results.isEmpty, query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                        Text(L10n.placePickerSearchEmpty)
                            .font(.subheadline)
                            .glassSecondaryInk()
                            .padding(.vertical, 4)
                    }
                } else {
                    GlassNoticeCallout(
                        systemImage: "car.fill",
                        title: L10n.string("recording.live_map.destination.sheet.search.locked.title"),
                        message: L10n.string("recording.live_map.destination.sheet.search.locked.message")
                    )
                    .accessibilityIdentifier("destinationSheet.search.locked")
                }
            }
            .measureHeight("search")

            if allowsSearch, !isSearching, !results.isEmpty {
                optionList(
                    results,
                    identifierPrefix: "destinationSheet.result",
                    scrollID: "destinationSheet.results.list"
                )
            }
        }
    }

    private var showsNearby: Bool {
        allowsSearch
            && !nearbyPlaces.isEmpty
            && query.trimmingCharacters(in: .whitespacesAndNewlines).count < 2
    }

    private var nearbySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L10n.string("recording.live_map.destination.sheet.nearby"))
            optionList(nearbyPlaces, identifierPrefix: "destinationSheet.nearby", scrollID: nil)
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .glassSecondaryInk()
                .accessibilityHidden(true)
            TextField(
                L10n.string("recording.live_map.destination.sheet.search.placeholder"),
                text: $query
            )
            .font(.body)
            .focused($searchFocused)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .accessibilityIdentifier("destinationSheet.search")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .glassSecondaryInk()
                        .glassGlyphHit()
                }
                .buttonStyle(.glassPlainHit)
                .accessibilityLabel(L10n.placePickerSearchClear)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassInputWell(cornerRadius: 12)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .glassSecondaryInk()
            .accessibilityAddTraits(.isHeader)
    }

    private var visibleRows: CGFloat {
        DestinationListSizing.visibleRows(
            layoutClass: layout.layoutClass,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
    }

    /// Room left for the list after the header, the current destination, and the search field.
    private var listViewport: CGFloat {
        let sheet = measuredHeights["sheet"] ?? 0
        var sections = 1
        if currentDestinationName != nil { sections += 1 }
        if showsSavedPlaces { sections += 1 }
        sections += 1
        if showsNearby { sections += 1 }
        let gaps = CGFloat(max(0, sections - 1)) * 18
        let savedTitle = showsSavedPlaces ? (measuredHeights["savedTitle"] ?? 0) + 8 : 0
        let nearby = showsNearby ? (measuredHeights["nearby"] ?? 0) : 0
        let chrome = (measuredHeights["header"] ?? 0)
            + (measuredHeights["current"] ?? 0)
            + savedTitle
            + (measuredHeights["search"] ?? 0)
            + nearby
            + gaps
            + 18
            + 28
            + GlassTokens.cardContentInset * 2
        return DestinationListSizing.boxHeight(
            available: sheet,
            chrome: chrome,
            contentHeight: 0,
            rows: visibleRows,
            rowHeight: rowHeight
        )
    }

    @ViewBuilder
    private func optionList(
        _ options: [LiveFollowDestinationOption],
        identifierPrefix: String,
        scrollID: String?
    ) -> some View {
        if let scrollID, CGFloat(options.count) > visibleRows {
            optionRows(options, identifierPrefix: identifierPrefix)
                .glassScrollableListCard(
                    maxHeight: listViewport,
                    accessibilityIdentifier: scrollID
                )
        } else {
            optionRows(options, identifierPrefix: identifierPrefix)
                .glassCard()
        }
    }

    private func optionRows(
        _ options: [LiveFollowDestinationOption],
        identifierPrefix: String
    ) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                let isCurrent = option.id == currentDestinationID
                Button {
                    MilehoundHaptics.selection()
                    onPick(option)
                } label: {
                    optionRow(option, isCurrent: isCurrent)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.glassPlainHit)
                .accessibilityIdentifier(
                    identifierPrefix == "destinationSheet.place"
                        ? "\(identifierPrefix).\(option.id.replacingOccurrences(of: "place.", with: ""))"
                        : "\(identifierPrefix).\(index)"
                )
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                if index < options.count - 1 {
                    Divider()
                }
            }
        }
    }

    private func optionRow(_ option: LiveFollowDestinationOption, isCurrent: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: option.systemImage)
                .font(.body.weight(.semibold))
                .glassAccentForeground()
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(option.name)
                    .font(.body.weight(.medium))
                    .glassPrimaryInk()
                    .lineLimit(2)
                if let subtitle = option.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .glassSecondaryInk()
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if isCurrent {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .glassAccentForeground()
                    .accessibilityHidden(true)
            } else {
                GlassDisclosureChevron()
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct DestinationSheetHeightKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private extension View {
    func measureHeight(_ name: String) -> some View {
        background {
            GeometryReader { geo in
                Color.clear.preference(key: DestinationSheetHeightKey.self, value: [name: geo.size.height])
            }
        }
    }
}

/// Bottom sheet on phones; centered form on the open Duo and iPad.
private struct LiveFollowDestinationPresentation: ViewModifier {
    var formSizing: Bool
    var opensFull: Bool

    func body(content: Content) -> some View {
        content
            .modifier(Sizing(formSizing: formSizing, opensFull: opensFull))
            .presentationContentInteraction(.scrolls)
            .presentationCornerRadius(28)
            .presentationBackground {
                AtmosphericBackground(style: .full)
                    .ignoresSafeArea()
            }
            .onGlassShell()
    }

    private struct Sizing: ViewModifier {
        var formSizing: Bool
        var opensFull: Bool

        func body(content: Content) -> some View {
            if formSizing {
                if #available(iOS 18.0, *) {
                    content
                        .presentationSizing(.form)
                        .presentationDetents([.large])
                } else {
                    content.presentationDetents([.large])
                }
            } else if opensFull {
                content.presentationDetents([.large])
            } else {
                content.presentationDetents([.medium, .large])
            }
        }
    }
}
