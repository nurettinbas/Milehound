import SwiftUI

/// Estimated tank level, range, and how far trip estimates drifted from the last measured fill-up.
/// Hidden for electric vehicles; shows a setup hint until a tank size and one full fill exist.
/// The screen loads the insight with `.loadsVehicleFuelInsight`: a task on an empty List section never runs.
struct VehicleFuelStatusSection: View {
    let insight: VehicleFuelInsight?

    var body: some View {
        if let insight {
            Section {
                VehicleFuelStatusRows(insight: insight)
            } header: {
                Text(L10n.string("vehicles.fuel_status.section"))
            } footer: {
                Text(L10n.string("vehicles.fuel_status.footer"))
                    .font(.caption)
            }
        }
    }

    static func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).locale(DateFormatters.currentLocale))
    }

    static func litres(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)).locale(DateFormatters.currentLocale))
    }

    static func deviationText(_ percent: Double, fills: Int) -> String {
        let rounded = Int(percent.rounded())
        if abs(rounded) < 2 { return String(format: L10n.string("vehicles.fuel_status.deviation.on_target"), fills) }
        let key = rounded > 0 ? "vehicles.fuel_status.deviation.more" : "vehicles.fuel_status.deviation.less"
        return String(format: L10n.string(key), fills, abs(rounded))
    }
}

private struct VehicleFuelInsightLoader: ViewModifier {
    let vehicleID: UUID
    @Binding var insight: VehicleFuelInsight?
    @State private var reloadToken = 0
    @Environment(\.loadsVehicleFuelInsight) private var loads

    private struct TaskKey: Hashable {
        var vehicleID: UUID
        var token: Int
    }

    func body(content: Content) -> some View {
        content
            .task(id: TaskKey(vehicleID: vehicleID, token: reloadToken)) {
                guard loads else { return }
                insight = await MilehoundQueryEngine.shared.fuelInsight(vehicleID: vehicleID)
            }
            .onStoreSave(ignoresRecordingBatches: true) { reloadToken &+= 1 }
    }
}

private struct LoadsVehicleFuelInsightKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// `false` keeps the fuel section from loading. Snapshot tests set it: the load is async,
    /// so the section appeared only when it happened to finish before the image was taken.
    var loadsVehicleFuelInsight: Bool {
        get { self[LoadsVehicleFuelInsightKey.self] }
        set { self[LoadsVehicleFuelInsightKey.self] = newValue }
    }
}

extension View {
    /// Attach to a view that is always on screen (the vehicle screen), then pass the value to `VehicleFuelStatusSection`.
    func loadsVehicleFuelInsight(vehicleID: UUID, into insight: Binding<VehicleFuelInsight?>) -> some View {
        modifier(VehicleFuelInsightLoader(vehicleID: vehicleID, insight: insight))
    }
}

/// Rows of the fuel section for one loaded insight.
struct VehicleFuelStatusRows: View {
    let insight: VehicleFuelInsight

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        let showsReminder = insight.level != nil
        let rowCount = 1 + (insight.deviationPercent == nil ? 0 : 1) + (showsReminder ? 1 : 0)
        if let level = insight.level {
            levelRow(level)
                .glassRow(position: GlassRowPosition.index(0, in: rowCount))
        } else if let consumed = insight.consumedSinceFullLitres, let since = insight.lastFullFill {
            Label(
                String(format: L10n.string("vehicles.fuel_status.consumed"), VehicleFuelStatusSection.litres(consumed), VehicleFuelStatusSection.shortDate(since)),
                systemImage: "fuelpump"
            )
            .font(.subheadline)
            .glassPrimaryInk()
            .accessibilityIdentifier("vehicle.fuelStatus.consumed")
            .glassRow(position: GlassRowPosition.index(0, in: rowCount))
        } else {
            Text(setupHint(insight))
                .font(.subheadline)
                .glassSecondaryInk()
                .accessibilityIdentifier("vehicle.fuelStatus.setup")
                .glassRow(position: GlassRowPosition.index(0, in: rowCount))
        }
        if let deviation = insight.deviationPercent {
            Label(VehicleFuelStatusSection.deviationText(deviation, fills: insight.deviationIntervalCount + 1), systemImage: "gauge.with.dots.needle.50percent")
                .font(.subheadline)
                .glassSecondaryInk()
                .accessibilityIdentifier("vehicle.fuelStatus.deviation")
                .glassRow(position: GlassRowPosition.index(1, in: rowCount))
        }
        if showsReminder {
            Toggle(L10n.string("vehicles.fuel_status.low_reminder"), isOn: $settings.lowFuelReminderEnabled)
                .glassToggleStyle()
                .accessibilityIdentifier("vehicle.fuelStatus.lowReminder")
                .glassRow(position: GlassRowPosition.index(rowCount - 1, in: rowCount))
        }
    }

    private func levelRow(_ level: FuelTankLevel) -> some View {
        let litresLabel = Label(
            String(format: L10n.string("vehicles.fuel_status.litres"), VehicleFuelStatusSection.litres(level.litres), VehicleFuelStatusSection.litres(level.capacity)),
            systemImage: FuelTankLevelEstimator.isLow(level) ? "fuelpump.exclamationmark" : "fuelpump"
        )
        .glassPrimaryInk()
        let rangeText = level.rangeKm.map { range in
            Text(String(format: L10n.string("vehicles.fuel_status.range"), DateFormatters.formatDistance(range * 1_000)))
                .font(.subheadline.weight(.semibold))
                .glassPrimaryInk()
                .accessibilityIdentifier("vehicle.fuelStatus.range")
        }
        return VStack(alignment: .leading, spacing: 8) {
            // Narrow panes (closed cover, split book) stack the range under the litres.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    litresLabel
                    Spacer(minLength: 8)
                    rangeText
                }
                VStack(alignment: .leading, spacing: 4) {
                    litresLabel
                    rangeText
                }
            }
            StatsShareBar(
                share: level.fraction,
                fill: FuelTankLevelEstimator.isLow(level)
                    ? GlassSemantic.paused(for: colorScheme)
                    : shellPalette.tintColor(for: colorScheme)
            )
            Text(basisText(level))
                .font(.caption)
                .glassSecondaryInk()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vehicle.fuelStatus.level")
    }

    private func setupHint(_ insight: VehicleFuelInsight) -> String {
        insight.hasTankCapacity
            ? L10n.string("vehicles.fuel_status.setup.full_fill")
            : L10n.string("vehicles.fuel_status.setup.capacity")
    }

    private func basisText(_ level: FuelTankLevel) -> String {
        let key = level.basis == .measured ? "vehicles.fuel_status.basis.measured" : "vehicles.fuel_status.basis.setting"
        return String(format: L10n.string(key), VehicleFuelStatusSection.shortDate(level.lastFullFill))
    }
}
