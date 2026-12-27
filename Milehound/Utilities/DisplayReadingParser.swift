import CoreGraphics
import Foundation

/// One number found on a dashboard or pump display, with where it sits in the photo (Vision coordinates, top-left origin).
struct DisplayReadingCandidate: Equatable, Sendable, Hashable {
    let value: Double
    let printed: String
    let box: CGRect
    /// Odometer printed in miles; `value` is already converted to km, `printed` keeps the miles.
    var isMiles = false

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

    /// Whole-km readings, biggest printed digits first. Speeds, times, percentages, temperatures,
    /// and fuel range are skipped. A number with a distance unit right after it ("2585 km",
    /// "2585km", "1500 mi", or a separate "km" just to its right) ranks above everything else;
    /// among several of those, a TOTAL / ODO label decides, then the largest (the odometer is
    /// the longest distance a cluster shows). Lines may repeat from several OCR passes: a value
    /// more passes agree on ranks higher. Tenths ("2749.4 km") read as whole km, and an integer
    /// that is the same digits without the point ("27494") is dropped. Miles become km.
    /// `imageAspect` is the photo's width / height; it turns normalized boxes into a real shape.
    static func odometerCandidates(_ lines: [ReceiptTextLine], imageAspect: CGFloat = 1) -> [DisplayReadingCandidate] {
        let pattern = #/(?:^|[^\d.,])(\d{1,3}(?:[ .,]\d{3})+|\d{1,7}[.,]\d|\d{3,7})(?![\d.,:])/#
        let folded = lines.map { droppingTemperaturesAndPercentages(segmentDigits(ReceiptAmountParser.foldKeepingPunctuation($0.text))) }
        let labelBoxes = zip(lines, folded).compactMap { line, text in isOdometerLabel(text) ? line.box : nil }
        let unitBoxes = zip(lines, folded).compactMap { line, text in standaloneUnit(text).map { (line.box, $0) } }
        let dial = dialScaleValues(folded)
        var sightings: [OdometerSighting] = []
        for (line, text) in zip(lines, folded) {
            if isNonOdometerLine(text) || !hasTextShape(line, imageAspect: imageAspect) { continue }
            let lineUnit = unitOnLine(text)
            let underLabel = text.contains("ODO") || labelBoxes.contains { isBelowLabel(line.box, label: $0) }
            let unitBeside = unitBoxes.first { isUnitBeside($0.0, number: line.box, imageAspect: imageAspect) }?.1
            // A segment "1" lights only its right edge: OCR leaves a gap before it ("282 1" for 2821).
            // The joined reading leads; the split one stays as a lower choice.
            let joined = joiningSplitOnes(text)
            let readings = joined == text ? [(text, 0.0)] : [(joined, 0.0), (text, 1.5)]
            for (text, splitPenalty) in readings {
                for match in text.matches(of: pattern) {
                    let printed = String(match.output.1)
                    let tenths = tenthsParts(printed)
                    let wholeDigits = tenths?.whole ?? printed.filter(\.isNumber)
                    guard let reading = Int(wholeDigits) else { continue }
                    // Only a unit tied to this number decides miles; a stray "MI" elsewhere does not.
                    let attached = unitAfter(text[match.range.upperBound...]) ?? unitBeside
                    // "RPMx1000" read as "RP40000": digits glued to a word are rarely a reading.
                    let gluedToWord = text[match.range].first?.isLetter == true
                    let value = attached == .mile ? Int((Double(reading) * Self.kilometresPerMile).rounded()) : reading
                    guard VehicleOdometerService.readingRange.contains(value), reading >= 10 else { continue }
                    sightings.append(OdometerSighting(
                        observation: "\(line.source)|\(line.box)",
                        value: value,
                        printed: attached == .mile ? "\(printed) mi" : printed,
                        box: line.box,
                        isMiles: attached == .mile,
                        allDigits: printed.filter(\.isNumber),
                        isTenths: tenths != nil,
                        base: Double(wholeDigits.count) + min(line.box.height, 0.08) * 40
                            - (dial.contains(value) ? 3 : 0) + (line.source == .fast ? 1 : 0)
                            - (gluedToWord ? 2 : 0) - splitPenalty,
                        unitScore: attached != nil ? 5 : (lineUnit != nil ? 2 : 0),
                        labelScore: underLabel ? 3 : 0,
                        hasAttachedKilometres: attached != nil
                    ))
                }
            }
        }
        sightings = favoringLitMiddleSegments(mergingDroppedPoints(sightings))
        let unitValues = Set(sightings.filter(\.hasAttachedKilometres).map(\.value))
        let largestWithUnit = unitValues.count > 1 ? unitValues.max() : nil

        var best: [Int: (candidate: DisplayReadingCandidate, score: Double)] = [:]
        // Top guesses of one observation share its box and pass; they count once.
        var passes: [Int: Set<String>] = [:]
        for sighting in sightings {
            passes[sighting.value, default: []].insert(sighting.observation)
            let score = sighting.base + sighting.unitScore + sighting.labelScore
                + (sighting.value == largestWithUnit ? 1.5 : 0)
            if score > best[sighting.value]?.score ?? -.infinity {
                best[sighting.value] = (sighting.candidate, score)
            }
        }
        let ranked = best.map { value, entry in
            (entry.candidate, entry.score + 0.5 * Double(passes[value, default: []].count - 1))
        }
        return unique(ranked.sorted { $0.1 > $1.1 }.map(\.0))
    }

