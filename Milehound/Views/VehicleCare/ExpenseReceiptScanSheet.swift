import SwiftUI

/// Reads the receipt on the device, frames the total and the litres, and asks the user to confirm them.
/// Nothing is written to the expense until **Use this amount**.
struct ExpenseReceiptScanSheet: View {
    let fileName: String
    let onUse: (Int) -> Void
    let onDismiss: () -> Void
    /// The form already has litres the user typed; the reading will not replace them.
    var keepsTypedLitres = false
    /// Fuel expenses only: litres from the pump QR or text, applied with the amount.
    var onFuelFields: ((ReceiptFuelFields) -> Void)? = nil

    private enum Phase: Equatable {
        case scanning
        case found(ReceiptAmountScan)
        case notFound
        case failed
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable private var settings = AppSettings.shared
    @Namespace private var chipNamespace

    @State private var image: UIImage?
    @State private var phase: Phase = .scanning
    @State private var selected: ReceiptAmountCandidate?
    @State private var fuelFields: ReceiptFuelFields?
    @State private var lines: [ReceiptTextLine] = []
    @State private var startedAt = Date()
    /// Printed figures on their way from the photo to the card.
    @State private var strips: [ReceiptFigureKind: UIImage] = [:]
    @State private var flight: CGFloat = 0
    @State private var hasLanded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                receiptImage
                resultBlock
                GlassNoticeCallout(
                    systemImage: "exclamationmark.triangle.fill",
                    title: L10n.string("vehicles.care.expense.receipt.scan.warning.title"),
                    message: L10n.string("vehicles.care.expense.receipt.scan.warning.message")
                )
                .accessibilityIdentifier("vehicles.care.expense.receipt.scan.warning")
                actions
            }
            .overlayPreferenceValue(ReceiptInkAnchorKey.self) { anchors in
                inkFlights(anchors)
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
        ReceiptScanStage(
            image: image,
            isReading: phase == .scanning,
            startedAt: startedAt,
            textQuads: lines.map(\.quad),
            figures: figureQuads,
            ink: inkQuads
        )
    }

    private var figureQuads: [ReceiptFigureKind: ReceiptQuad] {
        var quads: [ReceiptFigureKind: ReceiptQuad] = [:]
        quads[.amount] = locatedAmount?.row
        quads[.litres] = fuelFields?.litres.flatMap { ReceiptFigureLocator.litresQuad(for: $0, in: lines) }
        return quads
    }

    /// The numbers alone: the label stays on the paper when the total travels to the card.
    private var inkQuads: [ReceiptFigureKind: ReceiptQuad] {
        var quads = figureQuads
        quads[.amount] = locatedAmount?.value
        return quads
    }

    private var locatedAmount: ReceiptFigureLocator.Amount? {
        selected.flatMap { ReceiptFigureLocator.amount(for: $0, in: lines) }
    }

