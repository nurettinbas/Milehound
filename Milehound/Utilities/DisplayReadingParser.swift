import CoreGraphics
import Foundation

/// One number found on a dashboard or pump display, with where it sits in the photo (Vision coordinates, top-left origin).
struct DisplayReadingCandidate: Equatable, Sendable, Hashable {
    let value: Double
    let printed: String
    let box: CGRect

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.value == rhs.value && lhs.printed == rhs.printed }
    func hash(into hasher: inout Hasher) {
        hasher.combine(value)
        hasher.combine(printed)
    }
}

enum DisplayReadingKind: Equatable, Sendable {
    case odometer
    case pumpDisplay
}

/// Pump display reading. Litres and amount are separate choices; either may be missing.
struct PumpDisplayReading: Equatable, Sendable {
    var litres: [DisplayReadingCandidate]
    var amounts: [DisplayReadingCandidate]

    var isEmpty: Bool { litres.isEmpty && amounts.isEmpty }
}

/// Rule-based reading of OCR lines. Nothing is applied until the user confirms in the sheet.
enum DisplayReadingParser {
    static let maxCandidates = 4

    // MARK: Odometer

    /// Whole-km readings, biggest printed digits first. Speeds, times, percentages, and temperatures are skipped.
    static func odometerCandidates(_ lines: [ReceiptTextLine]) -> [DisplayReadingCandidate] {
        let pattern = #/(?:^|[^\d.,])(\d{1,3}(?:[ .,]\d{3})+|\d{3,7})(?![\d.,:])/#
        var scored: [(candidate: DisplayReadingCandidate, score: Double)] = []
        for line in lines {
            let folded = ReceiptAmountParser.fold(line.text)
            if isNonOdometerLine(folded) { continue }
            let mentionsKm = folded.contains("KM") || folded.contains("ODO") || folded.contains("MILE")
            for match in folded.matches(of: pattern) {
                let printed = String(match.output.1)
                let digits = printed.filter(\.isNumber)
                guard let value = Int(digits), VehicleOdometerService.readingRange.contains(value), value >= 10 else { continue }
                let candidate = DisplayReadingCandidate(value: Double(value), printed: printed, box: line.box)
                let score = Double(digits.count) + line.box.height * 40 + (mentionsKm ? 3 : 0)
                scored.append((candidate, score))
            }
        }
        return unique(scored.sorted { $0.score > $1.score }.map(\.candidate))
    }

    private static func isNonOdometerLine(_ folded: String) -> Bool {
        let blocked = ["KM/H", "KMH", "MPH", "RPM", "%", "°", "L/100", "KM/L", "TRIP"]
        return blocked.contains { folded.contains($0) }
    }

    // MARK: Pump display

    /// Labelled values first (`LITRE`, `TUTAR`, `TL`…). Without labels, three numbers where
    /// amount ≈ litres × unit price identify the rows.
    static func pumpReading(_ lines: [ReceiptTextLine]) -> PumpDisplayReading {
        let pattern = #/(\d{1,6}[.,]\d{2,3})/#
        var litres: [DisplayReadingCandidate] = []
        var amounts: [DisplayReadingCandidate] = []
        var unlabeled: [DisplayReadingCandidate] = []
        for line in lines {
            let folded = ReceiptAmountParser.fold(line.text)
            let values = folded.matches(of: pattern).compactMap { match -> DisplayReadingCandidate? in
                let printed = String(match.output.1)
                guard let value = ReceiptFuelFieldsParser.decimal(printed), value > 0 else { return nil }
                return DisplayReadingCandidate(value: value, printed: printed, box: line.box)
            }
            guard !values.isEmpty else { continue }
            if isPriceLine(folded) { continue }
            if isLitreLine(folded) {
                litres += values.filter { ReceiptFuelFieldsParser.plausibleLitres.contains($0.value) }
            } else if isAmountLine(folded) {
                amounts += values
            } else {
                unlabeled += values
            }
        }
        if litres.isEmpty || amounts.isEmpty, let triple = unlabeledTriple(unlabeled) {
            if amounts.isEmpty { amounts = [triple.amount] }
            if litres.isEmpty { litres = [triple.litres] }
        }
        return PumpDisplayReading(litres: unique(litres), amounts: unique(amounts))
    }

    private static func isLitreLine(_ folded: String) -> Bool {
        ["LITRE", "LITER", "LT", "VOLUME", "MIKTAR", "HACIM"].contains { folded.contains($0) }
    }

    private static func isAmountLine(_ folded: String) -> Bool {
        ["TUTAR", "TOPLAM", "AMOUNT", "SALE", "TL", "₺", "TRY"].contains { folded.contains($0) }
    }

    private static func isPriceLine(_ folded: String) -> Bool {
        ["BIRIM", "FIYAT", "PRICE", "/LT", "/L"].contains { folded.contains($0) }
    }

    private static func unlabeledTriple(_ values: [DisplayReadingCandidate]) -> (amount: DisplayReadingCandidate, litres: DisplayReadingCandidate)? {
        for amount in values {
            for litre in values where litre != amount && ReceiptFuelFieldsParser.plausibleLitres.contains(litre.value) {
                for price in values where price != amount && price != litre {
                    if abs(litre.value * price.value - amount.value) / amount.value < 0.02 {
                        return (amount, litre)
                    }
                }
            }
        }
        return nil
    }

    private static func unique(_ candidates: [DisplayReadingCandidate]) -> [DisplayReadingCandidate] {
        var seen = Set<Double>()
        return Array(candidates.filter { seen.insert($0.value).inserted }.prefix(maxCandidates))
    }
}
