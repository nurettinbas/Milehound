import SwiftUI
import UIKit

// MARK: - Shared motion

/// One-shot reveals for the Recap insight cards. Each card plays once per launch, then rests
/// as a static frame: no clock, no `TimelineView`, no per-frame state after the reveal.
@MainActor
enum RecapInsightReveal {
    private static var played = Set<String>()

    static var playsMotion: Bool {
        !UITestSupport.isEnabled && !UITestSupport.isUnitTesting
    }

    /// True while `id` still has its reveal ahead of it.
    static func isPending(_ id: String, reduceMotion: Bool) -> Bool {
        playsMotion && !reduceMotion && !played.contains(id)
    }

    /// True the first time `id` asks in this launch. Later mounts start settled.
    static func claim(_ id: String, reduceMotion: Bool) -> Bool {
        guard playsMotion, !reduceMotion else { return false }
        return played.insert(id).inserted
    }

    static let sweep = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 1.1)
    /// Explore: slow and close to even, so the light is seen travelling from city to city.
    static let constellation = Animation.timingCurve(0.35, 0.1, 0.45, 1, duration: 2.8)
    static let tile = Animation.spring(response: 0.5, dampingFraction: 0.82)
}

/// Interpolates a number and formats every frame. Only animates while the reveal runs.
struct RecapCountUpText: View, Animatable {
    var value: Double
    let format: (Double) -> String

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(format(value))
    }
}

/// Insight palette: stop 0 is the shell tint; later stops rotate the hue so segments stay distinct
/// in every theme and in Light and Dark.
enum RecapInsightInk {
    static let hueOffsets: [Double] = [0, 180, 90, 270, 40]

    static func color(_ index: Int, scheme: ColorScheme, palette: ShellPalette) -> Color {
        let tint = palette.atmosphere(for: scheme).tint
        let offset = hueOffsets[min(max(index, 0), hueOffsets.count - 1)]
        return offset == 0 ? tint.color : tint.rotatedInk(degrees: offset, for: scheme).color
    }
}

enum RecapInsightMetrics {
    /// Taller than the forecast poster so the constellation has a band between title and headline.
    static let explorePosterHeight: CGFloat = 212
}

enum RecapInsightFormat {
    static func cities(_ count: Int) -> String {
        L10n.string(count == 1 ? "recap.explore.city" : "recap.explore.cities")
    }

    static func countries(_ count: Int) -> String {
        L10n.string(count == 1 ? "recap.explore.country" : "recap.explore.countries")
    }

    static func date(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted)
                .locale(DateFormatters.currentLocale)
        )
    }

    static func monthShort(_ month: Int) -> String {
        var calendar = Calendar.current
        calendar.locale = DateFormatters.currentLocale
        let symbols = calendar.shortStandaloneMonthSymbols
        return symbols.indices.contains(month - 1) ? symbols[month - 1] : "\(month)"
    }

    static func monthLong(_ month: Int) -> String {
        var calendar = Calendar.current
        calendar.locale = DateFormatters.currentLocale
        let symbols = calendar.standaloneMonthSymbols
        return symbols.indices.contains(month - 1) ? symbols[month - 1].localizedCapitalized : "\(month)"
    }

    static func flag(_ countryCode: String) -> String {
        let base: UInt32 = 127_397
        var result = ""
        for scalar in countryCode.uppercased().unicodeScalars {
            guard let flag = UnicodeScalar(base + scalar.value) else { return "" }
            result.unicodeScalars.append(flag)
        }
        return result
    }

    static func percent(_ share: Double) -> String {
        share.formatted(.percent.precision(.fractionLength(0)).locale(DateFormatters.currentLocale))
    }

    static func integer(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number.locale(DateFormatters.currentLocale))
    }
}

/// Card chrome shared by the three insight cards: press-to-open plus the corner expand glyph.
private struct RecapInsightCardShell<Content: View>: View {
    let isExpanded: Bool
    let showsExpandControl: Bool
    var posterInsets: Bool = false
    let accessibilityID: String
    let accessibilityLabel: String
    let accessibilityValue: String
    let onOpen: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onOpen) {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.milehoundCardPress)
            .allowsHitTesting(!isExpanded)
            if showsExpandControl {
                Button(action: onOpen) {
                    GlassToolbarSymbol(systemName: "arrow.up.left.and.arrow.down.right")
                        .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.glassPlainHit)
                .accessibilityHidden(true)
                .allowsHitTesting(!isExpanded)
                .padding(.top, posterInsets ? StatsCardTokens.expandGlyphPosterInsets.top : 0)
                .padding(.trailing, posterInsets ? StatsCardTokens.expandGlyphPosterInsets.trailing : 0)
                .offset(posterInsets ? .zero : StatsCardTokens.expandGlyphOffset)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(accessibilityID)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
    }
}

