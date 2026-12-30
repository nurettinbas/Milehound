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
    /// Long integers on the line with their own boxes. Filled for display photos only.
    var digitRuns: [DigitRun] = []
    /// Tilted corners from Vision. Nil when the source only had a box.
    var corners: ReceiptQuad? = nil

    var quad: ReceiptQuad { corners ?? ReceiptQuad(box) }

    struct DigitRun: Equatable, Sendable {
        let digits: String
        let box: CGRect
    }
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
            let corners = ReceiptQuad(
                topLeft: observation.topLeft,
                topRight: observation.topRight,
                bottomRight: observation.bottomRight,
                bottomLeft: observation.bottomLeft
            )
            .map { CGPoint(x: $0.x, y: 1 - $0.y) }
            return ReceiptTextLine(text: candidate.string, box: box, corners: corners)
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
            lines += closeUpTenths(CIImage(cgImage: cgImage).oriented(orientation), lines: lines)
            return lines
        }.value
    }

    private static let maxCloseUps = 4
    private static let closeUpDigitHeight: CGFloat = 64

    /// A decimal point on a small odometer is a few pixels: over the whole photo every pass can
    /// read "19218.2 km" as "192182 km". Each long integer is read once more from a close-up.
    /// A close-up only gives a point back to the same digits; it never adds a new number.
    private static func closeUpTenths(_ image: CIImage, lines: [ReceiptTextLine]) -> [ReceiptTextLine] {
        let extent = image.extent
        var targets: [ReceiptTextLine.DigitRun] = []
        for line in lines {
            for run in line.digitRuns where !targets.contains(where: { $0.digits == run.digits && $0.box.intersects(run.box) }) {
                targets.append(run)
            }
        }
        // The odometer is the longest number on a cluster.
        targets.sort { $0.digits.count > $1.digits.count }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        return targets.prefix(maxCloseUps).compactMap { target in
            let height = target.box.height * extent.height
            guard height > 0 else { return nil }
            // Vision boxes have a top-left origin here; Core Image counts from the bottom.
            let region = CGRect(
                x: extent.minX + target.box.minX * extent.width,
                y: extent.minY + (1 - target.box.maxY) * extent.height,
                width: target.box.width * extent.width,
                height: height
            )
            .insetBy(dx: -height * 2.5, dy: -height * 0.8)
            .intersection(extent)
            let closeUp = image.cropped(to: region).applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: max(1, closeUpDigitHeight / height), kCIInputAspectRatioKey: 1.0,
            ])
            // A bonus pass: when it fails, the readings already found still count.
            guard let cgImage = context.createCGImage(closeUp, from: closeUp.extent.integral),
                  let found = try? displayPass(cgImage, orientation: .up, level: .accurate) else { return nil }
            return found.lazy
                .compactMap { DisplayReadingParser.tenthsReading(of: target.digits, in: $0.text) }
                .first
                .map { ReceiptTextLine(text: $0, box: target.box) }
        }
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
            return observation.topCandidates(3).map { candidate in
                let runs = candidate.string.matches(of: #/\d{4,8}/#).map { match -> ReceiptTextLine.DigitRun in
                    let digits = String(match.output)
                    guard let run = (try? candidate.boundingBox(for: match.range))?.boundingBox else {
                        return .init(digits: digits, box: box)
                    }
                    return .init(digits: digits, box: CGRect(x: run.minX, y: 1 - run.maxY, width: run.width, height: run.height))
                }
                return ReceiptTextLine(text: candidate.string, box: box, source: source, digitRuns: runs)
            }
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

extension CGImagePropertyOrientation {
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
