import Foundation

/// Rejects model output that contains a number the facts did not supply.
/// Numbers are compared after normalising Turkish (`1.234,5`) and English (`1,234.5`) separators.
enum IntelligenceOutputGuard {
    static let maxInputLength = 600

    /// Collapsed, trimmed text, or `nil` when it is empty, too long, or carries a foreign number.
    static func validate(_ raw: String, allowedNumbers: [Double], maxLength: Int) -> String? {
        let text = collapsed(raw)
        guard !text.isEmpty, text.count <= maxLength else { return nil }
        guard !containsMarkup(text) else { return nil }
        for token in numberTokens(in: text) {
            let candidates = interpretations(of: token)
            guard candidates.contains(where: { value in allowedNumbers.contains { matches(value, $0) } }) else {
                return nil
            }
        }
        return text
    }

    /// User text sent to the model: trimmed, single-line, and capped.
    static func clippedInput(_ raw: String) -> String {
        String(collapsed(raw).prefix(maxInputLength))
    }

    static func collapsed(_ raw: String) -> String {
        raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”«» ").union(.whitespaces))
    }

    static func numberTokens(in text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for character in text {
            if character.isASCII, character.isNumber {
                current.append(character)
            } else if (character == "." || character == ","), !current.isEmpty {
                current.append(character)
            } else {
                if !current.isEmpty { tokens.append(trimmedSeparators(current)) }
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(trimmedSeparators(current)) }
        return tokens.filter { !$0.isEmpty }
    }

    /// Every plausible value of `token` under TR and EN grouping rules.
    static func interpretations(of token: String) -> [Double] {
        var values: Set<Double> = []
        let dots = token.filter { $0 == "." }.count
        let commas = token.filter { $0 == "," }.count
        if dots == 0, commas == 0 {
            if let value = Double(token) { values.insert(value) }
            return Array(values)
        }
        // Turkish: dot groups, comma decimal.
        let turkish = token.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        if commas <= 1, let value = Double(turkish) { values.insert(value) }
        // English: comma groups, dot decimal.
        let english = token.replacingOccurrences(of: ",", with: "")
        if dots <= 1, let value = Double(english) { values.insert(value) }
        return Array(values)
    }

    static func matches(_ value: Double, _ allowed: Double) -> Bool {
        if abs(value - allowed) < 0.051 { return true }
        let magnitude = max(abs(allowed), 1)
        if abs(value - allowed) / magnitude <= 0.005 { return true }
        return abs(value - allowed.rounded()) < 0.001
    }

    private static func trimmedSeparators(_ token: String) -> String {
        var token = token
        while let last = token.last, last == "." || last == "," { token.removeLast() }
        return token
    }

    private static func containsMarkup(_ text: String) -> Bool {
        text.contains("http://") || text.contains("https://") || text.contains("<") || text.contains("```")
    }
}
