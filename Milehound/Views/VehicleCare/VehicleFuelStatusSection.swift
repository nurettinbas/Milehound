import SwiftUI

/// Estimated tank level, range, and how far trip estimates drifted from the last measured fill-up.
/// Hidden for electric vehicles; shows a setup hint until a tank size and one full fill exist.
struct VehicleFuelStatusSection: View {
    let vehicleID: UUID

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette
    @State private var insight: VehicleFuelInsight?
    @State private var reloadToken = 0

    var body: some View {
        Group {
            if let insight {
                Section {
                    content(insight)
                } header: {
                    Text(L10n.string("vehicles.fuel_status.section"))
                } footer: {
                    Text(L10n.string("vehicles.fuel_status.footer"))
                        .font(.caption)
                }
            }
        }
        .task(id: TaskKey(vehicleID: vehicleID, token: reloadToken)) {
            insight = await MilehoundQueryEngine.shared.fuelInsight(vehicleID: vehicleID)
        }
        .onStoreSave { reloadToken &+= 1 }
    }

    @ViewBuilder
    private func content(_ insight: VehicleFuelInsight) -> some View {
        if let level = insight.level {
            levelRow(level)
                .glassRow(position: insight.deviationPercent == nil ? .only : .first)
        } else {
            Text(setupHint(insight))
                .font(.subheadline)
                .glassSecondaryInk()
                .accessibilityIdentifier("vehicle.fuelStatus.setup")
                .glassRow(position: insight.deviationPercent == nil ? .only : .first)
        }
        if let deviation = insight.deviationPercent {
            Label(Self.deviationText(deviation), systemImage: "gauge.with.dots.needle.50percent")
                .font(.subheadline)
                .glassSecondaryInk()
                .accessibilityIdentifier("vehicle.fuelStatus.deviation")
                .glassRow(position: .last)
        }
    }

    private func levelRow(_ level: FuelTankLevel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(
                    String(format: L10n.string("vehicles.fuel_status.litres"), Self.litres(level.litres), Self.litres(level.capacity)),
                    systemImage: FuelTankLevelEstimator.isLow(level) ? "fuelpump.exclamationmark" : "fuelpump"
                )
                .glassPrimaryInk()
                Spacer(minLength: 8)
                if let range = level.rangeKm {
                    Text(String(format: L10n.string("vehicles.fuel_status.range"), DateFormatters.formatDistance(range * 1_000)))
                        .font(.subheadline.weight(.semibold))
                        .glassPrimaryInk()
                        .accessibilityIdentifier("vehicle.fuelStatus.range")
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
        let since = level.lastFullFill.formatted(.dateTime.day().month(.abbreviated).locale(DateFormatters.currentLocale))
        let key = level.basis == .measured ? "vehicles.fuel_status.basis.measured" : "vehicles.fuel_status.basis.setting"
        return String(format: L10n.string(key), since)
    }

    static func litres(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)).locale(DateFormatters.currentLocale))
    }

    static func deviationText(_ percent: Double) -> String {
        let rounded = Int(percent.rounded())
        if abs(rounded) < 2 { return L10n.string("vehicles.fuel_status.deviation.on_target") }
        let key = rounded > 0 ? "vehicles.fuel_status.deviation.more" : "vehicles.fuel_status.deviation.less"
        return String(format: L10n.string(key), abs(rounded))
    }

    private struct TaskKey: Hashable {
        var vehicleID: UUID
        var token: Int
    }
}