    private struct OdometerSighting {
        var observation: String
        var value: Int
        var printed: String
        var box: CGRect
        var isMiles: Bool
        /// Every digit printed, the tenth included: "2749.4" → "27494".
        var allDigits: String
        var isTenths: Bool
        var base: Double
        var unitScore: Double
        var labelScore: Double
        var hasAttachedKilometres: Bool
        var dropped = false

        var candidate: DisplayReadingCandidate {
            DisplayReadingCandidate(value: Double(value), printed: printed, box: box, isMiles: isMiles)
        }
    }

    /// "2749.4" → ("2749", "4"). A single digit after the point is a tenth; three are thousands.
    private static func tenthsParts(_ printed: String) -> (whole: String, tenth: String)? {
        guard let separator = printed.lastIndex(where: { $0 == "." || $0 == "," }) else { return nil }
        let tail = printed[printed.index(after: separator)...]
        guard tail.count == 1, tail.allSatisfy(\.isNumber) else { return nil }
        return (String(printed[..<separator]).filter(\.isNumber), String(tail))
    }

    /// Close-up text that shows the same digits with a tenth: "192182" in "-12.0°C 19218.2 km" →
    /// "19218.2 KM". Any other digits, or no point, give nothing.
    static func tenthsReading(of digits: String, in text: String) -> String? {
        let folded = ReceiptAmountParser.foldKeepingPunctuation(text)
        for match in folded.matches(of: #/(?:^|[^\d.,])(\d+[.,]\d)(?![\d.,:])/#) {
            let printed = String(match.output.1)
            guard printed.filter(\.isNumber) == digits else { continue }
            switch unitAfter(folded[match.range.upperBound...]) {
            case .kilometre: return "\(printed) KM"
            case .mile: return "\(printed) MI"
            case nil: return printed
            }
        }
        return nil
    }

    /// The outside temperature often shares a row with the odometer ("-12.0°C 19218.2 km").
    /// Only the temperature goes; the rest of the line still counts. The same for "80 %" or "%80".
    private static func droppingTemperaturesAndPercentages(_ folded: String) -> String {
        folded.replacingOccurrences(
            of: #"(?<![\d.,])[-+]?\d{1,3}(?:[.,]\d)? ?(?:°(?: ?[CF](?![A-Z]))?|%)|% ?\d{1,3}(?![\d.,])"#,
            with: " ",
            options: .regularExpression
        )
    }