private struct RecapInsightTitle: View {
    let key: String
    var year: Int?
    var reservesExpandSlot = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 6) {
            Text(L10n.string(key))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
            if let year {
                Text(verbatim: String(year))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(StatsTextColor.tertiary(for: colorScheme))
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.trailing, reservesExpandSlot ? 44 : 0)
    }
}

/// Frame of each insight card, for the expand anchor.
struct RecapInsightCardFrameKey: PreferenceKey {
    static var defaultValue: [RecapCardExpandKind: CGRect] { [:] }

    static func reduce(value: inout [RecapCardExpandKind: CGRect], nextValue: () -> [RecapCardExpandKind: CGRect]) {
        for (kind, frame) in nextValue() where frame.width > 1 && frame.height > 1 {
            value[kind] = frame
        }
    }
}

extension View {
    func recapInsightCardFrame(_ kind: RecapCardExpandKind) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: RecapInsightCardFrameKey.self,
                    value: [kind: proxy.frame(in: .global)]
                )
            }
        }
    }
}

// MARK: - Explore

extension RecapExploreSummary {
    /// The most visited cities, drawn in first-visit order. Capped so the Canvas stays cheap.
    var constellationPlaces: [RecapExplorePlace] {
        Array(places.filter { $0.latitude != nil && $0.longitude != nil }.prefix(48))
            .sorted { $0.firstVisit < $1.firstVisit }
    }
}

struct RecapExploreCard: View {
    let summary: RecapExploreSummary
    let year: Int
    var isExpanded: Bool = false
    var showsTitle: Bool = true
    var showsExpandControl: Bool = true
    var onOpen: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var progress: CGFloat = 1

    var body: some View {
        RecapInsightCardShell(
            isExpanded: isExpanded,
            showsExpandControl: showsExpandControl,
            posterInsets: true,
            accessibilityID: "recap.insight.explore",
            accessibilityLabel: L10n.string("recap.explore.title"),
            accessibilityValue: accessibilityValue,
            onOpen: onOpen
        ) {
            poster
        }
        .recapReveal("explore", isEnabled: summary.hasData, animation: RecapInsightReveal.constellation, progress: $progress)
    }

