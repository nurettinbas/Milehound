import SwiftUI

/// Reads the receipt on the device, outlines the total row, and asks the user to confirm the amount.
/// Nothing is written to the expense until **Use this amount**.
struct ExpenseReceiptScanSheet: View {
    let fileName: String
    let onUse: (Int) -> Void
    let onDismiss: () -> Void
    /// Fuel expenses only: litres from the pump QR or text, applied with the amount.
    var onFuelFields: ((ReceiptFuelFields) -> Void)? = nil

    private enum Phase: Equatable {
        case scanning
        case found(ReceiptAmountScan)
        case notFound
        case failed
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable private var settings = AppSettings.shared
    @Namespace private var chipNamespace

    @State private var image: UIImage?
    @State private var phase: Phase = .scanning
    @State private var selected: ReceiptAmountCandidate?
    @State private var fuelFields: ReceiptFuelFields?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                receiptImage
                resultBlock
                if let litres = fuelFields?.litres, case .found = phase {
                    GlassNoticeCallout(
                        systemImage: "fuelpump.fill",
                        title: String(
                            format: L10n.string("vehicles.care.expense.receipt.scan.litres"),
                            litres.formatted(.number.precision(.fractionLength(0...2)).locale(DateFormatters.currentLocale))
                        ),
                        message: L10n.string("vehicles.care.expense.receipt.scan.litres.message"),
                        tone: .info
                    )
                    .accessibilityIdentifier("vehicles.care.expense.receipt.scan.litres")
                }
                GlassNoticeCallout(
                    systemImage: "exclamationmark.triangle.fill",
                    title: L10n.string("vehicles.care.expense.receipt.scan.warning.title"),
                    message: L10n.string("vehicles.care.expense.receipt.scan.warning.message")
                )
                .accessibilityIdentifier("vehicles.care.expense.receipt.scan.warning")
                actions
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 28)
            .milehoundReadableColumn()
        }
        .scrollIndicators(.hidden)
        .presentationDetents([.large])
        .presentationCornerRadius(28)
        .presentationBackground {
            AtmosphericBackground(style: .full)
                .ignoresSafeArea()
        }
        .onGlassShell()
        .task(id: fileName) {
            await run()
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string("vehicles.care.expense.receipt.scan.title"))
                    .font(.title3.weight(.semibold))
                    .glassPrimaryInk()
                Text(L10n.string("vehicles.care.expense.receipt.scan.on_device"))
                    .font(.caption)
                    .glassSecondaryInk()
            }
            Spacer(minLength: 12)
            GlassToolbarCircleButton(systemName: "xmark", action: onDismiss)
                .accessibilityLabel(L10n.actionClose)
                .accessibilityIdentifier("vehicles.care.expense.receipt.scan.close")
        }
    }

    private var receiptImage: some View {
        let isScanning: Bool = {
            if case .scanning = phase { return true }
            return false
        }()
        return ScanPhotoPreview(image: image, isScanning: isScanning, highlight: selected?.box)
    }

    @ViewBuilder
    private var resultBlock: some View {
        switch phase {
        case .scanning:
            HStack(spacing: 10) {
                VehicleInspectLoader(size: .inline)
                Text(L10n.string("vehicles.care.expense.receipt.scan.reading"))
                    .font(.subheadline.weight(.semibold))
                    .glassPrimaryInk()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        case .found(let scan):
            foundCard(scan)
        case .notFound, .failed:
            let key: String = phase == .failed
                ? "vehicles.care.expense.receipt.scan.failed"
                : "vehicles.care.expense.receipt.scan.not_found"
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string(key))
                    .font(.subheadline.weight(.semibold))
                    .glassPrimaryInk()
                Text(L10n.string("vehicles.care.expense.receipt.scan.type_it"))
                    .font(.footnote)
                    .glassSecondaryInk()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
            .accessibilityElement(children: .combine)
        }
    }

    private func foundCard(_ scan: ReceiptAmountScan) -> some View {
        let current = selected ?? scan.best
        let choices = [scan.best] + scan.alternates
        let kickerKey: String = scan.confidence == .labeled && current == scan.best
            ? "vehicles.care.expense.receipt.scan.found"
            : "vehicles.care.expense.receipt.scan.guess"
        return VStack(alignment: .leading, spacing: 10) {
            Text(L10n.string(kickerKey))
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .tracking(0.6)
                .glassSecondaryInk()

            Text(formattedWhole(current.wholeUnits))
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .glassPrimaryInk()
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : MilehoundMotion.cardSpring, value: current.wholeUnits)
                .accessibilityIdentifier("vehicles.care.expense.receipt.scan.amount")

            if current.hasFraction {
                Text(String(format: L10n.string("vehicles.care.expense.receipt.scan.rounded"), current.printed))
                    .font(.footnote)
                    .glassSecondaryInk()
            }

            if choices.count > 1 {
                Text(L10n.string("vehicles.care.expense.receipt.scan.other"))
                    .font(.caption.weight(.semibold))
                    .glassSecondaryInk()
                    .padding(.top, 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassChipGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach(Array(choices.enumerated()), id: \.offset) { _, candidate in
                                GlassFilterChip(
                                    title: candidate.printed,
                                    isSelected: candidate == current,
                                    namespace: chipNamespace,
                                    highlightID: "receiptAmountChip"
                                ) {
                                    MilehoundHaptics.selection()
                                    if reduceMotion {
                                        selected = candidate
                                    } else {
                                        withAnimation(MilehoundMotion.cardSpring) {
                                            selected = candidate
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .glassChipScroller()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 10) {
            if case .found(let scan) = phase {
                let current = selected ?? scan.best
                Button {
                    MilehoundHaptics.selection()
                    if let fuelFields { onFuelFields?(fuelFields) }
                    onUse(current.wholeUnits)
                } label: {
                    Text(L10n.string("vehicles.care.expense.receipt.scan.use"))
                        .frame(maxWidth: .infinity)
                }
                .milehoundProminentButton()
                .accessibilityIdentifier("vehicles.care.expense.receipt.scan.use")

                Button {
                    onDismiss()
                } label: {
                    Text(L10n.string("vehicles.care.expense.receipt.scan.reject"))
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .milehoundGlassButton()
                .accessibilityIdentifier("vehicles.care.expense.receipt.scan.reject")
            } else if phase != .scanning {
                Button {
                    onDismiss()
                } label: {
                    Text(L10n.string("vehicles.care.expense.receipt.scan.close"))
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .milehoundGlassButton()
            }
        }
    }

    // MARK: - Work

    private func run() async {
        phase = .scanning
        selected = nil
        guard let loaded = await ExpenseReceiptStore.shared.image(fileName: fileName) else {
            phase = .failed
            return
        }
        image = loaded
        do {
            let vision = try await ReceiptTextRecognizer.scan(loaded)
            let lines = vision.lines
            guard !Task.isCancelled else { return }
            if onFuelFields != nil {
                fuelFields = ReceiptFuelFieldsParser.parse(payloads: vision.barcodePayloads, lines: lines)
            }
            let next: Phase
            if let scan = ReceiptAmountParser.parse(lines) {
                next = .found(scan)
                selected = scan.best
            } else {
                next = .notFound
            }
            if reduceMotion {
                phase = next
            } else {
                withAnimation(MilehoundMotion.photoSettle) {
                    phase = next
                }
            }
            if case .found = next {
                MilehoundHaptics.selection()
            }
        } catch {
            phase = .failed
        }
    }

    private func formattedWhole(_ value: Int) -> String {
        FuelCostCalculator.formatCost(
            Double(value),
            currencyCode: settings.fuelCurrency.rawValue,
            locale: Locale(identifier: "tr_TR")
        )
    }
}