    /// One pass reads "2749.4 km", another drops the point and reads "27494 km" in the same place.
    /// The integer is the misread: it goes, and its unit and label credit move to the tenths reading.
    private static func mergingDroppedPoints(_ sightings: [OdometerSighting]) -> [OdometerSighting] {
        var result = sightings
        for index in result.indices where !result[index].isTenths && result[index].allDigits.count >= 4 {
            let digits = result[index].allDigits
            let box = result[index].box.insetBy(dx: -0.01, dy: -0.01)
            guard let match = result.indices.first(where: {
                result[$0].isTenths && result[$0].allDigits == digits && result[$0].box.intersects(box)
            }) else { continue }
            result[index].dropped = true
            // The pass that dropped the point still saw these digits here.
            result[match].base += 0.5
            result[match].unitScore = max(result[match].unitScore, result[index].unitScore)
            result[match].labelScore = max(result[match].labelScore, result[index].labelScore)
            result[match].hasAttachedKilometres = result[match].hasAttachedKilometres || result[index].hasAttachedKilometres
        }
        return result.filter { !$0.dropped }
    }

    /// A dim middle segment turns 8 into 0 ("2021" for 2821); a dark segment rarely lights up.
    /// Of two readings in the same place that differ only by 8 where the other has 0, the 8 leads.
    private static func favoringLitMiddleSegments(_ sightings: [OdometerSighting]) -> [OdometerSighting] {
        var result = sightings
        for index in result.indices {
            let digits = Array(result[index].allDigits)
            guard digits.contains("8") else { continue }
            let box = result[index].box.insetBy(dx: -0.01, dy: -0.01)
            let beatsAMisread = sightings.contains { other in
                let otherDigits = Array(other.allDigits)
                guard otherDigits.count == digits.count, otherDigits != digits, other.box.intersects(box) else { return false }
                return zip(digits, otherDigits).allSatisfy { $0 == $1 || ($0 == "8" && $1 == "0") }
            }
            if beatsAMisread { result[index].base += 0.5 }
        }
        return result
    }

    /// Seven-segment digits come back as look-alike letters ("2S85", "B4O12"). A run that is
    /// mostly digits already gets its letters mapped back; words such as TOTAL or ODO stay.
    static func segmentDigits(_ folded: String) -> String {
        let lookalikes: [Character: Character] = [
            "O": "0", "D": "0", "Q": "0", "I": "1", "L": "1", "|": "1",
            "Z": "2", "S": "5", "G": "6", "B": "8",
        ]
        var characters = Array(folded)
        var index = 0
        while index < characters.count {
            guard isSegmentCharacter(characters[index]) else { index += 1; continue }
            var end = index
            while end < characters.count, isSegmentCharacter(characters[end]) { end += 1 }
            let run = characters[index..<end]
            let digitCount = run.filter(\.isNumber).count
            if (3...8).contains(run.count), digitCount >= 2, digitCount * 2 >= run.count {
                for position in index..<end { characters[position] = lookalikes[characters[position]] ?? characters[position] }
            }
            index = end
        }
        return String(characters)
    }

    /// "282 1-" → "2821-", "282 I" → "2821". Only a lone 1 (or its look-alikes) right after a
    /// digit group joins; "282 14" or "TRIP I" stay as they are.
    static func joiningSplitOnes(_ folded: String) -> String {
        folded.replacingOccurrences(
            of: #"(?<=\d) ([1I|])(?![\dA-Z])"#,
            with: "1",
            options: .regularExpression
        )
    }

