import Foundation

/// Fuel details read from a pump receipt. Every field is optional; the user confirms before saving.
struct ReceiptFuelFields: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        /// GİB pump cash register QR: `VKN DATE RECEIPT_NO FUEL QUANTITY` (spaces or `@`).
        case pumpQR
        /// e-Archive invoice QR (JSON). Carries the payable total, never litres.
        case eArchiveQR
        /// OCR text line such as `45,23 LT`.
        case text
    }

    var litres: Double?
    var unitPrice: Double?
    var total: Double?
    var fuelName: String?
    var source: Source
}

enum ReceiptFuelFieldsParser {
    static let plausibleLitres = 0.5...300.0
    static let totalTolerance = 0.03

    /// QR first (structured), then OCR text. Litres × unit price must match the total when all three exist.
    static func parse(payloads: [String], lines: [ReceiptTextLine]) -> ReceiptFuelFields? {
        let fromQR = payloads.lazy.compactMap { parsePumpQR($0) ?? parseEArchiveQR($0) }.first
        let fromText = parseText(lines.map(\.text))
        var merged: ReceiptFuelFields?
        switch (fromQR, fromText) {
        case let (qr?, text?):
            merged = ReceiptFuelFields(
                litres: qr.litres ?? text.litres,
                unitPrice: qr.unitPrice ?? text.unitPrice,
                total: qr.total ?? text.total,
                fuelName: qr.fuelName ?? text.fuelName,
                source: qr.source
            )
        case let (qr?, nil): merged = qr
        case let (nil, text?): merged = text
        default: merged = nil
        }
        guard var fields = merged else { return nil }
        if let litres = fields.litres, let price = fields.unitPrice, let total = fields.total, total > 0 {
            if abs(litres * price - total) / total > totalTolerance { fields.unitPrice = nil }
        }
        guard fields.litres != nil || fields.total != nil else { return nil }
        return fields
    }

    static func parsePumpQR(_ payload: String) -> ReceiptFuelFields? {
        let tokens = payload
            .components(separatedBy: CharacterSet(charactersIn: "@|;").union(.whitespacesAndNewlines))
            .filter { !$0.isEmpty }
        guard tokens.count >= 3, let vkn = tokens.first, (10...11).contains(vkn.count), vkn.allSatisfy(\.isNumber) else {
            return nil
        }
        let body = tokens.dropFirst()
        guard let quantityToken = body.last(where: { $0.contains(",") || $0.contains(".") }),
              !isDate(quantityToken),
              let litres = decimal(quantityToken),
              plausibleLitres.contains(litres)
        else { return nil }
        let name = body
            .filter { token in token.contains { $0.isLetter } }
            .joined(separator: " ")
        return ReceiptFuelFields(litres: litres, unitPrice: nil, total: nil, fuelName: name.isEmpty ? nil : name, source: .pumpQR)
    }

    static func parseEArchiveQR(_ payload: String) -> ReceiptFuelFields? {
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        func number(_ key: String) -> Double? {
            if let value = object[key] as? Double { return value }
            if let value = object[key] as? NSNumber { return value.doubleValue }
            if let value = object[key] as? String { return decimal(value) }
            return nil
        }
        guard let payable = number("odenecek"), payable > 0 else { return nil }
        if let base = number("matrah"), let tax = number("kdv") ?? number("hesaplanankdv"),
           abs(base + tax - payable) / payable > totalTolerance {
            return nil
        }
        return ReceiptFuelFields(litres: nil, unitPrice: nil, total: payable, fuelName: nil, source: .eArchiveQR)
    }

    /// `45,23 LT`, `LITRE 45.23`, `45,23 L X 42,10`.
    static func parseText(_ rows: [String]) -> ReceiptFuelFields? {
        let litrePattern = #/(?i)(\d{1,3}[.,]\d{1,3})\s*(?:lt|ltr|litre|l)\b|(?:litre|lt|miktar)\s*[:=]?\s*(\d{1,3}[.,]\d{1,3})/#
        let pricePattern = #/(?i)(?:x|×|\*|birim\s*fiyat|br\.?\s*fiyat|tl\/lt)\s*[:=]?\s*(\d{1,3}[.,]\d{2,3})/#
        var litres: Double?
        var price: Double?
        for row in rows {
            let folded = ReceiptAmountParser.foldKeepingPunctuation(row)
            if litres == nil, let match = folded.firstMatch(of: litrePattern) {
                let token = match.output.1.map(String.init) ?? match.output.2.map(String.init)
                if let token, let value = decimal(token), plausibleLitres.contains(value) { litres = value }
            }
            if price == nil, let match = folded.firstMatch(of: pricePattern), let value = decimal(String(match.output.1)) {
                price = value
            }
        }
        guard let litres else { return nil }
        return ReceiptFuelFields(litres: litres, unitPrice: price, total: nil, fuelName: nil, source: .text)
    }

    static func decimal(_ token: String) -> Double? {
        let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: " .,"))
        if cleaned.contains(","), cleaned.contains(".") {
            let lastComma = cleaned.lastIndex(of: ",")!
            let lastDot = cleaned.lastIndex(of: ".")!
            let normalized = lastComma > lastDot
                ? cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
                : cleaned.replacingOccurrences(of: ",", with: "")
            return Double(normalized)
        }
        return Double(cleaned.replacingOccurrences(of: ",", with: "."))
    }

    private static func isDate(_ token: String) -> Bool {
        token.filter { $0 == "." || $0 == "/" }.count >= 2
    }
}
