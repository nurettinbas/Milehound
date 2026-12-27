import XCTest
@testable import Milehound

/// A number with a distance unit beside it is the odometer: km, kilometre, kilometer, mi, mil,
/// mile, and the ways Vision misreads a small "km" next to segment digits.
final class OdometerUnitTests: XCTestCase {
    private func line(_ text: String, x: CGFloat = 0.1, y: CGFloat = 0.3, width: CGFloat = 0.3, height: CGFloat = 0.05) -> ReceiptTextLine {
        ReceiptTextLine(text: text, box: CGRect(x: x, y: y, width: width, height: height))
    }

    private func first(_ lines: [ReceiptTextLine]) -> DisplayReadingCandidate? {
        DisplayReadingParser.odometerCandidates(lines).first
    }

    func testUnitWordsAfterTheNumberWinOverBiggerNumbers() {
        for text in ["84512 km", "84512km", "84512 KM", "84 512 km", "84512 kilometre", "84512 Kilometer",
                     "84512 kilometers", "84512 Kilometre", "84512 tam", "84512 Hm", "84512™m", "84512 kn"] {
            let candidate = first([line("1234567", y: 0.1, height: 0.08), line(text, y: 0.4)])
            XCTAssertEqual(candidate?.value, 84_512, text)
            XCTAssertEqual(candidate?.isMiles, false, text)
        }
    }

    func testSegmentDigitsWithAttachedUnit() {
        XCTAssertEqual(first([line("2S85km"), line("140", y: 0.1)])?.value, 2_585)
    }

