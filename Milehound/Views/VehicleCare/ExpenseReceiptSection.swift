import SwiftUI

/// Receipt row inside the expense card: Add Receipt, or the receipt with a read button and a menu.
/// On a fuel expense one receipt photo fills the amount and the litres.
struct ExpenseReceiptRow: View {
    let fileName: String?
    let isImporting: Bool
    let readsLitres: Bool
    let onAdd: () -> Void
    let onView: () -> Void
    let onScan: () -> Void
    let onReadPump: () -> Void
    let onRemove: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var thumbnail: UIImage?

    var body: some View {
        if let fileName {
            attachedRow(fileName: fileName)
        } else {
            emptyRow
        }
    }

    private var emptyRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    MilehoundHaptics.selection()
                    onAdd()
                } label: {
                    HStack(spacing: 8) {
                        if isImporting {
                            ProgressView()
                        } else {
                            Image(systemName: "doc.text.viewfinder")
                        }
                        Text(L10n.string("vehicles.care.expense.receipt.add"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .milehoundProminentButton()
                .disabled(isImporting)
                .accessibilityIdentifier("vehicles.care.expense.receipt.add")

                if readsLitres {
                    GlassToolbarCircleButton(systemName: "fuelpump", action: onReadPump)
                        .disabled(isImporting)
                        .accessibilityLabel(L10n.string("display_reading.pump.title"))
                        .accessibilityIdentifier("expense.fuelVolume.read")
                }
            }
            Text(L10n.string(readsLitres ? "vehicles.care.expense.receipt.hint.fuel" : "vehicles.care.expense.receipt.footer"))
                .font(.caption)
                .glassSecondaryInk()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One quiet line: the receipt opens the photo, two equal circles read it again or change it.
    private func attachedRow(fileName: String) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            receiptButton
            HStack(spacing: 8) {
                scanButton
                optionsMenu
            }
        }
        .task(id: fileName) {
            let cached = ExpenseReceiptStore.shared.cachedThumbnail(fileName: fileName)
            if let cached {
                thumbnail = cached
                return
            }
            thumbnail = nil
            let loaded = await ExpenseReceiptStore.shared.thumbnail(fileName: fileName)
            if reduceMotion {
                thumbnail = loaded
            } else {
                withAnimation(MilehoundMotion.photoSettle) {
                    thumbnail = loaded
                }
            }
        }
    }

    private var receiptButton: some View {
        Button {
            MilehoundHaptics.selection()
            onView()
        } label: {
            HStack(spacing: 14) {
                ReceiptThumbnailTile(image: thumbnail, width: 42, height: 56)
                    .overlay {
                        if isImporting {
                            ProgressView()
                        }
                    }
                    .rotationEffect(.degrees(-4))
                    .shadow(color: .black.opacity(0.22), radius: 5, y: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("vehicles.care.expense.receipt.attached"))
                        .font(.body.weight(.semibold))
                        .glassPrimaryInk()
                    Text(L10n.string("vehicles.care.expense.receipt.attached.hint"))
                        .font(.caption)
                        .glassSecondaryInk()
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.milehoundCardPress)
        .accessibilityLabel(L10n.string("vehicles.care.expense.receipt.view"))
        .accessibilityIdentifier("vehicles.care.expense.receipt.thumbnail")
    }

    private var scanButton: some View {
        GlassToolbarCircleButton(systemName: "text.viewfinder") {
            MilehoundHaptics.selection()
            onScan()
        }
        .disabled(isImporting)
        .accessibilityLabel(L10n.string("vehicles.care.expense.receipt.scan"))
        .accessibilityIdentifier("vehicles.care.expense.receipt.scan")
    }

    private var optionsMenu: some View {
        Menu {
            if readsLitres {
                Button(action: onReadPump) {
                    Label(L10n.string("display_reading.pump.title"), systemImage: "fuelpump")
                }
                .accessibilityIdentifier("expense.fuelVolume.read")
            }
            Button(action: onAdd) {
                Label(L10n.string("vehicles.care.expense.receipt.replace"), systemImage: "photo.on.rectangle")
            }
            .accessibilityIdentifier("vehicles.care.expense.receipt.replace")
            Button(role: .destructive, action: onRemove) {
                Label(L10n.string("vehicles.care.expense.receipt.remove"), systemImage: "trash")
            }
            .accessibilityIdentifier("vehicles.care.expense.receipt.remove")
        } label: {
            GlassNavCircleIcon(systemName: "ellipsis")
        }
        .disabled(isImporting)
        .accessibilityLabel(L10n.string("vehicles.care.expense.receipt.options"))
        .accessibilityIdentifier("vehicles.care.expense.receipt.options")
    }
}
