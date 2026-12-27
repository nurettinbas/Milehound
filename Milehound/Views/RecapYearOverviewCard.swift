import SwiftUI

/// First Recap card: the year's distance, its shape month by month, and six plain totals.
/// Everything shown is a fact about the year. Goals and locked medals live on Badges.
struct RecapYearOverviewCard: View {
    let snapshot: StatsYearAwardsSnapshot?
    let currencyCode: String
    let years: [Int]
    @Binding var selectedYear: Int
    var showsSectionTitle: Bool = true

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var progress: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsSectionTitle {
                Text(L10n.string("stats.awards.section"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
            }
            header
            if let snapshot, snapshot.hasData {
                RecapYearMonthBars(progress: progress, months: snapshot.monthlyDistances)
                tiles(snapshot)
            } else if snapshot != nil {
                Text(L10n.string("stats.awards.empty"))
                    .font(.caption)
                    .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                RecapCardSkeleton(height: 240)
            }
        }
        .recapReveal("year.\(snapshot?.year ?? 0)", isEnabled: snapshot?.hasData == true, progress: $progress)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                if let snapshot, snapshot.hasData {
                    RecapCountUpText(value: snapshot.totalDistanceMeters * Double(progress)) {
                        RecapYearOverviewCopy.wholeKilometres($0)
                    }
                    .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
                    .glassAccentForeground()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    if let change = snapshot.changeFromPreviousYear {
                        changeChip(change, previousYear: snapshot.year - 1)
                            .opacity(Double(max(0, progress - 0.6) / 0.4))
                    }
                }
            }
            Spacer(minLength: 8)
            yearControl
        }
    }

    private func changeChip(_ change: Double, previousYear: Int) -> some View {
        Label {
            Text(String(
                format: L10n.string("recap.year.change"),
                RecapInsightFormat.percent(abs(change)),
                String(previousYear)
            ))
        } icon: {
            Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
        .statsFrostChip()
        .accessibilityLabel(RecapYearOverviewCopy.changeAccessibility(change, previousYear: previousYear))
    }

    @ViewBuilder
    private var yearControl: some View {
        if years.count > 1 {
            Picker(L10n.string("stats.awards.year"), selection: $selectedYear) {
                ForEach(years, id: \.self) { year in
                    Text(String(year)).tag(year)
                }
            }
            .glassMenuPicker()
            .accessibilityIdentifier("recap.year.toggle")
            .accessibilityLabel(L10n.string("stats.awards.year"))
            .accessibilityValue(String(selectedYear))
        } else {
            Text(String(selectedYear))
                .font(.caption.weight(.semibold))
                .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                .accessibilityIdentifier("recap.year.toggle")
                .accessibilityLabel(L10n.string("stats.awards.year"))
                .accessibilityValue(String(selectedYear))
        }
    }

    private func tiles(_ snapshot: StatsYearAwardsSnapshot) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 8, alignment: .top),
            count: dynamicTypeSize.isAccessibilitySize ? 1 : 3
        )
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Array(RecapYearStat.allCases.enumerated()), id: \.element) { index, stat in
                let shown = progress > CGFloat(index) * 0.07
                RecapYearStatTile(stat: stat, value: stat.value(in: snapshot, currencyCode: currencyCode))
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown ? 0 : 10)
                    .scaleEffect(shown ? 1 : 0.94)
            }
        }
    }
}

enum RecapYearStat: String, CaseIterable {
    case trips
    case drivingTime
    case activeDays
    case averageTrip
    case busiestDay
    case spending

    var titleKey: String { self == .busiestDay ? "stats.awards.busiest_day" : "recap.year.\(rawValue)" }

    var systemImage: String {
        switch self {
        case .trips: "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .drivingTime: "clock.fill"
        case .activeDays: "calendar"
        case .averageTrip: "ruler.fill"
        case .busiestDay: "bolt.fill"
        case .spending: "creditcard.fill"
        }
    }

    func value(in snapshot: StatsYearAwardsSnapshot, currencyCode: String) -> String {
        switch self {
        case .trips: RecapInsightFormat.integer(Double(snapshot.tripCount))
        case .drivingTime: RecapYearOverviewCopy.drivingTime(snapshot.duration)
        case .activeDays: RecapInsightFormat.integer(Double(snapshot.activeDays))
        case .averageTrip: DateFormatters.formatDistance(snapshot.averageTripMeters)
        case .busiestDay: DateFormatters.formatDistance(snapshot.busiestDayMeters)
        case .spending: FuelCostCalculator.formatCost(snapshot.totalExpenses, currencyCode: currencyCode)
        }
    }
}

enum RecapYearOverviewCopy {
    /// Whole kilometres, so the count-up does not flicker through decimals.
    static func wholeKilometres(_ meters: Double) -> String {
        measurement((meters / 1_000).rounded(), UnitLength.kilometers)
    }