    func testSeparateUnitBoxJustToTheRight() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("31560", x: 0.1, y: 0.1, width: 0.2, height: 0.08),
            line("2585", x: 0.5, y: 0.5, width: 0.12, height: 0.04),
            line("km", x: 0.625, y: 0.51, width: 0.04, height: 0.025),
        ])
        XCTAssertEqual(candidates.first?.value, 2_585)
    }

    func testUnitFarAwayDoesNotAttach() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("31560", x: 0.1, y: 0.1, width: 0.2, height: 0.05),
            line("2585", x: 0.5, y: 0.5, width: 0.12, height: 0.05),
            line("km", x: 0.9, y: 0.9, width: 0.04, height: 0.025),
        ])
        XCTAssertEqual(candidates.first?.value, 31_560)
    }

    func testMilesAreConvertedAndMarked() {
        for text in ["1500 mi", "1500 MI", "1500 mil", "1500 miles", "1500 Mile", "1500 MİL"] {
            let candidate = first([line(text)])
            XCTAssertEqual(candidate?.value, 2_414, text)
            XCTAssertEqual(candidate?.isMiles, true, text)
            XCTAssertEqual(candidate?.printed, "1500 mi", text)
        }
    }

    func testStrayMileWordElsewhereDoesNotConvert() {
        let candidate = first([line("MI 84512 KMART")])
        XCTAssertEqual(candidate?.value, 84_512)
        XCTAssertEqual(candidate?.isMiles, false)
    }

    func testSpeedConsumptionAndRangeAreNotOdometers() {
        XCTAssertTrue(DisplayReadingParser.odometerCandidates([
            line("120 km/h"), line("6.4 L/100 km"), line("RANGE 320 km"), line("MENZIL 320 km"), line("DTE 320 km"),
        ]).isEmpty)
    }

    func testConsumptionUnitMisreadIsNotADistance() {
        for text in ["1100 km", "1/100 km.", "4/00 km", "1/10 km", "l/100 km"] {
            XCTAssertTrue(DisplayReadingParser.odometerCandidates([line(text)]).isEmpty, text)
        }
        XCTAssertEqual(first([line("11100 km")])?.value, 11_100, "A real five-digit reading stays")
    }

    func testDigitsGluedToAWordRankLast() {
        let candidates = DisplayReadingParser.odometerCandidates([line("RP40000", y: 0.2), line("2749", y: 0.5)])
        XCTAssertEqual(candidates.first?.value, 2_749)
    }

    func testMisreadUnitAloneIsNotAUnit() {
        // "tam" alone is a word, not a km label; it must not attach to the number on its left.
        let candidates = DisplayReadingParser.odometerCandidates([
            line("31560", x: 0.1, y: 0.1, width: 0.2, height: 0.08),
            line("2585", x: 0.5, y: 0.5, width: 0.12, height: 0.04),
            line("tam", x: 0.625, y: 0.51, width: 0.04, height: 0.025),
        ])
        XCTAssertEqual(candidates.first?.value, 31_560)
    }

    func testUnitAfterHelper() {
        XCTAssertEqual(DisplayReadingParser.unitAfter("KM"), .kilometre)
        XCTAssertEqual(DisplayReadingParser.unitAfter(" KILOMETRE"), .kilometre)
        XCTAssertEqual(DisplayReadingParser.unitAfter(" MILES"), .mile)
        XCTAssertNil(DisplayReadingParser.unitAfter("  KM"), "Two spaces: not attached")
        XCTAssertNil(DisplayReadingParser.unitAfter(" KMART"))
        XCTAssertNil(DisplayReadingParser.unitAfter(":"))
    }

    func testMilesNoteStringExists() {
        XCTAssertNotEqual(L10n.string("display_reading.odometer.miles_converted"), "display_reading.odometer.miles_converted")
    }

    // MARK: Several distances on one cluster

    func testTenthsReadAsWholeKilometres() {
        let candidate = first([line("2749.4 km")])
        XCTAssertEqual(candidate?.value, 2_749)
        XCTAssertEqual(candidate?.printed, "2749.4")
        XCTAssertEqual(first([line("84.512 km")])?.value, 84_512, "Three digits after the point are thousands")
    }

    /// One pass keeps the point, another drops it: the dropped reading is ten times too big.
    func testDroppedDecimalPointIsNotAReading() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("120 T 27494 km", x: 0.21, y: 0.75, width: 0.13, height: 0.031),
            ReceiptTextLine(text: "2749.4", box: CGRect(x: 0.26, y: 0.74, width: 0.06, height: 0.025), source: .fast),
        ], imageAspect: 972.0 / 520.0)
        XCTAssertEqual(candidates.first?.value, 2_749)
        XCTAssertFalse(candidates.contains { $0.value == 27_494 })
    }

    /// Night cluster: every full-photo pass read "192182 km"; the close-up gave the point back.
    func testCloseUpPointReplacesTheTenTimesReading() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("120x 192182 km PRNDS", x: 0.264, y: 0.602, width: 0.260, height: 0.016),
            line("324 km", x: 0.65, y: 0.604, width: 0.06, height: 0.015),
            line("19218.2 KM", x: 0.313, y: 0.602, width: 0.074, height: 0.016),
        ], imageAspect: 0.75)
        XCTAssertEqual(candidates.first?.value, 19_218)
        XCTAssertFalse(candidates.contains { $0.value == 192_182 })
    }

    func testCloseUpOnlyRestoresThePointOfTheSameDigits() {
        XCTAssertEqual(DisplayReadingParser.tenthsReading(of: "192182", in: "•120°c 19218.2 km"), "19218.2 KM")
        XCTAssertEqual(DisplayReadingParser.tenthsReading(of: "192182", in: "19218,2 km"), "19218,2 KM")
        XCTAssertEqual(DisplayReadingParser.tenthsReading(of: "15002", in: "1500.2 mi"), "1500.2 MI")
        XCTAssertNil(DisplayReadingParser.tenthsReading(of: "192182", in: "192182 km"), "No point: a real six-digit reading")
        XCTAssertNil(DisplayReadingParser.tenthsReading(of: "192182", in: "19213.2 km"), "Other digits")
        XCTAssertNil(DisplayReadingParser.tenthsReading(of: "192182", in: "192.182 km"), "Thousands, not a tenth")
    }

    func testTemperatureOnTheSameLineDoesNotHideTheOdometer() {
        for text in ["-12.0°C 19218.2 km", "-120° 19218.2 km", "19218.2 km 12 °C"] {
            XCTAssertEqual(DisplayReadingParser.odometerCandidates([line(text)]).map(\.value), [19_218], text)
        }
        XCTAssertTrue(DisplayReadingParser.odometerCandidates([line("120°C"), line("-12.0 °C")]).isEmpty)
    }

    func testPercentSignOnTheSameLineDoesNotHideTheOdometer() {
        for text in ["+120x 19218.2 km ($ % Y PRNDS", "19218.2 km 80%", "%80 19218.2 km"] {
            XCTAssertEqual(first([line(text)])?.value, 19_218, text)
        }
        XCTAssertTrue(DisplayReadingParser.odometerCandidates([line("100%"), line("%100"), line("100 %")]).isEmpty)
    }

    func testTotalLabelDecidesBetweenSeveralKilometreValues() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("RNG", x: 0.1, y: 0.1, width: 0.06, height: 0.03),
            line("98450 km", x: 0.1, y: 0.15, width: 0.2, height: 0.05),
            line("TOTAL", x: 0.6, y: 0.1, width: 0.08, height: 0.03),
            line("45210 km", x: 0.6, y: 0.15, width: 0.2, height: 0.05),
        ])
        XCTAssertEqual(candidates.first?.value, 45_210)
    }

    func testWithoutLabelTheLargestKilometreValueLeads() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("246.7 km", y: 0.4), line("356 km", y: 0.8), line("2749 km", y: 0.7),
        ])
        XCTAssertEqual(candidates.first?.value, 2_749)
    }
}
