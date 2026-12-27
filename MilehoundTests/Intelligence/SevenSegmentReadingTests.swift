import UIKit
import XCTest
@testable import Milehound

/// Seven-segment dashboards: Vision's accurate model reads "2585" as "asOS", the fast model as
/// "2S85-". The display reader runs several passes and maps look-alike letters back to digits.
final class SevenSegmentParsingTests: XCTestCase {
    private func line(_ text: String, x: CGFloat = 0.7, y: CGFloat, height: CGFloat = 0.07) -> ReceiptTextLine {
        ReceiptTextLine(text: text, box: CGRect(x: x, y: y, width: 0.2, height: height))
    }

    func testLookalikeLettersInADigitRunBecomeDigits() {
        XCTAssertEqual(DisplayReadingParser.segmentDigits("2S85-"), "2585-")
        XCTAssertEqual(DisplayReadingParser.segmentDigits("B4O12 KM"), "84012 KM")
        XCTAssertEqual(DisplayReadingParser.segmentDigits("TOTAL"), "TOTAL", "Words stay words")
        XCTAssertEqual(DisplayReadingParser.segmentDigits("ODO 84512"), "ODO 84512")
        XCTAssertEqual(DisplayReadingParser.segmentDigits("ASOS KM"), "ASOS KM", "No digits, no guess")
        XCTAssertEqual(DisplayReadingParser.segmentDigits("SOS1"), "SOS1", "Mostly letters, no guess")
    }

    /// The OCR lines this exact photo produced (accurate pass, then fast pass).
    func testDashboardFromTheField() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("10:49", x: 0.45, y: 0.17, height: 0.11),
            line("TRIP", x: 0.42, y: 0.55, height: 0.08),
            line("TOTAL", x: 0.82, y: 0.26, height: 0.03),
            line("asOS km", y: 0.29),
            line("2S85-", y: 0.29),
            line("TRIP,", x: 0.42, y: 0.55, height: 0.08),
        ])
        XCTAssertEqual(candidates.first?.value, 2_585)
    }

    func testLoneOneAfterADigitGroupJoins() {
        XCTAssertEqual(DisplayReadingParser.joiningSplitOnes("282 1-"), "2821-")
        XCTAssertEqual(DisplayReadingParser.joiningSplitOnes("282 I"), "2821")
        XCTAssertEqual(DisplayReadingParser.joiningSplitOnes("282 14"), "282 14", "Only a lone 1")
        XCTAssertEqual(DisplayReadingParser.joiningSplitOnes("TRIP I"), "TRIP I", "Words stay words")
    }

    /// Vespa cluster showing 2821 km: the narrow segment "1" sits apart, so every pass printed "… 1-".
    func testSplitTrailingOneReadsAsOneNumber() {
        let candidates = DisplayReadingParser.odometerCandidates([
            ReceiptTextLine(text: "12:0", box: CGRect(x: 0.358, y: 0.403, width: 0.128, height: 0.059), source: .accurate),
            ReceiptTextLine(text: "12;0 1", box: CGRect(x: 0.366, y: 0.402, width: 0.148, height: 0.056), source: .fast),
            ReceiptTextLine(text: "202 1-", box: CGRect(x: 0.551, y: 0.412, width: 0.132, height: 0.041), source: .fast),
            ReceiptTextLine(text: "282 1-", box: CGRect(x: 0.551, y: 0.411, width: 0.131, height: 0.042), source: .fast),
        ], imageAspect: 0.75)
        XCTAssertEqual(candidates.first?.value, 2_821)
        XCTAssertEqual(candidates.dropFirst().first?.value, 2_021, "A dim middle segment: 8 read as 0")
        XCTAssertTrue(candidates.contains { $0.value == 282 }, "The split reading stays a choice")
    }

    func testValueUnderTotalLabelWinsOverAClockMisread() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("1849", x: 0.45, y: 0.15, height: 0.07),
            line("TOTAL", x: 0.72, y: 0.26, height: 0.03),
            line("2585", y: 0.30),
        ])
        XCTAssertEqual(candidates.first?.value, 2_585)
        XCTAssertTrue(candidates.contains { $0.value == 1_849 }, "Still offered, the user picks")
    }

    /// Same digits read two ways: the word model says 2505, the character model 2585.
    func testFastPassWinsOnDigitsOverTheWordModel() {
        let box = CGRect(x: 0.55, y: 0.52, width: 0.08, height: 0.03)
        let candidates = DisplayReadingParser.odometerCandidates([
            ReceiptTextLine(text: "2505", box: box, source: .accurate),
            ReceiptTextLine(text: "258S-", box: box, source: .fast),
        ], imageAspect: 1.3)
        XCTAssertEqual(candidates.map(\.value), [2_585, 2_505])
    }

    /// Two passes saw 4513 in slightly different boxes; the top guesses of one observation would not count twice.
    func testAgreementBetweenPassesBreaksATie() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("4512", y: 0.2), line("4513", y: 0.2),
            ReceiptTextLine(text: "4513", box: CGRect(x: 0.7, y: 0.21, width: 0.2, height: 0.07), source: .accurate),
        ])
        XCTAssertEqual(candidates.first?.value, 4_513)
    }

    /// Whole scooter cluster: speedometer scale, a gauge misread as "E15660", and the odometer
    /// only readable from the inverted pass as "258S-". OCR lines as this photo produced them.
    func testWholeClusterPrefersOdometerOverScaleAndGaugeMisreads() {
        func at(_ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> ReceiptTextLine {
            ReceiptTextLine(text: text, box: CGRect(x: x, y: y, width: w, height: h))
        }
        let lines = [
            at("*20", 0.32, 0.27, 0.05, 0.042), at("40", 0.38, 0.25, 0.03, 0.025), at("60 80", 0.44, 0.23, 0.09, 0.034),
            at("100 •", 0.53, 0.26, 0.07, 0.030), at("I20", 0.58, 0.29, 0.06, 0.034), at("140", 0.61, 0.36, 0.04, 0.023),
            at("10:49", 0.43, 0.48, 0.10, 0.044), at("D TRIP", 0.30, 0.61, 0.25, 0.070),
            at("asoS™m", 0.54, 0.51, 0.08, 0.040), at("E15660", 0.58, 0.54, 0.11, 0.171),
            at("20", 0.33, 0.29, 0.03, 0.021), at("120", 0.59, 0.31, 0.04, 0.020),
            at("120", 0.59, 0.31, 0.04, 0.019), at("140", 0.62, 0.37, 0.04, 0.019),
            at("18:49", 0.44, 0.48, 0.08, 0.038), at("258S-", 0.55, 0.52, 0.08, 0.030), at("TRIP", 0.42, 0.63, 0.07, 0.030),
        ]
        let candidates = DisplayReadingParser.odometerCandidates(lines, imageAspect: 2208.0 / 1696.0)
        XCTAssertEqual(candidates.first?.value, 2_585)
        XCTAssertFalse(candidates.contains { $0.value == 15_660 }, "A box far taller than its text is a misread")
    }
}

