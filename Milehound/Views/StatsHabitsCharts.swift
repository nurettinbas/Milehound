import Charts
import SwiftUI

enum StatsHabitsMetrics {
    static let plotHeight: CGFloat = 200
    /// Question + answer lines, spacing, plot.
    static let contentHeight: CGFloat = 256
}

/// One habits page: the question, its answer in words, then the chart.
struct StatsHabitPage<Plot: View>: View {
    let question: String
    let answer: String
    @ViewBuilder let plot: () -> Plot

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(question)
                    .font(.caption)
                    .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                Text(answer)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GlassText.primary(for: colorScheme))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)

            plot()
                .frame(height: StatsHabitsMetrics.plotHeight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(question)
        .accessibilityValue(answer)
    }
}

// MARK: - When

/// Weekday × two-hour grid. One `Canvas`, not 84 views.
struct StatsHourHeatmapChart: View {
    let heatmap: StatsHourHeatmap

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    private static let gutter: CGFloat = 34
    private static let axisHeight: CGFloat = 16
    private static let gap: CGFloat = 3

    var body: some View {
        let labels = StatsHabitsText.shortWeekdays(heatmap.weekdays)
        let ink = StatsChartTheme.axisLabelInk
        let empty = Color.white.opacity(colorScheme == .dark ? 0.07 : 0.14)
        let fill = colorScheme == .dark ? shellPalette.tintColor(for: .dark) : Color.white

        Canvas { context, size in
            let slots = StatsHourHeatmap.slotsPerDay
            let cellWidth = (size.width - Self.gutter) / CGFloat(slots)
            let cellHeight = (size.height - Self.axisHeight) / CGFloat(max(heatmap.weekdays.count, 1))

            for row in heatmap.weekdays.indices {
                let y = CGFloat(row) * cellHeight
                context.draw(
                    Text(labels[row]).font(.system(size: 10, weight: .medium)).foregroundStyle(ink),
                    at: CGPoint(x: 0, y: y + cellHeight / 2),
                    anchor: .leading
                )
                for slot in 0..<slots {
                    let cell = CGRect(
                        x: Self.gutter + CGFloat(slot) * cellWidth,
                        y: y,
                        width: cellWidth,
                        height: cellHeight
                    ).insetBy(dx: Self.gap / 2, dy: Self.gap / 2)
                    let path = Path(roundedRect: cell, cornerRadius: 4, style: .continuous)
                    context.fill(path, with: .color(empty))
                    let share = heatmap.seconds(row: row, slot: slot) / heatmap.peakSeconds
                    if share > 0 {
                        // Square root keeps short drives visible next to a long commute.
                        context.fill(path, with: .color(fill.opacity(0.2 + 0.75 * share.squareRoot())))
                    }
                }
            }

            for hour in stride(from: 0, through: 24, by: 6) {
                let x = Self.gutter + CGFloat(hour) / CGFloat(StatsHourHeatmap.slotHours) * cellWidth
                context.draw(
                    Text(String(format: "%02d", hour)).font(.system(size: 10, weight: .medium)).foregroundStyle(ink),
                    at: CGPoint(x: x, y: size.height),
                    anchor: hour == 0 ? .bottomLeading : hour == 24 ? .bottomTrailing : .bottom
                )
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - Ahead or behind

struct StatsCumulativeDistanceChart: View {
    let data: StatsCumulativeDistance
    let currentLabel: String
    let previousLabel: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette

    var body: some View {
        let dayTitle = L10n.string("stats.chart.day")
        let distanceTitle = L10n.string("stats.chart.distance_km")
        let currentInk = colorScheme == .dark ? shellPalette.tintColor(for: .dark) : Color.white
        let previousInk = Color.white.opacity(0.55)

        VStack(alignment: .leading, spacing: 6) {
            Chart {
                ForEach(data.previous) { point in
                    LineMark(
                        x: .value(dayTitle, point.day),
                        y: .value(distanceTitle, point.kilometers),
                        series: .value("series", "previous")
                    )
                    .foregroundStyle(previousInk)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 4]))
                }
                ForEach(data.current) { point in
                    LineMark(
                        x: .value(dayTitle, point.day),
                        y: .value(distanceTitle, point.kilometers),
                        series: .value("series", "current")
                    )
                    .foregroundStyle(currentInk)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                if let last = data.current.last {
                    PointMark(
                        x: .value(dayTitle, last.day),
                        y: .value(distanceTitle, last.kilometers)
                    )
                    .foregroundStyle(currentInk)
                    .symbolSize(45)
                }
            }
            .chartXScale(domain: 1...max(data.dayCount, 2))
            .chartXAxis {
                AxisMarks(values: axisDays) { value in
                    if let day = value.as(Int.self) {
                        AxisValueLabel(anchor: day == 1 ? .topLeading : .top) {
                            Text(dateLabel(day))
                                .font(.caption2)
                                .foregroundStyle(StatsChartTheme.axisLabelInk)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .chartStatsQuietYAxisStyle()
            .chartStatsYAxisUnit(distanceTitle)

            HStack(spacing: 14) {
                legend(currentLabel, ink: currentInk, dashed: false)
                if data.hasPrevious {
                    legend(previousLabel, ink: previousInk, dashed: true)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
    }

    /// Four evenly spaced days, leaving the right edge free so no date is clipped.
    private var axisDays: [Int] {
        let step = max(1, Int((Double(data.dayCount) / 4).rounded(.up)))
        return Array(stride(from: 1, through: data.dayCount, by: step))
    }

    private func dateLabel(_ day: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: day - 1, to: data.startDay) ?? data.startDay
        return DateFormatters.chartDay.string(from: date)
    }

    private func legend(_ title: String, ink: Color, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1.5))
                path.addLine(to: CGPoint(x: 16, y: 1.5))
            }
            .stroke(ink, style: StrokeStyle(lineWidth: dashed ? 2 : 3, dash: dashed ? [4, 4] : []))
            .frame(width: 16, height: 3)
            Text(title)
                .font(.caption2)
                .foregroundStyle(StatsTextColor.secondary(for: colorScheme))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

// MARK: - How far

struct StatsTripLengthsChart: View {
    let lengths: StatsTripLengths

    var body: some View {
        let bands = StatsTripLengthBand.allCases
        Chart(bands) { band in
            BarMark(
                x: .value(L10n.string("stats.chart.distance_km"), StatsHabitsText.bandLabel(band)),
                y: .value(L10n.string("stats.chart.trips_count"), lengths.counts[band.rawValue])
            )
            .foregroundStyle(StatsChartTheme.tripCountBarFill)
            .cornerRadius(StatsChartTheme.barCornerRadius)
            .annotation(position: .top, spacing: 3) {
                StatsBarValueLabel(text: "\(lengths.counts[band.rawValue])", barCount: bands.count)
            }
        }
        .chartXScale(domain: bands.map(StatsHabitsText.bandLabel))
        .chartBarValueHeadroom(maxValue: Double(lengths.counts.max() ?? 0))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel(centered: true) {
                    Text(value.as(String.self) ?? "")
                        .font(.caption2)
                        .foregroundStyle(StatsChartTheme.axisLabelInk)
                }
            }
        }
    }
}

// MARK: - Words

enum StatsHabitsText {
    private static func symbols(_ weekdays: [Int], _ path: KeyPath<Calendar, [String]>) -> [String] {
        var calendar = Calendar.current
        calendar.locale = DateFormatters.currentLocale
        let names = calendar[keyPath: path]
        return weekdays.map { names.indices.contains($0 - 1) ? names[$0 - 1] : "" }
    }

    static func shortWeekdays(_ weekdays: [Int]) -> [String] {
        symbols(weekdays, \.shortStandaloneWeekdaySymbols)
    }

    static func peak(_ heatmap: StatsHourHeatmap) -> String {
        let day = symbols([heatmap.peakWeekday], \.standaloneWeekdaySymbols)[0]
        let start = heatmap.peakStartHour
        let hours = String(format: "%02d:00–%02d:00", start, start + StatsHourHeatmap.slotHours)
        return String(format: L10n.string("stats.habits.when.answer"), day, hours)
    }

    static func pace(_ data: StatsCumulativeDistance) -> String {
        guard data.hasPrevious else {
            return String(
                format: L10n.string("stats.habits.pace.total"),
                DateFormatters.formatDistance(data.currentMeters)
            )
        }
        // Under 100 m both sides print the same distance.
        guard abs(data.differenceMeters) >= 100 else { return L10n.string("stats.habits.pace.same") }
        let key = data.differenceMeters > 0 ? "stats.habits.pace.more" : "stats.habits.pace.less"
        return String(format: L10n.string(key), DateFormatters.formatDistance(abs(data.differenceMeters)))
    }

    static func bandLabel(_ band: StatsTripLengthBand) -> String {
        switch band {
        case .upTo5: "0–5 km"
        case .upTo15: "5–15 km"
        case .upTo50: "15–50 km"
        case .over50: "50+ km"
        }
    }

    static func topLength(_ lengths: StatsTripLengths) -> String {
        let band = lengths.topBand
        let percent = Int((lengths.share(of: band) * 100).rounded())
        return String(format: L10n.string("stats.habits.length.answer"), bandLabel(band), percent)
    }
}