    private var poster: some View {
        ZStack(alignment: .topLeading) {
            // The headline at the bottom, and the title when it is on the artwork, stay clear of the stars.
            RecapExploreConstellation(
                progress: progress,
                places: summary.constellationPlaces,
                insets: EdgeInsets(top: showsTitle ? 48 : 18, leading: 40, bottom: 74, trailing: 40)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 6) {
                if showsTitle {
                    RecapInsightTitle(key: "recap.explore.title", reservesExpandSlot: showsExpandControl)
                }
                Spacer(minLength: 0)
                if summary.hasData {
                    RecapExploreHeadline(summary: summary, year: year, progress: progress)
                } else {
                    Text(L10n.string("recap.explore.empty"))
                        .font(.caption)
                        .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(StatsCardTokens.contentInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, minHeight: summary.hasData ? RecapInsightMetrics.explorePosterHeight : StatsCardTokens.posterHeight)
        .clipShape(RoundedRectangle(cornerRadius: StatsCardTokens.radius, style: .continuous))
    }

    private var accessibilityValue: String {
        guard summary.hasData else { return L10n.string("recap.explore.empty") }
        return [
            "\(summary.placeCount) \(RecapInsightFormat.cities(summary.placeCount))",
            "\(summary.countryCodes.count) \(RecapInsightFormat.countries(summary.countryCodes.count))",
            "\(summary.newPlaceCount) \(L10n.string("recap.explore.new"))"
        ].joined(separator: ", ")
    }
}

private struct RecapExploreHeadline: View {
    let summary: RecapExploreSummary
    let year: Int
    var progress: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                RecapCountUpText(value: Double(summary.placeCount) * Double(progress)) { RecapInsightFormat.integer($0) }
                    .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
                    .glassAccentForeground()
                Text(RecapInsightFormat.cities(summary.placeCount))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
            }
            HStack(spacing: 6) {
                Text(verbatim: String(year)).monospacedDigit()
                Text("·").foregroundStyle(StatsTextColor.tertiary(for: colorScheme))
                Text("\(summary.countryCodes.count) \(RecapInsightFormat.countries(summary.countryCodes.count))")
                if !summary.countryCodes.isEmpty {
                    Text(summary.countryCodes.prefix(6).map(RecapInsightFormat.flag).joined(separator: " "))
                }
                if summary.newPlaceCount > 0 {
                    Text("·").foregroundStyle(StatsTextColor.tertiary(for: colorScheme))
                    Text("+\(summary.newPlaceCount) \(L10n.string("recap.explore.new"))")
                        .glassAccentForeground()
                }
                Spacer(minLength: 0)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }
}

struct RecapExploreExpandOverlay: View {
    @Bindable var model: RecapExpandModel
    var onClose: () -> Void
    var onSwipeClose: () -> Void

    var body: some View {
        RecapInsightExpandChrome(
            titleKey: "recap.explore.detail.title",
            identifier: "recap.insight.explore.expanded",
            onClose: onClose,
            onSwipeClose: onSwipeClose
        ) {
            RecapExploreDetail(summary: model.insights?.explore ?? .empty, year: model.insights?.year)
        }
    }
}

private struct RecapExploreDetail: View {
    let summary: RecapExploreSummary
    let year: Int?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RecapExploreConstellation(progress: progress, places: summary.constellationPlaces, labelLimit: 8)
                .frame(height: 260)
                .frame(maxWidth: .infinity)
                .statsNestedPanel()
            HStack(spacing: 10) {
                RecapStatTile(titleKey: summary.placeCount == 1 ? "recap.explore.city" : "recap.explore.cities", value: Double(summary.placeCount), progress: progress)
                RecapStatTile(titleKey: summary.countryCodes.count == 1 ? "recap.explore.country" : "recap.explore.countries", value: Double(summary.countryCodes.count), progress: progress)
                RecapStatTile(titleKey: "recap.explore.new", value: Double(summary.newPlaceCount), progress: progress)
            }
            if !summary.countryCodes.isEmpty {
                Text(summary.countryCodes.map(RecapInsightFormat.flag).joined(separator: "  "))
                    .font(.title2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .statsNestedPanel()
                    .accessibilityLabel(L10n.string("recap.explore.countries"))
            }
            LazyVStack(spacing: 8) {
                ForEach(summary.places) { place in
                    placeRow(place)
                }
            }
        }
        .onAppear {
            guard progress == 0 else { return }
            if reduceMotion || !RecapInsightReveal.playsMotion {
                progress = 1
            } else {
                withAnimation(RecapInsightReveal.constellation.delay(0.3)) { progress = 1 }
            }
        }
    }

    private func placeRow(_ place: RecapExplorePlace) -> some View {
        HStack(spacing: 10) {
            Text(place.countryCode.map(RecapInsightFormat.flag) ?? "📍")
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(place.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if place.isNew {
                        Text(L10n.string("recap.explore.new"))
                            .font(.caption2.weight(.bold))
                            .statsThemeChip()
                    }
                }
                Text(String(format: L10n.string("recap.explore.first_visit"), RecapInsightFormat.date(place.firstVisit)))
                    .font(.caption)
                    .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
            }
            Spacer(minLength: 8)
            Text("\(place.visits)×")
                .font(.body.weight(.semibold).monospacedDigit())
                .glassAccentForeground()
        }
        .statsNestedPanel()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Records

enum RecapRecordCopy {
    static func title(_ kind: RecapRecordKind) -> String {
        L10n.string("recap.records.kind.\(kind.rawValue)")
    }

    static func value(_ record: RecapPersonalRecord, scaled fraction: Double = 1) -> String {
        let value = record.value * fraction
        switch record.kind {
        case .longestTrip, .biggestDay:
            return DateFormatters.formatDistance(value)
        case .topSpeed:
            return L10n.formatSpeedKmh(value * 3.6)
        case .longestDrive:
            return DateFormatters.formatDuration(value)
        case .longestStreak:
            return String(format: L10n.string("recap.records.streak_days"), Int(value.rounded()))
        case .mostEfficient:
            return FuelCostCalculator.formatRatePer100(max(value, 0.01), isElectric: record.isElectric) ?? "—"
        }
    }
}

struct RecapRecordsCard: View {
    let records: [RecapPersonalRecord]
    var isExpanded: Bool = false
    var showsTitle: Bool = true
    var showsExpandControl: Bool = true
    var onOpen: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var progress: CGFloat = 1

    /// This year's records lead, then the catalog order.
    private var featured: [RecapPersonalRecord] {
        let ranked = records.enumerated().sorted { lhs, rhs in
            if lhs.element.isThisYear != rhs.element.isThisYear { return lhs.element.isThisYear }
            return lhs.offset < rhs.offset
        }
        return Array(ranked.map(\.element).prefix(3))
    }

    var body: some View {
        RecapInsightCardShell(
            isExpanded: isExpanded,
            showsExpandControl: showsExpandControl,
            accessibilityID: "recap.insight.records",
            accessibilityLabel: L10n.string("recap.records.title"),
            accessibilityValue: featured.map { "\(RecapRecordCopy.title($0.kind)) \(RecapRecordCopy.value($0))" }.joined(separator: ", "),
            onOpen: onOpen
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if showsTitle {
                    RecapInsightTitle(key: "recap.records.title", reservesExpandSlot: showsExpandControl)
                }
                if records.isEmpty {
                    Text(L10n.string("recap.records.empty"))
                        .font(.caption)
                        .foregroundStyle(StatsTextColor.tertiary(for: colorScheme))
                } else {
                    tiles
                }
            }
            .padding(.vertical, 4)
        }
        .recapReveal("records", isEnabled: !records.isEmpty, progress: $progress)
    }

    @ViewBuilder
    private var tiles: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        layout {
            ForEach(Array(featured.enumerated()), id: \.element.id) { index, record in
                RecapRecordTile(record: record, progress: Double(progress))
                    .opacity(progress > 0 ? 1 : 0)
                    .offset(y: progress > 0 ? 0 : 12)
                    .scaleEffect(progress > 0 ? 1 : 0.94)
                    .animation(RecapInsightReveal.tile.delay(Double(index) * 0.07), value: progress > 0)
            }
        }
    }
}

