import CoreImage
import UIKit
import Vision

/// Which Vision pass produced a line. Display photos are read more than once.
enum ReceiptTextSource: Equatable, Sendable {
    /// Word-tuned model: good on labels, misreads seven-segment digits (8 → 0, 2 → 3).
    case accurate
    /// Character model: reads segment digits as digits.
    case fast
}

/// One recognized text run. `box` is normalized to the image with a top-left origin (SwiftUI space).
struct ReceiptTextLine: Equatable, Sendable {
    let text: String
    let box: CGRect
    var source: ReceiptTextSource = .accurate
}

/// Text lines plus QR payloads from one Vision pass over the same image.
struct ReceiptVisionResult: Equatable, Sendable {
    let lines: [ReceiptTextLine]
    let barcodePayloads: [String]
}

/// Apple Vision text recognition. Runs on the device only: no network, no third-party model.
enum ReceiptTextRecognizer {
    private static let preferredLanguages = ["tr-TR", "en-US"]

    static func recognize(_ image: UIImage) async throws -> [ReceiptTextLine] {
        try await scan(image).lines
    }

    /// OCR and QR detection share one `VNImageRequestHandler`, so the image is decoded once.
    static func scan(_ image: UIImage) async throws -> ReceiptVisionResult {
        try await Task.detached(priority: .userInitiated) {
            try scanSync(image)
        }.value
    }

    private static func scanSync(_ image: UIImage) throws -> ReceiptVisionResult {
        guard let cgImage = image.cgImage else { throw RecognizerError.invalidImage }
        let barcodes = VNDetectBarcodesRequest()
        barcodes.symbologies = [.qr]
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Language correction rewrites digit runs into words; totals need the raw characters.
        request.usesLanguageCorrection = false
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let languages = preferredLanguages.filter { supported.contains($0) }
        if !languages.isEmpty {
            request.recognitionLanguages = languages
        }

        let handler = VNImageRequestHandler(
            cgImage: cgImage,
            orientation: CGImagePropertyOrientation(image.imageOrientation),
            options: [:]
        )
        try handler.perform([request])
        // QR is a bonus: when its model cannot load (Simulator, older Neural Engine), text still counts.
        let payloads = (try? handler.perform([barcodes])) == nil
            ? []
            : (barcodes.results ?? []).compactMap(\.payloadStringValue)
        let observations = request.results ?? []
        let lines: [ReceiptTextLine] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let vision = observation.boundingBox
            let box = CGRect(
                x: vision.minX,
                y: 1 - vision.maxY,
                width: vision.width,
                height: vision.height
            )
            return ReceiptTextLine(text: candidate.string, box: box)
        }
        return ReceiptVisionResult(lines: lines, barcodePayloads: payloads)
    }

    /// Dashboard and pump displays. The accurate model is tuned for words and reads seven-segment
    /// digits as letters ("2585" → "asOS"); the fast model and an inverted image read them as digits.
    /// Three passes, each line with its top three guesses; the parser counts agreement between them
    /// and trusts the fast passes on digits. An accurate pass over the inverted image adds no right
    /// votes (it reads "2585" as "3585" or "2505"), so it is not run.
    static func recognizeDisplay(_ image: UIImage) async throws -> [ReceiptTextLine] {
        try await Task.detached(priority: .userInitiated) {
            guard let cgImage = image.cgImage else { throw RecognizerError.invalidImage }
            let orientation = CGImagePropertyOrientation(image.imageOrientation)
            var lines = try displayPass(cgImage, orientation: orientation, level: .accurate)
            // Small photos (screenshots, crops) lose decimal points and thin segments; the
            // character model reads them at twice the size ("2749.4" instead of "27494").
            let detail = upscaledIfSmall(cgImage) ?? cgImage
            lines += try displayPass(detail, orientation: orientation, level: .fast)
            if let inverted = invertedGray(detail) {
                lines += try displayPass(inverted, orientation: orientation, level: .fast)
            }
            return lines
        }.value
    }

    private static func displayPass(
        _ cgImage: CGImage,
        orientation: CGImagePropertyOrientation,
        level: VNRequestTextRecognitionLevel
    ) throws -> [ReceiptTextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:]).perform([request])
        return (request.results ?? []).flatMap { observation in
            let vision = observation.boundingBox
            let box = CGRect(x: vision.minX, y: 1 - vision.maxY, width: vision.width, height: vision.height)
            let source: ReceiptTextSource = level == .fast ? .fast : .accurate
            return observation.topCandidates(3).map { ReceiptTextLine(text: $0.string, box: box, source: source) }
        }
    }

    static let smallImageLongSide = 1_600

    private static func upscaledIfSmall(_ cgImage: CGImage) -> CGImage? {
        guard max(cgImage.width, cgImage.height) < smallImageLongSide else { return nil }
        let input = CIImage(cgImage: cgImage)
        let output = input.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 2.0, kCIInputAspectRatioKey: 1.0])
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(output, from: output.extent)
    }

    /// Lit segments on a dark display become dark strokes on white, the way printed text looks.
    private static func invertedGray(_ cgImage: CGImage) -> CGImage? {
        let input = CIImage(cgImage: cgImage)
        let output = input
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.4])
            .applyingFilter("CIColorInvert")
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(output, from: input.extent)
    }

    enum RecognizerError: Error {
        case invalidImage
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