    /// Hours for a year of driving; minutes until the first hour.
    static func drivingTime(_ seconds: TimeInterval) -> String {
        seconds >= 3_600
            ? measurement((seconds / 3_600).rounded(), UnitDuration.hours)
            : measurement((seconds / 60).rounded(), UnitDuration.minutes)
    }

    static func changeAccessibility(_ change: Double, previousYear: Int) -> String {
        String(
            format: L10n.string(change >= 0 ? "recap.year.change.more" : "recap.year.change.less"),
            RecapInsightFormat.percent(abs(change)),
            String(previousYear)
        )
    }

    private static func measurement<U: Dimension>(_ value: Double, _ unit: U) -> String {
        Measurement(value: value, unit: unit).formatted(
            .measurement(
                width: .abbreviated,
                usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(0))
            )
            .locale(DateFormatters.currentLocale)
        )
    }
}

private struct RecapYearStatTile: View {
    let stat: RecapYearStat
    let value: String
    @ScaledMetric(relativeTo: .caption2) private var labelHeight = 14
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: stat.systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(RecapInsightInk.color(0, scheme: colorScheme, palette: shellPalette))
                .frame(height: 16)
                .accessibilityHidden(true)
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .glassPrimaryInk()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(L10n.string(stat.titleKey))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                // A label that shrinks to fit must not make its tile shorter than its neighbours.
                .frame(minHeight: labelHeight, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .statsNestedPanel()
        .accessibilityElement(children: .combine)
    }
}

/// Twelve months of distance. The bars rise as a pool of light drives from January to December;
/// at progress 1 it is a still frame. Months without a trip keep a dot on the baseline.
private struct RecapYearMonthBars: View, Animatable {
    var progress: CGFloat
    let months: [StatsYearMonthlyDistance]

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private var distances: [Int: Double] {
        Dictionary(
            months.map { (Calendar.current.component(.month, from: $0.monthStart), $0.distanceMeters) },
            uniquingKeysWith: +
        )
    }

    var body: some View {
        let distances = distances
        let peak = distances.values.max() ?? 0
        let best = distances.filter { $0.value == peak && peak > 0 }.keys.min()
        VStack(spacing: 6) {
            Canvas { context, size in
                draw(&context, size: size, distances: distances, peak: peak, best: best)
            }
            .frame(height: 84)
            HStack(spacing: 0) {
                ForEach(1...12, id: \.self) { month in
                    Text(String(RecapInsightFormat.monthShort(month).prefix(1)))
                        .font(.caption2.weight(month == best ? .bold : .semibold))
                        .foregroundStyle(
                            month == best
                                ? StatsTextColor.secondary(for: colorScheme)
                                : StatsTextColor.tertiary(for: colorScheme)
                        )
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func draw(
        _ context: inout GraphicsContext,
        size: CGSize,
        distances: [Int: Double],
        peak: Double,
        best: Int?
    ) {
        let ink = RecapInsightInk.color(0, scheme: colorScheme, palette: shellPalette)
        let slot = size.width / 12
        let barWidth = max(5, slot * 0.58)
        // Room above the tallest bar for the small overshoot.
        let plotHeight = size.height * 0.94

        for month in 1...12 {
            let midX = slot * (CGFloat(month) - 0.5)
            guard let meters = distances[month], meters > 0, peak > 0 else {
                let dot = CGRect(x: midX - 1.5, y: size.height - 3, width: 3, height: 3)
                context.fill(Path(ellipseIn: dot), with: .color(ink.opacity(0.3)))
                continue
            }
            let local = min(1, max(0, (progress - CGFloat(month - 1) * 0.05) / 0.45))
            guard local > 0 else { continue }
            let full = max(barWidth, plotHeight * CGFloat(meters / peak))
            let height = min(size.height, full * Self.settle(local))
            let rect = CGRect(x: midX - barWidth / 2, y: size.height - height, width: barWidth, height: height)
            let opacity = month == best ? 1.0 : 0.55
            context.fill(
                Path(roundedRect: rect, cornerRadius: min(barWidth, height) / 2),
                with: .linearGradient(
                    Gradient(colors: [ink.opacity(opacity), ink.opacity(opacity * 0.4)]),
                    startPoint: CGPoint(x: midX, y: rect.minY),
                    endPoint: CGPoint(x: midX, y: rect.maxY)
                )
            )
        }

        guard progress > 0, progress < 1 else { return }
        let head = CGPoint(x: size.width * min(1, progress * 1.3), y: size.height * 0.75)
        let radius = size.height * 0.8
        context.blendMode = .plusLighter
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .radialGradient(
                Gradient(colors: [ink.opacity(0.45 * Double(1 - progress)), .clear]),
                center: head,
                startRadius: 0,
                endRadius: radius
            )
        )
    }

    /// Ease-out with a 5% overshoot.
    private static func settle(_ t: CGFloat) -> CGFloat {
        let c1: CGFloat = 1.1, c3 = c1 + 1
        return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    }
}
