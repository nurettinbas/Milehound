import CoreImage
import UIKit
import Vision

/// Cuts the vehicle out of its photo with Apple Vision. Runs on the device only: no network.
enum VehiclePhotoBackgroundRemover {
    /// Clear margin around the cutout, as a share of its longest edge.
    static let canvasMargin: CGFloat = 0.04
    /// Subjects smaller than this share of the photo are noise, not a vehicle.
    static let minSubjectCoverage: Double = 0.01

    enum RemoverError: Error {
        case invalidImage
        /// Vision ran, but nothing stands out from the background.
        case noSubject
        case renderFailed
    }

    /// Returns the largest subject on a clear square canvas, so the whole vehicle fits the crop
    /// window at the default zoom.
    static func removeBackground(from image: UIImage) async throws -> UIImage {
        try await Task.detached(priority: .userInitiated) {
            try removeBackgroundSync(from: image)
        }.value
    }

    /// False for photos that are already cutouts. Scans every pixel, so it runs off the main actor.
    static func hasBackground(_ image: UIImage) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            !VehiclePhotoStore.isRoadCutoutMark(image)
        }.value
    }

    private static func removeBackgroundSync(from image: UIImage) throws -> UIImage {
        guard let cgImage = VehiclePhotoCropMath.normalized(image).cgImage else {
            throw RemoverError.invalidImage
        }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first,
              let subject = largestInstance(in: observation.instanceMask) else {
            throw RemoverError.noSubject
        }
        let buffer = try observation.generateMaskedImage(
            ofInstances: IndexSet(integer: subject),
            from: handler,
            croppedToInstancesExtent: true
        )
        let masked = CIImage(cvPixelBuffer: buffer)
        guard let cutout = CIContext().createCGImage(masked, from: masked.extent) else {
            throw RemoverError.renderFailed
        }
        return centeredOnSquare(UIImage(cgImage: cutout))
    }

    /// Label of the biggest subject in an 8-bit instance mask (0 is background). People or signs
    /// next to the vehicle are separate, smaller instances and are dropped with the background.
    static func largestInstance(in mask: CVPixelBuffer) -> Int? {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8,
              let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
        let width = CVPixelBufferGetWidth(mask)
        let height = CVPixelBufferGetHeight(mask)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(mask)
        let bytes = base.assumingMemoryBound(to: UInt8.self)

        var counts = [Int](repeating: 0, count: 256)
        for y in 0 ..< height {
            for x in 0 ..< width {
                counts[Int(bytes[y * bytesPerRow + x])] += 1
            }
        }
        guard let best = (1 ..< counts.count).max(by: { counts[$0] < counts[$1] }),
              counts[best] > 0,
              Double(counts[best]) >= Double(width * height) * minSubjectCoverage else { return nil }
        return best
    }

    static func centeredOnSquare(_ image: UIImage) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        let side = (longest * (1 + canvasMargin * 2)).rounded(.up)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { _ in
            image.draw(at: CGPoint(
                x: ((side - image.size.width) / 2).rounded(),
                y: ((side - image.size.height) / 2).rounded()
            ))
        }
    }
}