private struct RecapRecordTile: View {
    let record: RecapPersonalRecord
    var progress: Double
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                RecapRecordGlyph(kind: record.kind, size: 28)
                Spacer(minLength: 4)
                if record.isThisYear {
                    Circle()
                        .fill(RecapInsightInk.color(1, scheme: colorScheme, palette: shellPalette))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
            }
            RecapCountUpText(value: progress) { RecapRecordCopy.value(record, scaled: $0) }
                .font(.subheadline.weight(.bold).monospacedDigit())
                .glassAccentForeground()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(RecapRecordCopy.title(record.kind))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .statsNestedPanel()
    }
}

private struct RecapRecordGlyph: View {
    let kind: RecapRecordKind
    var size: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    var body: some View {
        let ink = RecapInsightInk.color(0, scheme: colorScheme, palette: shellPalette)
        Image(systemName: kind.systemImage)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(Circle().fill(ink.opacity(0.16)))
            .accessibilityHidden(true)
    }
}

struct RecapRecordsExpandOverlay: View {
    @Bindable var model: RecapExpandModel
    var onClose: () -> Void
    var onSwipeClose: () -> Void

    var body: some View {
        RecapInsightExpandChrome(
            titleKey: "recap.records.detail.title",
            identifier: "recap.insight.records.expanded",
            onClose: onClose,
            onSwipeClose: onSwipeClose
        ) {
            RecapRecordsDetail(records: model.insights?.records ?? [])
        }
    }
}

private struct RecapRecordsDetail: View {
    let records: [RecapPersonalRecord]
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if records.isEmpty {
                Text(L10n.string("recap.records.empty"))
                    .font(.subheadline)
                    .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                    .statsNestedPanel()
            }
            ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                row(record)
                    .opacity(progress > 0 ? 1 : 0)
                    .offset(y: progress > 0 ? 0 : 16)
                    .animation(RecapInsightReveal.tile.delay(0.3 + Double(index) * 0.06), value: progress > 0)
            }
        }
        .onAppear {
            guard progress == 0 else { return }
            if reduceMotion || !RecapInsightReveal.playsMotion {
                progress = 1
            } else {
                withAnimation(RecapInsightReveal.sweep.delay(0.3)) { progress = 1 }
            }
        }
    }

    private func row(_ record: RecapPersonalRecord) -> some View {
        HStack(alignment: .center, spacing: 12) {
            RecapRecordGlyph(kind: record.kind, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(RecapRecordCopy.title(record.kind))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                    if record.isThisYear {
                        Text(L10n.string("recap.records.this_year"))
                            .font(.caption2.weight(.bold))
                            .statsThemeChip()
                    }
                }
                RecapCountUpText(value: progress) { RecapRecordCopy.value(record, scaled: $0) }
                    .font(.title2.weight(.bold).monospacedDigit())
                    .glassAccentForeground()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text([RecapInsightFormat.date(record.date), record.route].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(StatsTextColor.tertiary(for: colorScheme))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .statsNestedPanel()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RecapRecordCopy.title(record.kind))
        .accessibilityValue(
            [RecapRecordCopy.value(record), RecapInsightFormat.date(record.date), record.route]
                .compactMap { $0 }
                .joined(separator: ", ")
        )
    }
}