    private func inkFlights(_ anchors: [ReceiptInkSlot: Anchor<CGRect>]) -> some View {
        GeometryReader { proxy in
            ForEach(ReceiptFigureKind.allCases, id: \.self) { kind in
                if let strip = strips[kind], let source = anchors[.source(kind)], let target = anchors[.target(kind)] {
                    Image(uiImage: strip)
                        .resizable()
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .modifier(ReceiptInkFlight(progress: flight, from: proxy[source], to: proxy[target]))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var readsLitres: Bool { onFuelFields != nil }

    @ViewBuilder
    private var resultBlock: some View {
        switch phase {
        case .scanning:
            figuresCard(scan: nil)
        case .found(let scan):
            figuresCard(scan: scan)
        case .notFound where fuelFields?.litres != nil:
            figuresCard(scan: nil)
        case .notFound, .failed:
            note(
                title: phase == .failed
                    ? "vehicles.care.expense.receipt.scan.failed"
                    : "vehicles.care.expense.receipt.scan.not_found",
                message: "vehicles.care.expense.receipt.scan.type_it"
            )
            .glassCard()
        }
    }

    /// Amount and litres side by side at one size. The card is in place while reading, so nothing jumps.
    private func figuresCard(scan: ReceiptAmountScan?) -> some View {
        let current = scan.map { selected ?? $0.best }
        let isGuess = scan.map { $0.confidence != .labeled || current != $0.best } ?? false
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return VStack(alignment: .leading, spacing: 14) {
            layout {
                figure(
                    .amount,
                    title: isGuess
                        ? "vehicles.care.expense.receipt.scan.guess"
                        : "vehicles.care.expense.receipt.scan.found",
                    value: current.map { Text(formattedWhole($0.wholeUnits)) },
                    motionValue: current.map { Double($0.wholeUnits) }
                )
                .accessibilityIdentifier("vehicles.care.expense.receipt.scan.amount")

                if readsLitres {
                    if !dynamicTypeSize.isAccessibilitySize {
                        Rectangle()
                            .fill(Color.white.opacity(0.22))
                            .frame(width: 1, height: 64)
                    }
                    figure(
                        .litres,
                        title: "vehicles.care.expense.fuel_volume",
                        value: phase == .scanning ? nil : fuelFields?.litres.map(litresText),
                        motionValue: fuelFields?.litres
                    )
                    .accessibilityIdentifier("vehicles.care.expense.receipt.scan.litres")
                }
            }

            if phase == .scanning {
                HStack(spacing: 10) {
                    VehicleInspectLoader(size: .inline)
                    Text(L10n.string("vehicles.care.expense.receipt.scan.reading"))
                        .font(.footnote.weight(.semibold))
                        .glassSecondaryInk()
                }
            } else {
                notes(current: current)
            }

            if let scan, let current, !scan.alternates.isEmpty {
                otherAmounts([scan.best] + scan.alternates, current: current)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func figure(_ kind: ReceiptFigureKind, title: String, value: Text?, motionValue: Double?) -> some View {
        let isShown = value != nil && hasLanded
        return VStack(alignment: .leading, spacing: 4) {
            Text(L10n.string(title))
                .font(.caption.weight(.semibold))
                .glassSecondaryInk()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            ZStack(alignment: .leading) {
                Text(verbatim: "–")
                    .glassSecondaryInk()
                    .opacity(isShown ? 0 : 0.5)
                    .accessibilityHidden(value != nil)
                if let value {
                    value
                        .glassPrimaryInk()
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : MilehoundMotion.cardSpring, value: motionValue)
                        .opacity(hasLanded ? 1 : 0)
                        .blur(radius: hasLanded || reduceMotion ? 0 : 10)
                        .scaleEffect(hasLanded || reduceMotion ? 1 : 0.86, anchor: .leading)
                }
            }
            .font(.system(size: 40, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .anchorPreference(key: ReceiptInkAnchorKey.self, value: .bounds) { [.target(kind): $0] }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func litresText(_ litres: Double) -> Text {
        let number = litres.formatted(.number.precision(.fractionLength(2)).locale(DateFormatters.currentLocale))
        let unit = L10n.string("vehicles.care.expense.fuel_volume.unit")
        return Text(verbatim: number) + Text(verbatim: " \(unit)").font(.system(size: 24, weight: .semibold, design: .rounded))
    }

    @ViewBuilder
    private func notes(current: ReceiptAmountCandidate?) -> some View {
        if let current {
            if current.hasFraction {
                Text(String(format: L10n.string("vehicles.care.expense.receipt.scan.rounded"), current.printed))
                    .font(.footnote)
                    .glassSecondaryInk()
            }
        } else {
            note(
                title: "vehicles.care.expense.receipt.scan.not_found",
                message: "vehicles.care.expense.receipt.scan.type_it"
            )
        }
        if readsLitres {
            if fuelFields?.litres == nil {
                note(
                    title: "vehicles.care.expense.receipt.scan.litres.missing",
                    message: "vehicles.care.expense.receipt.scan.litres.missing.message"
                )
                .accessibilityIdentifier("vehicles.care.expense.receipt.scan.litres.missing")
            } else if keepsTypedLitres {
                Text(L10n.string("vehicles.care.expense.receipt.scan.litres.kept"))
                    .font(.footnote)
                    .glassSecondaryInk()
            }
        }
    }

    private func note(title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.string(title))
                .font(.subheadline.weight(.semibold))
                .glassPrimaryInk()
            Text(L10n.string(message))
                .font(.footnote)
                .glassSecondaryInk()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func otherAmounts(_ choices: [ReceiptAmountCandidate], current: ReceiptAmountCandidate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("vehicles.care.expense.receipt.scan.other"))
                .font(.caption.weight(.semibold))
                .glassSecondaryInk()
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
                                withAnimation(reduceMotion ? nil : MilehoundMotion.receiptFocus) {
                                    selected = candidate
                                }
                            }
                        }
                    }
                }
            }
            .glassChipScroller()
        }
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
                    Text(L10n.string(
                        fillsLitres
                            ? "vehicles.care.expense.receipt.scan.use_both"
                            : "vehicles.care.expense.receipt.scan.use"
                    ))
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
                if fillsLitres, let fuelFields {
                    Button {
                        MilehoundHaptics.selection()
                        onFuelFields?(fuelFields)
                        onDismiss()
                    } label: {
                        Text(L10n.string("vehicles.care.expense.receipt.scan.use_litres"))
                            .frame(maxWidth: .infinity)
                    }
                    .milehoundProminentButton()
                    .accessibilityIdentifier("vehicles.care.expense.receipt.scan.use_litres")
                }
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

    private var fillsLitres: Bool {
        fuelFields?.litres != nil && !keepsTypedLitres
    }

    // MARK: - Work

    private func run() async {
        phase = .scanning
        selected = nil
        fuelFields = nil
        lines = []
        strips = [:]
        flight = 0
        hasLanded = false
        guard let loaded = await ExpenseReceiptStore.shared.image(fileName: fileName) else {
            phase = .failed
            return
        }
        startedAt = Date()
        image = loaded
        do {
            let vision = try await ReceiptTextRecognizer.scan(loaded)
            guard !Task.isCancelled else { return }
            lines = vision.lines
            if readsLitres {
                fuelFields = ReceiptFuelFieldsParser.parse(payloads: vision.barcodePayloads, lines: lines)
            }
            let scan = ReceiptAmountParser.parse(lines)?.excludingFuelFigures(fuelFields)
            selected = scan?.best
            await reveal(scan.map(Phase.found) ?? .notFound, from: loaded)
        } catch {
            phase = .failed
        }
    }

    /// The beam finishes its pass, the camera moves in on the figures, and they land in the card.
    private func reveal(_ next: Phase, from photo: UIImage) async {
        let hasFigures = next != .notFound || fuelFields?.litres != nil
        guard !reduceMotion else {
            phase = next
            hasLanded = true
            if hasFigures { MilehoundHaptics.selection() }
            return
        }
        let cut = await ReceiptInkStrip.cut(inkQuads, from: photo)
        let rest = ReceiptScanBeam.remaining(after: Date().timeIntervalSince(startedAt))
        try? await Task.sleep(for: .seconds(rest))
        guard !Task.isCancelled else { return }
        strips = cut
        withAnimation(MilehoundMotion.receiptFocus) { phase = next }
        guard hasFigures else { return }
        try? await Task.sleep(for: .seconds(0.42))
        guard !Task.isCancelled else { return }
        withAnimation(MilehoundMotion.receiptInkFlight) { flight = 1 }
        try? await Task.sleep(for: .seconds(0.38))
        guard !Task.isCancelled else { return }
        withAnimation(MilehoundMotion.pinPop) { hasLanded = true }
        MilehoundHaptics.selection()
    }

    private func formattedWhole(_ value: Int) -> String {
        FuelCostCalculator.formatCost(
            Double(value),
            currencyCode: settings.fuelCurrency.rawValue,
            locale: Locale(identifier: "tr_TR")
        )
    }
}
