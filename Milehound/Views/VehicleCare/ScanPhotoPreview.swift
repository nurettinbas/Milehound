import SwiftUI

/// Photo being read on the device: palette sweep while scanning, outline on the chosen value.
/// Shared by the receipt amount and the odometer / pump display readers.
struct ScanPhotoPreview: View {
    let image: UIImage?
    let isScanning: Bool
    /// Vision box in unit coordinates, top-left origin.
    let highlight: CGRect?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.shellPalette) private var shellPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false

    static let maxHeight: CGFloat = 340

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GlassTokens.cardRadius, style: .continuous)
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        GeometryReader { proxy in
                            ZStack(alignment: .topLeading) {
                                if isScanning, !reduceMotion {
                                    scanSweep(height: proxy.size.height)
                                }
                                if let highlight {
                                    outline(highlight, in: proxy.size)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: Self.maxHeight)
                    .frame(maxWidth: .infinity)
            } else {
                shape
                    .fill(Color.white.opacity(0.12))
                    .frame(height: Self.maxHeight * 0.6)
                    .overlay { VehicleInspectLoader(size: .hero) }
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.28 : 0.56), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }

    private func outline(_ box: CGRect, in size: CGSize) -> some View {
        let pad: CGFloat = 6
        let rect = CGRect(
            x: box.minX * size.width - pad,
            y: box.minY * size.height - pad,
            width: box.width * size.width + pad * 2,
            height: box.height * size.height + pad * 2
        )
        let tint = shellPalette.tintColor(for: colorScheme)
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(tint.opacity(0.18))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(tint, lineWidth: 2)
            }
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .animation(reduceMotion ? nil : MilehoundMotion.cardSpring, value: rect)
            .transition(.opacity)
    }

    private func scanSweep(height: CGFloat) -> some View {
        let tint = shellPalette.tintColor(for: colorScheme)
        return LinearGradient(
            colors: [tint.opacity(0), tint.opacity(0.45), tint.opacity(0)],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 56)
        .offset(y: sweep ? height - 28 : -28)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                sweep = true
            }
        }
    }
}