// MARK: - Fuel

struct RecapFuelSegment: Identifiable, Equatable {
    let id: String
    let volume: Double
    let ink: Int

    var titleKey: String { "recap.fuel.segment.\(id)" }

    static func segments(for summary: RecapFuelSummary) -> [RecapFuelSegment] {
        [
            RecapFuelSegment(id: "efficient", volume: summary.efficientVolume, ink: 0),
            RecapFuelSegment(id: "idle", volume: summary.idleVolume, ink: 1),
            RecapFuelSegment(id: "stopgo", volume: summary.stopGoVolume, ink: 2),
            RecapFuelSegment(id: "cold", volume: summary.coldStartVolume, ink: 3),
            RecapFuelSegment(id: "speed", volume: summary.speedVolume, ink: 4)
        ].filter { $0.volume > 0 }
    }
}

/// Donut of where the fuel went. Arcs sweep in once; at `progress == 1` it is a still frame.
struct RecapFuelRing: View, Animatable {
    var progress: CGFloat
    let segments: [RecapFuelSegment]
    var lineWidth: CGFloat = 12

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let total = segments.reduce(0) { $0 + $1.volume }
            let radius = min(size.width, size.height) / 2 - lineWidth / 2 - 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            var track = Path()
            track.addArc(center: center, radius: radius, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
            context.stroke(track, with: .color(GlassText.tertiary(for: colorScheme).opacity(0.18)), lineWidth: lineWidth)
            guard total > 0 else { return }
            let gap = segments.count > 1 ? 1.5 : 0
            var start = -90.0
            let sweepTotal = 360.0 * Double(progress)
            for segment in segments {
                let full = 360.0 * segment.volume / total
                let available = max(0, min(full, sweepTotal - (start + 90)))
                guard available > 0 else { break }
                let drawn = max(0.1, available - gap)
                var arc = Path()
                arc.addArc(
                    center: center,
                    radius: radius,
                    startAngle: .degrees(start),
                    endAngle: .degrees(start + drawn),
                    clockwise: false
                )
                let ink = RecapInsightInk.color(segment.ink, scheme: colorScheme, palette: shellPalette)
                context.stroke(arc, with: .color(ink.opacity(0.22)), style: StrokeStyle(lineWidth: lineWidth + 5, lineCap: .butt))
                context.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                start += full
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum RecapFuelCopy {
    static func rate(_ summary: RecapFuelSummary, _ rate: Double) -> String {
        FuelCostCalculator.formatRatePer100(rate, isElectric: summary.isElectric) ?? "—"
    }

    static func volume(_ summary: RecapFuelSummary, _ volume: Double) -> String {
        FuelCostCalculator.formatVolumeAmount(volume, isElectric: summary.isElectric) ?? "—"
    }
}

struct RecapFuelCard: View {
    let summary: RecapFuelSummary
    let currencyCode: String
    let year: Int
    var isExpanded: Bool = false
    var showsTitle: Bool = true
    var showsExpandControl: Bool = true
    var onOpen: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var progress: CGFloat = 1

    var body: some View {
        RecapInsightCardShell(
            isExpanded: isExpanded,
            showsExpandControl: showsExpandControl,
            accessibilityID: "recap.insight.fuel",
            accessibilityLabel: L10n.string("recap.fuel.title"),
            accessibilityValue: accessibilityValue,
            onOpen: onOpen
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if showsTitle {
                    RecapInsightTitle(key: "recap.fuel.title", year: year, reservesExpandSlot: showsExpandControl)
                }
                if summary.hasData {
                    content
                } else {
                    Text(L10n.string("recap.fuel.empty"))
                        .font(.caption)
                        .foregroundStyle(StatsTextColor.tertiary(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        }
        .recapReveal("fuel", isEnabled: summary.hasData, progress: $progress)
    }

    private var content: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RecapFuelRing(progress: progress, segments: RecapFuelSegment.segments(for: summary), lineWidth: 10)
                if let score = summary.efficiencyScore {
                    VStack(spacing: 0) {
                        RecapCountUpText(value: score * Double(progress)) { RecapInsightFormat.integer($0) }
                            .font(.title3.weight(.bold).monospacedDigit())
                            .glassAccentForeground()
                        Text(L10n.string("recap.fuel.score_short"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(StatsTextColor.tertiary(for: colorScheme))
                    }
                }
            }
            .frame(width: 92, height: 92)
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string("recap.fuel.average"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                RecapCountUpText(value: summary.averageRatePer100 * Double(progress)) {
                    RecapFuelCopy.rate(summary, max($0, 0.01))
                }
                .font(.title3.weight(.bold).monospacedDigit())
                .glassAccentForeground()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                if summary.lossVolume > 0 {
                    Text(String(
                        format: L10n.string("recap.fuel.lost"),
                        RecapInsightFormat.percent(summary.lossShare),
                        FuelCostCalculator.formatCost(summary.lossVolume * summary.unitPrice, currencyCode: currencyCode)
                    ))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                }
                legend
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The two biggest losses, so the card says where the fuel went without opening.
    private var legend: some View {
        let losses = RecapFuelSegment.segments(for: summary)
            .filter { $0.id != "efficient" }
            .sorted { $0.volume > $1.volume }
            .prefix(2)
        return HStack(spacing: 10) {
            ForEach(Array(losses)) { segment in
                RecapFuelLegendDot(segment: segment)
            }
        }
    }

    private var accessibilityValue: String {
        guard summary.hasData else { return L10n.string("recap.fuel.empty") }
        var parts = ["\(L10n.string("recap.fuel.average")) \(RecapFuelCopy.rate(summary, summary.averageRatePer100))"]
        if let score = summary.efficiencyScore {
            parts.append("\(L10n.string("recap.fuel.score")) \(RecapInsightFormat.integer(score))")
        }
        for segment in RecapFuelSegment.segments(for: summary) {
            parts.append("\(L10n.string(segment.titleKey)) \(RecapFuelCopy.volume(summary, segment.volume))")
        }
        return parts.joined(separator: ", ")
    }
}

private struct RecapFuelLegendDot: View {
    let segment: RecapFuelSegment
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    var body: some View {
        HStack(spacing: 4) {
            Capsule()
                .fill(RecapInsightInk.color(segment.ink, scheme: colorScheme, palette: shellPalette))
                .frame(width: 8, height: 8)
            Text(L10n.string(segment.titleKey))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                .lineLimit(1)
        }
    }
}

/// Monthly rate bars. Best month carries the theme ink, the thirstiest the contrast ink.
private struct RecapFuelMonthBars: View, Animatable {
    var progress: CGFloat
    let summary: RecapFuelSummary

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                let maxRate = summary.months.map(\.ratePer100).max() ?? 0
                guard maxRate > 0 else { return }
                let slot = size.width / 12
                let barWidth = max(4, slot * 0.56)
                let base = RecapInsightInk.color(0, scheme: colorScheme, palette: shellPalette)
                let hot = RecapInsightInk.color(1, scheme: colorScheme, palette: shellPalette)
                let best = summary.bestMonth?.month
                let worst = summary.worstMonth?.month
                for month in summary.months {
                    let index = CGFloat(month.month - 1)
                    let local = min(1, max(0, (progress - index / 16) * 1.6))
                    let height = size.height * CGFloat(month.ratePer100 / maxRate) * local
                    let rect = CGRect(x: slot * index + (slot - barWidth) / 2, y: size.height - height, width: barWidth, height: height)
                    let ink: Color = month.month == worst ? hot : base
                    let opacity = month.month == best || month.month == worst ? 1.0 : 0.5
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: barWidth / 2),
                        with: .linearGradient(
                            Gradient(colors: [ink.opacity(opacity), ink.opacity(opacity * 0.45)]),
                            startPoint: CGPoint(x: rect.midX, y: rect.minY),
                            endPoint: CGPoint(x: rect.midX, y: rect.maxY)
                        )
                    )
                }
            }
            .frame(height: 120)
            HStack(spacing: 0) {
                ForEach(1...12, id: \.self) { month in
                    Text(String(RecapInsightFormat.monthShort(month).prefix(1)))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StatsTextColor.tertiary(for: colorScheme))
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct RecapFuelExpandOverlay: View {
    @Bindable var model: RecapExpandModel
    var onClose: () -> Void
    var onSwipeClose: () -> Void

    var body: some View {
        RecapInsightExpandChrome(
            titleKey: "recap.fuel.detail.title",
            identifier: "recap.insight.fuel.expanded",
            onClose: onClose,
            onSwipeClose: onSwipeClose
        ) {
            RecapFuelDetail(summary: model.insights?.fuel ?? .empty, currencyCode: model.currencyCode)
        }
    }
}

private struct RecapFuelDetail: View {
    let summary: RecapFuelSummary
    let currencyCode: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !summary.hasData {
                Text(L10n.string("recap.fuel.empty"))
                    .font(.subheadline)
                    .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                    .statsNestedPanel()
            } else {
                hero
                breakdown
                if !summary.months.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.string("recap.fuel.monthly"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                        RecapFuelMonthBars(progress: progress, summary: summary)
                    }
                    .statsNestedPanel()
                }
                monthTiles
                HStack(spacing: 10) {
                    RecapTextTile(
                        titleKey: summary.isElectric ? "recap.fuel.total_energy" : "recap.fuel.total_volume",
                        text: RecapFuelCopy.volume(summary, summary.totalVolume)
                    )
                    RecapTextTile(
                        titleKey: "recap.fuel.total_cost",
                        text: FuelCostCalculator.formatCost(summary.totalCost, currencyCode: currencyCode)
                    )
                    RecapTextTile(titleKey: "recap.fuel.distance", text: DateFormatters.formatDistance(summary.distanceMeters))
                }
                Text(L10n.string("recap.fuel.hint"))
                    .font(.caption)
                    .foregroundStyle(StatsTextColor.tertiary(for: colorScheme))
            }
        }
        .onAppear {
            guard progress == 0 else { return }
            if reduceMotion || !RecapInsightReveal.playsMotion {
                progress = 1
            } else {
                withAnimation(RecapInsightReveal.sweep.delay(0.3)) { progress = 1 }
            }
        }
    }

    private var hero: some View {
        HStack(spacing: 18) {
            ZStack {
                RecapFuelRing(progress: progress, segments: RecapFuelSegment.segments(for: summary), lineWidth: 16)
                VStack(spacing: 2) {
                    RecapCountUpText(value: summary.averageRatePer100 * Double(progress)) {
                        $0.formatted(.number.precision(.fractionLength(1)).locale(DateFormatters.currentLocale))
                    }
                    .font(.title.weight(.bold).monospacedDigit())
                    .glassAccentForeground()
                    Text(summary.isElectric ? "kWh/100 km" : "L/100 km")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StatsTextColor.tertiary(for: colorScheme))
                }
            }
            .frame(width: 150, height: 150)
            VStack(alignment: .leading, spacing: 6) {
                if let score = summary.efficiencyScore {
                    Text(L10n.string("recap.fuel.score"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                    RecapCountUpText(value: score * Double(progress)) { "\(RecapInsightFormat.integer($0))/100" }
                        .font(.title2.weight(.bold).monospacedDigit())
                        .glassAccentForeground()
                }
                if summary.lossVolume > 0 {
                    Text(String(
                        format: L10n.string("recap.fuel.lost"),
                        RecapInsightFormat.percent(summary.lossShare),
                        FuelCostCalculator.formatCost(summary.lossVolume * summary.unitPrice, currencyCode: currencyCode)
                    ))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .statsNestedPanel()
    }

    private var breakdown: some View {
        VStack(spacing: 10) {
            ForEach(RecapFuelSegment.segments(for: summary)) { segment in
                HStack(spacing: 10) {
                    RecapFuelLegendDot(segment: segment)
                    Spacer(minLength: 8)
                    Text(RecapFuelCopy.volume(summary, segment.volume))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                    if summary.unitPrice > 0 {
                        Text(FuelCostCalculator.formatCost(segment.volume * summary.unitPrice, currencyCode: currencyCode))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .glassAccentForeground()
                            .frame(minWidth: 72, alignment: .trailing)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .statsNestedPanel()
    }

    @ViewBuilder
    private var monthTiles: some View {
        if let best = summary.bestMonth, let worst = summary.worstMonth, best.month != worst.month {
            HStack(spacing: 10) {
                RecapTextTile(
                    titleKey: "recap.fuel.best_month",
                    text: "\(RecapInsightFormat.monthLong(best.month)) · \(RecapFuelCopy.rate(summary, best.ratePer100))"
                )
                RecapTextTile(
                    titleKey: "recap.fuel.worst_month",
                    text: "\(RecapInsightFormat.monthLong(worst.month)) · \(RecapFuelCopy.rate(summary, worst.ratePer100))"
                )
            }
        }
    }
}

// MARK: - Expand chrome and tiles

/// Full-screen surface for an expanded insight card. Same chrome as the forecast overlay.
struct RecapInsightExpandChrome<Content: View>: View {
    let titleKey: String
    let identifier: String
    var onClose: () -> Void
    var onSwipeClose: () -> Void
    @ViewBuilder var content: () -> Content

    @Environment(\.milehoundLayout) private var layout

    var body: some View {
        GeometryReader { proxy in
            let window = Self.windowSafeInsets
            let topInset = max(proxy.safeAreaInsets.top, window.top, 54)
            let bottomInset = max(proxy.safeAreaInsets.bottom, window.bottom, 34)
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    if layout.pinsOverlayCloseLeading { closeButton }
                    Text(L10n.string(titleKey))
                        .font(.headline)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !layout.pinsOverlayCloseLeading { closeButton }
                }
                .padding(.leading, layout.pinsOverlayCloseLeading ? 12 : 16)
                .padding(.trailing, layout.pinsOverlayCloseLeading ? 16 : 12)
                .padding(.top, topInset)
                .padding(.bottom, 8)
                ScrollView {
                    content()
                        .frame(maxWidth: GlassTokens.paneCardMaxWidth)
                        .frame(maxWidth: .infinity)
                        .padding(16)
                        .padding(.bottom, bottomInset)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGlassShell()
            .background {
                AtmosphericBackground()
                    .allowsHitTesting(false)
            }
            .glassCard(cornerRadius: 0, contentInset: 0, frozen: true, allowsNative: false)
            .overlay {
                CardExpandBackSwipeStrip(
                    enabled: true,
                    topClearance: topInset + CardExpandBackSwipe.headerClearance,
                    onClose: onSwipeClose
                )
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
        .accessibilityAction(.escape) { onClose() }
    }

    private var closeButton: some View {
        GlassToolbarCollapseButton(accessibilityIdentifier: "\(identifier).close", action: onClose)
    }

    private static var windowSafeInsets: UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let inset = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.safeAreaInsets {
            return inset
        }
        return scenes.flatMap(\.windows).first?.safeAreaInsets
            ?? UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    }
}

private struct RecapStatTile: View {
    let titleKey: String
    let value: Double
    var progress: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            RecapCountUpText(value: value * Double(progress)) { RecapInsightFormat.integer($0) }
                .font(.title2.weight(.bold).monospacedDigit())
                .glassAccentForeground()
            Text(L10n.string(titleKey))
                .font(.caption.weight(.semibold))
                .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .statsNestedPanel()
        .accessibilityElement(children: .combine)
    }
}

private struct RecapTextTile: View {
    let titleKey: String
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.string(titleKey))
                .font(.caption.weight(.semibold))
                .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                .lineLimit(2)
            Text(text)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .glassAccentForeground()
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .statsNestedPanel()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Skeleton

/// Placeholder while a card's first build runs: the card's own height, one shimmer sweep layer,
/// no data reads. Replaced in place, so the list does not jump.
struct RecapCardSkeleton: View {
    var height: CGFloat = StatsCardTokens.posterHeight
    var showsTitle = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let fill = StatsCardFill.nested(scheme: colorScheme, palette: shellPalette, reduceTransparency: reduceTransparency)
        VStack(alignment: .leading, spacing: 10) {
            if showsTitle {
                Capsule().fill(fill).frame(width: 110, height: 12)
            }
            Spacer(minLength: 0)
            Capsule().fill(fill).frame(width: 140, height: 22)
            Capsule().fill(fill).frame(maxWidth: 220).frame(height: 10)
        }
        .padding(StatsCardTokens.contentInset)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
        .shimmer()
        .clipShape(RoundedRectangle(cornerRadius: StatsCardTokens.radius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.string("recap.loading"))
    }
}

