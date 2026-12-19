import CoreGraphics
import XCTest
@testable import Milehound

final class ReceiptFuelFieldsParserTests: XCTestCase {
    private func lines(_ rows: [String]) -> [ReceiptTextLine] {
        rows.enumerated().map { index, text in
            ReceiptTextLine(text: text, box: CGRect(x: 0, y: CGFloat(index) * 0.05, width: 1, height: 0.04))
        }
    }

    func testPumpQRReadsLitresAndFuelName() throws {
        let fields = try XCTUnwrap(ReceiptFuelFieldsParser.parsePumpQR(ReceiptFixtures.pumpQR))
        XCTAssertEqual(fields.litres, 40.25)
        XCTAssertEqual(fields.fuelName, "KURSUNSUZ95")
        XCTAssertEqual(fields.source, .pumpQR)
        XCTAssertNil(fields.total)
    }

    func testPumpQRAcceptsAtSeparator() throws {
        let fields = try XCTUnwrap(ReceiptFuelFieldsParser.parsePumpQR(ReceiptFixtures.pumpQRAtSeparated))
        XCTAssertEqual(fields.litres, 52.10)
        XCTAssertEqual(fields.fuelName, "MOTORIN")
    }

    func testPumpQRRejectsWrongVKNDatesAndImplausibleLitres() {
        XCTAssertNil(ReceiptFuelFieldsParser.parsePumpQR("12345 18.12.2026 0042 MOTORIN 40,25"), "VKN must be 10–11 digits")
        XCTAssertNil(ReceiptFuelFieldsParser.parsePumpQR("1234567890 18.12.2026 0042 MOTORIN"), "Only a date carries a separator")
        XCTAssertNil(ReceiptFuelFieldsParser.parsePumpQR("1234567890 18.12.2026 0042 MOTORIN 450,00"), "450 L is not a car")
        XCTAssertNil(ReceiptFuelFieldsParser.parsePumpQR("https://example.com/qr"))
    }

    func testEArchiveQRReadsPayableWhenTaxAddsUp() throws {
        let fields = try XCTUnwrap(ReceiptFuelFieldsParser.parseEArchiveQR(ReceiptFixtures.eArchiveQR))
        XCTAssertEqual(fields.total, 1_696.54)
        XCTAssertNil(fields.litres, "e-Archive never carries litres")
        XCTAssertEqual(fields.source, .eArchiveQR)
    }