/// Real photos through the real recognizer, on device or Simulator.
final class SevenSegmentPhotoTests: XCTestCase {
    private func read(_ name: String) async throws -> (candidates: [DisplayReadingCandidate], lines: [String]) {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/DisplayPhotos/\(name)")
        let image = try XCTUnwrap(UIImage(contentsOfFile: url.path), name)
        let lines = try await ReceiptTextRecognizer.recognizeDisplay(image)
        let aspect = image.size.width / image.size.height
        return (DisplayReadingParser.odometerCandidates(lines, imageAspect: aspect), lines.map(\.text))
    }

    func testCroppedDisplayReadsTotal() async throws {
        let result = try await read("odometer-seven-segment-2585.jpg")
        XCTAssertEqual(result.candidates.first?.value, 2_585, "Lines: \(result.lines)")
    }

    func testWholeClusterReadsTotal() async throws {
        let result = try await read("scooter-dashboard-2585.jpg")
        XCTAssertEqual(result.candidates.first?.value, 2_585, "Lines: \(result.lines)")
    }

    /// Small screenshot of a digital cluster: "2749.4 km" next to range, trip, and consumption.
    func testDigitalClusterReadsTotal() async throws {
        let result = try await read("digital-cluster-2749.png")
        XCTAssertEqual(result.candidates.first?.value, 2_749, "Lines: \(result.lines)")
        XCTAssertTrue(result.lines.contains("2749.4 KM") || result.lines.last == "2749.4", "The close-up saw the point: \(result.lines)")
        XCTAssertFalse(result.candidates.contains { $0.value == 27_494 }, "Lines: \(result.lines)")
    }
}