    private static func isSegmentCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isNumber || "ODQILZSGB|".contains(character))
    }

    /// Printed text is a row of characters about as wide as tall. A box far taller than its text
    /// (a gauge, a reflection) is a misread, however big it is.
    private static func hasTextShape(_ line: ReceiptTextLine, imageAspect: CGFloat) -> Bool {
        let characters = max(line.text.count, 1)
        guard line.box.height > 0 else { return false }
        let perCharacter = line.box.width * imageAspect / line.box.height / CGFloat(characters)
        return perCharacter >= 0.2
    }

    /// Speedometer and rev scales print round numbers in steps (20, 40, 60 … 140). Three or more
    /// round values under 400 mark them as a dial; they stay as choices but rank last.
    private static func dialScaleValues(_ folded: [String]) -> Set<Int> {
        let pattern = #/(?:^|\D)(\d{2,3})(?!\d)/#
        var round = Set<Int>()
        for text in folded {
            for match in text.matches(of: pattern) {
                if let value = Int(match.output.1), value < 400, value % 10 == 0 { round.insert(value) }
            }
        }
        return round.count >= 3 ? round : []
    }

    static let kilometresPerMile = 1.609344

    enum DistanceUnit: Equatable, Sendable {
        case kilometre
        case mile
    }

    /// Unit words as OCR prints them after a number. The last group is how Vision misreads a
    /// small "km" next to segment digits ("2585 tam", "aSOS Hm", "2585™m").
    private static let kilometreWords: Set<String> = [
        "KM", "KMS", "KILOMETRE", "KILOMETRES", "KILOMETER", "KILOMETERS",
        "HM", "TAM", "™M", "KN", "XM", "KIM",
    ]
    private static let mileWords: Set<String> = ["MI", "MIL", "MILE", "MILES"]
    /// Misread spellings count only right after a number, never as a word on their own.
    private static let misreadKilometreWords: Set<String> = ["HM", "TAM", "™M", "KN", "XM", "KIM"]

    /// Unit that follows the number directly, with at most a space between.
    static func unitAfter(_ tail: Substring) -> DistanceUnit? {
        var rest = tail.drop { $0 == " " }
        guard tail.count - rest.count <= 1 else { return nil }
        rest = rest.prefix { $0.isLetter || $0 == "™" || $0 == "." }
        let word = String(rest).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if kilometreWords.contains(word) { return .kilometre }
        if mileWords.contains(word) { return .mile }
        return nil
    }

    /// A unit written anywhere on the line, as a whole word.
    private static func unitOnLine(_ folded: String) -> DistanceUnit? {
        let words = folded.split { !($0.isLetter || $0 == "™") }.map(String.init)
        if words.contains(where: { kilometreWords.contains($0) && !misreadKilometreWords.contains($0) }) { return .kilometre }
        if folded.range(of: #"\d(KM|KMS)\b"#, options: .regularExpression) != nil { return .kilometre }
        if words.contains(where: mileWords.contains) { return .mile }
        return nil
    }

    /// A line that is nothing but a unit, such as the small "km" printed beside an odometer.
    private static func standaloneUnit(_ folded: String) -> DistanceUnit? {
        let word = folded.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        if kilometreWords.contains(word), !misreadKilometreWords.contains(word) { return .kilometre }
        if mileWords.contains(word) { return .mile }
        return nil
    }

    /// Unit box starts just after the number on the same row.
    private static func isUnitBeside(_ unit: CGRect, number: CGRect, imageAspect: CGFloat) -> Bool {
        let gap = (unit.minX - number.maxX) * imageAspect
        let sameRow = abs(unit.midY - number.midY) < number.height
        return sameRow && gap > -number.height && gap < number.height * 1.5
    }

    private static func isNonOdometerLine(_ folded: String) -> Bool {
        let blocked = ["KM/H", "KMH", "MPH", "RPM", "°", "L/100", "/100", "KM/L", "TRIP", "RANGE", "MENZIL", "DTE"]
        return blocked.contains { folded.contains($0) } || isConsumptionUnitMisread(folded)
            // A "%" away from any digit is a dashboard icon misread; it says nothing about the numbers.
            || folded.range(of: #"\d ?%|%\d"#, options: .regularExpression) != nil
    }

    /// The "l/100 km" printed under a consumption value, read without its slash: "1100 KM",
    /// "4/00 KM", "1/10 KM". A line that is only that is a unit, not a distance.
    private static func isConsumptionUnitMisread(_ folded: String) -> Bool {
        let compact = folded.filter { !$0.isWhitespace }
        return compact.range(of: #"^[1LI4](/?100|/00|/10)KM\.?$"#, options: .regularExpression) != nil
    }

    private static func isOdometerLabel(_ folded: String) -> Bool {
        ["TOTAL", "ODO", "TOPLAM KM", "KILOMETRE SAYACI"].contains { folded.contains($0) }
            && !folded.contains(where: \.isNumber)
    }

    /// Label sits just above the number and overlaps it sideways (top-left origin).
    private static func isBelowLabel(_ box: CGRect, label: CGRect) -> Bool {
        let gap = box.minY - label.maxY
        return gap > -label.height && gap < max(label.height, box.height) * 1.5
            && box.minX < label.maxX && label.minX < box.maxX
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
            let folded = ReceiptAmountParser.foldKeepingPunctuation(line.text)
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