    func testEArchiveQRRejectsMismatchAndGarbage() {
        XCTAssertNil(ReceiptFuelFieldsParser.parseEArchiveQR(ReceiptFixtures.eArchiveQRMismatch))
        XCTAssertNil(ReceiptFuelFieldsParser.parseEArchiveQR("{not json"))
        XCTAssertNil(ReceiptFuelFieldsParser.parseEArchiveQR(#"{"odenecek":"0"}"#))
    }

    func testTurkishTextLinesGiveLitresAndUnitPrice() throws {
        let fields = try XCTUnwrap(ReceiptFuelFieldsParser.parseText(ReceiptFixtures.textLines))
        XCTAssertEqual(fields.litres, 40.25)
        XCTAssertEqual(fields.unitPrice, 42.15)
        XCTAssertEqual(fields.source, .text)
    }

    func testEnglishTextLinesGiveLitres() throws {
        let fields = try XCTUnwrap(ReceiptFuelFieldsParser.parseText(ReceiptFixtures.englishTextLines))
        XCTAssertEqual(fields.litres, 40.25)
    }

    func testTextWithoutLitresIsNil() {
        XCTAssertNil(ReceiptFuelFieldsParser.parseText(["MARKET", "TOPLAM 120,00"]))
    }

    func testQRWinsAndTextFillsGaps() throws {
        let fields = try XCTUnwrap(ReceiptFuelFieldsParser.parse(
            payloads: [ReceiptFixtures.pumpQR],
            lines: lines(ReceiptFixtures.textLines)
        ))
        XCTAssertEqual(fields.source, .pumpQR)
        XCTAssertEqual(fields.litres, 40.25)
        XCTAssertEqual(fields.unitPrice, 42.15)
    }

    func testUnitPriceDroppedWhenItContradictsTotal() throws {
        let fields = try XCTUnwrap(ReceiptFuelFieldsParser.parse(
            payloads: [ReceiptFixtures.eArchiveQR],
            lines: lines(["40,25 LT X 30,00"])
        ))
        XCTAssertEqual(fields.total, 1_696.54)
        XCTAssertEqual(fields.litres, 40.25)
        XCTAssertNil(fields.unitPrice, "40.25 × 30 is far from 1,696.54")
    }

    func testNothingUsefulReturnsNil() {
        XCTAssertNil(ReceiptFuelFieldsParser.parse(payloads: ["hello"], lines: lines(["THANK YOU"])))
    }

    func testDecimalHandlesBothLocales() {
        XCTAssertEqual(ReceiptFuelFieldsParser.decimal("1.696,54"), 1_696.54)
        XCTAssertEqual(ReceiptFuelFieldsParser.decimal("1,696.54"), 1_696.54)
        XCTAssertEqual(ReceiptFuelFieldsParser.decimal("40,25"), 40.25)
        XCTAssertEqual(ReceiptFuelFieldsParser.decimal(" 40.25 "), 40.25)
        XCTAssertNil(ReceiptFuelFieldsParser.decimal("abc"))
    }
}

final class DisplayReadingParserTests: XCTestCase {
    private func line(_ text: String, height: CGFloat = 0.05, y: CGFloat = 0) -> ReceiptTextLine {
        ReceiptTextLine(text: text, box: CGRect(x: 0, y: y, width: 0.5, height: height))
    }

    func testOdometerPrefersBiggestDigitsAndKmLabel() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("12:45", height: 0.08),
            line("ODO 84 512 km", height: 0.06),
            line("TRIP A 312.4", height: 0.06),
            line("22°C", height: 0.04),
        ])
        XCTAssertEqual(candidates.first?.value, 84_512)
        XCTAssertFalse(candidates.contains { $0.value == 312 }, "TRIP lines are skipped")
        XCTAssertFalse(candidates.contains { $0.value == 1_245 }, "Clock time is not a reading")
    }

    func testOdometerSkipsSpeedAndConsumptionLines() {
        let candidates = DisplayReadingParser.odometerCandidates([
            line("120 km/h"),
            line("6.4 L/100"),
            line("2500 RPM"),
            line("85%"),
        ])
        XCTAssertTrue(candidates.isEmpty)
    }

    func testOdometerDeduplicatesSameValue() {
        let candidates = DisplayReadingParser.odometerCandidates([line("84512"), line("84.512"), line("100200")])
        XCTAssertEqual(candidates.map(\.value), [100_200, 84_512])
    }

    func testOdometerCapsCandidates() {
        let candidates = DisplayReadingParser.odometerCandidates(
            ["100200", "100300", "100400", "100500", "100600", "100700"].map { line($0) }
        )
        XCTAssertEqual(candidates.count, DisplayReadingParser.maxCandidates)
    }

    func testPumpLabelledRows() {
        let reading = DisplayReadingParser.pumpReading([
            line("TUTAR 1696,54"),
            line("LITRE 40,25"),
            line("BIRIM FIYAT 42,15"),
        ])
        XCTAssertEqual(reading.amounts.map(\.value), [1_696.54])
        XCTAssertEqual(reading.litres.map(\.value), [40.25])
        XCTAssertFalse(reading.isEmpty)
    }

    func testPumpUnlabeledTripleIsRecognisedByProduct() {
        let reading = DisplayReadingParser.pumpReading([
            line("1696,54"),
            line("40,25"),
            line("42,15"),
        ])
        XCTAssertEqual(reading.amounts.map(\.value), [1_696.54])
        XCTAssertEqual(reading.litres.map(\.value), [40.25])
    }

    func testPumpUnrelatedNumbersStayEmpty() {
        let reading = DisplayReadingParser.pumpReading([line("12,00"), line("7,50"), line("3,10")])
        XCTAssertTrue(reading.isEmpty)
    }

    func testPumpLitreRowRejectsImplausibleVolume() {
        let reading = DisplayReadingParser.pumpReading([line("LITRE 999,00"), line("TUTAR 500,00")])
        XCTAssertTrue(reading.litres.isEmpty)
        XCTAssertEqual(reading.amounts.map(\.value), [500])
    }
}
