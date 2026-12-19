import SwiftUI

enum DisplayReadingResult: Equatable {
    case odometer(Int)
    case pump(litres: Double?, amountWholeUnits: Int?)
}

/// Reads a dashboard odometer or a pump display on the device and asks the user to confirm.
/// The photo stays in memory only; nothing is saved and nothing fills in until **Use**.
struct DisplayReadingSheet: View {
    let kind: DisplayReadingKind
    let image: UIImage
    let onUse: (DisplayReadingResult) -> Void
    let onDismiss: () -> Void

    private enum Phase: Equatable {
        case scanning
        case found
        case notFound
        case failed
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable private var settings = AppSettings.shared
    @Namespace private var chipNamespace

    @State private var phase: Phase = .scanning
    @State private var odometer: [DisplayReadingCandidate] = []
    @State private var pump = PumpDisplayReading(litres: [], amounts: [])
    @State private var selectedOdometer: DisplayReadingCandidate?
    @State private var selectedLitres: DisplayReadingCandidate?
    @State private var selectedAmount: DisplayReadingCandidate?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                ScanPhotoPreview(image: image, isScanning: phase == .scanning, highlight: highlight)
                resultBlock
                GlassNoticeCallout(
                    systemImage: "exclamationmark.triangle.fill",
                    title: L10n.string("vehicles.care.expense.receipt.scan.warning.title"),
                    message: L10n.string("display_reading.warning.message")
                )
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
        .task { await run() }
    }

    private var highlight: CGRect? {
        switch kind {
        case .odometer: selectedOdometer?.box
        case .pumpDisplay: (selectedLitres ?? selectedAmount)?.box
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string(kind == .odometer ? "display_reading.odometer.title" : "display_reading.pump.title"))
                    .font(.title3.weight(.semibold))
                    .glassPrimaryInk()
                Text(L10n.string("vehicles.care.expense.receipt.scan.on_device"))
                    .font(.caption)
                    .glassSecondaryInk()
            }
            Spacer(minLength: 12)
            GlassToolbarCircleButton(systemName: "xmark", action: onDismiss)
                .accessibilityLabel(L10n.actionClose)
                .accessibilityIdentifier("display_reading.close")
        }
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
        case .found:
            VStack(alignment: .leading, spacing: 14) {
                switch kind {
                case .odometer:
                    choiceBlock(
                        title: L10n.string("vehicles.odometer.title"),
                        hero: selectedOdometer.map { VehicleCareDueCalculator.formatKilometers(Int($0.value)) },
                        choices: odometer,
                        selection: $selectedOdometer,
                        identifier: "display_reading.odometer"
                    )
                    if selectedOdometer?.isMiles == true {
                        Text(L10n.string("display_reading.odometer.miles_converted"))
                            .font(.footnote)
                            .glassSecondaryInk()
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("display_reading.odometer.miles")
                    }
                case .pumpDisplay:
                    if !pump.litres.isEmpty {
                        choiceBlock(
                            title: L10n.string("vehicles.care.expense.fuel_volume"),
                            hero: selectedLitres.map { "\(VehicleExpenseEditorDraft.volumeText($0.value)) \(L10n.string("vehicles.care.expense.fuel_volume.unit"))" },
                            choices: pump.litres,
                            selection: $selectedLitres,
                            identifier: "display_reading.litres"
                        )
                    }
                    if !pump.amounts.isEmpty {
                        choiceBlock(
                            title: L10n.string("vehicles.care.expense.amount"),
                            hero: selectedAmount.map { formattedWhole(Int($0.value.rounded())) },
                            choices: pump.amounts,
                            selection: $selectedAmount,
                            identifier: "display_reading.amount"
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        case .notFound, .failed:
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string(phase == .failed ? "vehicles.care.expense.receipt.scan.failed" : "display_reading.not_found"))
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

    private func choiceBlock(
        title: String,
        hero: String?,
        choices: [DisplayReadingCandidate],
        selection: Binding<DisplayReadingCandidate?>,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .tracking(0.6)
                .glassSecondaryInk()
            if let hero {
                Text(hero)
                    .font(.system(size: 36, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .glassPrimaryInk()
                    .contentTransition(.numericText())
                    .accessibilityIdentifier(identifier)
            }
            if choices.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassChipGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach(choices, id: \.self) { candidate in
                                GlassFilterChip(
                                    title: candidate.printed,
                                    isSelected: candidate == selection.wrappedValue,
                                    namespace: chipNamespace,
                                    highlightID: "\(identifier).chip"
                                ) {
                                    MilehoundHaptics.selection()
                                    if reduceMotion {
                                        selection.wrappedValue = candidate
                                    } else {
                                        withAnimation(MilehoundMotion.cardSpring) { selection.wrappedValue = candidate }
                                    }
                                }
                            }
                        }
                    }
                }
                .glassChipScroller()
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 10) {
            if phase == .found {
                Button {
                    MilehoundHaptics.selection()
                    if let result { onUse(result) }
                } label: {
                    Text(L10n.string("display_reading.use"))
                        .frame(maxWidth: .infinity)
                }
                .milehoundProminentButton()
                .disabled(result == nil)
                .accessibilityIdentifier("display_reading.use")

                Button(action: onDismiss) {
                    Text(L10n.string("vehicles.care.expense.receipt.scan.reject"))
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .milehoundGlassButton()
            } else if phase != .scanning {
                Button(action: onDismiss) {
                    Text(L10n.string("vehicles.care.expense.receipt.scan.close"))
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .milehoundGlassButton()
            }
        }
    }

    private var result: DisplayReadingResult? {
        switch kind {
        case .odometer:
            return selectedOdometer.map { .odometer(Int($0.value)) }
        case .pumpDisplay:
            guard selectedLitres != nil || selectedAmount != nil else { return nil }
            return .pump(litres: selectedLitres?.value, amountWholeUnits: selectedAmount.map { Int($0.value.rounded()) })
        }
    }

    // MARK: - Work

    private func run() async {
        do {
            let lines = try await ReceiptTextRecognizer.recognizeDisplay(image)
            guard !Task.isCancelled else { return }
            let found: Bool
            switch kind {
            case .odometer:
                odometer = DisplayReadingParser.odometerCandidates(
                    lines,
                    imageAspect: image.size.height > 0 ? image.size.width / image.size.height : 1
                )
                selectedOdometer = odometer.first
                found = !odometer.isEmpty
            case .pumpDisplay:
                pump = DisplayReadingParser.pumpReading(lines)
                selectedLitres = pump.litres.first
                selectedAmount = pump.amounts.first
                found = !pump.isEmpty
            }
            let next: Phase = found ? .found : .notFound
            if reduceMotion {
                phase = next
            } else {
                withAnimation(MilehoundMotion.photoSettle) { phase = next }
            }
            if found { MilehoundHaptics.selection() }
        } catch {
            phase = .failed
        }
    }

    private func formattedWhole(_ value: Int) -> String {
        FuelCostCalculator.formatCost(Double(value), currencyCode: settings.fuelCurrency.rawValue)
    }
}

/// Camera or library → on-device reading → confirm. Used by the odometer field and the fuel expense form.
private struct DisplayReadingFlowModifier: ViewModifier {
    let kind: DisplayReadingKind
    @Binding var isPresented: Bool
    let onUse: (DisplayReadingResult) -> Void

    /// Photo picked in the source sheet, waiting for that sheet to close.
    @State private var pickedImage: UIImage?
    /// The reader sheet is driven by the photo itself. A `Bool` sheet that read `pickedImage`
    /// inside its content opened empty the first time: the content captured a stale `nil`.
    @State private var readerPhoto: DisplayReadingPhoto?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: {
                if let pickedImage {
                    readerPhoto = DisplayReadingPhoto(image: pickedImage)
                    self.pickedImage = nil
                }
            }) {
                VehiclePhotoFlowSheet(
                    copy: kind == .odometer ? .odometer : .pumpDisplay,
                    onPicked: { image in
                        pickedImage = image
                        isPresented = false
                    },
                    onCancel: { isPresented = false }
                )
            }
            .sheet(item: $readerPhoto) { photo in
                DisplayReadingSheet(
                    kind: kind,
                    image: photo.image,
                    onUse: { result in
                        onUse(result)
                        readerPhoto = nil
                    },
                    onDismiss: { readerPhoto = nil }
                )
            }
    }
}

private struct DisplayReadingPhoto: Identifiable {
    let id = UUID()
    let image: UIImage
}

extension View {
    func displayReadingFlow(
        _ kind: DisplayReadingKind,
        isPresented: Binding<Bool>,
        onUse: @escaping (DisplayReadingResult) -> Void
    ) -> some View {
        modifier(DisplayReadingFlowModifier(kind: kind, isPresented: isPresented, onUse: onUse))
    }
}
