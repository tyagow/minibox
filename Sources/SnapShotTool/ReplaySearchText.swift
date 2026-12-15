import Foundation

/// Text helpers of the Replay search: folding, words with their places, and the mask for secrets.
enum ReplaySearchText {
    private static let posix = Locale(identifier: "en_US_POSIX")

    /// Lowercase, without accents or width variants, so "Orçamento", "orcamento" and "ORÇAMENTO" are one word.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: posix)
    }

    /// The words of a text, folded, with the character range of each one in the original text.
    static func words(_ text: String) -> [(word: String, range: Range<Int>)] {
        var result: [(String, Range<Int>)] = []
        var current = ""
        var start = 0
        var index = 0
        for character in text {
            if character.isLetter || character.isNumber {
                if current.isEmpty { start = index }
                current.append(character)
            } else if !current.isEmpty {
                result.append((fold(current), start..<index))
                current = ""
            }
            index += 1
        }
        if !current.isEmpty { result.append((fold(current), start..<index)) }
        return result
    }

    /// Folded words only.
    static func tokens(_ text: String) -> [String] { words(text).map(\.word) }

    // MARK: Prices

    /// A pattern that fails to compile matches nothing; the search keeps working without it.
    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    private static let price = regex(
        #"(R\$|US\$|U\$|\$|€|£|¥)\s?\d|\d[\d.,]*\s?(R\$|reais|BRL|USD|EUR|dólares|dolares|€)|\b\d{1,3}([.,]\d{3})*[.,]\d{2}\b"#, [.caseInsensitive])

    /// True when the line shows an amount of money, like "R$ 1.299,90", "$49.99" or "120 USD".
    static func hasPrice(_ text: String) -> Bool {
        price?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    // MARK: Secrets

    static let mask = "••••"

    private static let secretPatterns: [NSRegularExpression] = [
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
        #"\bsk-(?:proj-|ant-)?[A-Za-z0-9_\-]{16,}"#,
        #"\b(?:ghp|gho|ghs|ghu|ghr)_[A-Za-z0-9]{20,}"#,
        #"\bgithub_pat_[A-Za-z0-9_]{20,}"#,
        #"\bxox[abposr]-[A-Za-z0-9\-]{10,}"#,
        #"\bAKIA[0-9A-Z]{16}\b"#,
        #"\bAIza[0-9A-Za-z_\-]{30,}"#,
        #"\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#,
        #"(?i)\bbearer\s+[A-Za-z0-9._\-~+/]{12,}=*"#
    ].compactMap { regex($0) }

    /// "senha: abc123", "password = hunter2", "API_KEY=…", "token: …": the label stays, the value goes.
    private static let labelled = regex(
        #"(?i)\b(senha|password|passwd|passcode|pwd|pin|token|secret|segredo|api[_\s-]?key|chave(?:\s+de\s+api)?|access[_\s-]?key|client[_\s-]?secret|private[_\s-]?key)(\s*[:=]\s*|\s+)(\S+)"#)

    /// Dots of a password field, typed or shown as a mask.
    private static let dots = regex(#"[•●∙·*]{4,}"#)

    /// Card numbers: 13 to 19 digits, maybe split by spaces or dashes.
    private static let cardLike = regex(#"\b\d(?:[ -]?\d){12,18}\b"#)

    /// Returns the line with every secret replaced by dots, or nil when nothing worth keeping is left.
    static func redact(_ line: String) -> String? {
        var text = line
        func replace(_ regex: NSRegularExpression?, group: Int = 0, when keep: (String) -> Bool = { _ in true }) {
            guard let regex else { return }
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed()
            for match in matches {
                let range = match.range(at: group)
                guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { continue }
                if keep(String(text[swiftRange])) { text.replaceSubrange(swiftRange, with: mask) }
            }
        }
        for pattern in secretPatterns { replace(pattern) }
        replace(labelled, group: 3) { value in value != mask && value.count >= 3 }
        replace(cardLike) { luhn($0) }
        replace(dots)
        // A word that looks generated: long, no spaces, letters and digits mixed. API keys and session tokens look like this.
        text = text.split(separator: " ", omittingEmptySubsequences: false).map { part -> String in
            looksLikeToken(part) ? mask : String(part)
        }.joined(separator: " ")
        let remaining = text.replacingOccurrences(of: mask, with: "").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return remaining.isEmpty ? nil : text
    }

    static func looksLikeToken(_ word: Substring) -> Bool {
        let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`(),;[]{}<>"))
        guard trimmed.count >= 24, !trimmed.contains("/"), !trimmed.contains("."), !trimmed.contains("@") else { return false }
        var letters = 0, digits = 0, upper = 0, lower = 0
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.decimalDigits.contains(scalar) { digits += 1 }
            else if CharacterSet.letters.contains(scalar) {
                letters += 1
                if CharacterSet.uppercaseLetters.contains(scalar) { upper += 1 } else { lower += 1 }
            } else if scalar != "_" && scalar != "-" && scalar != "=" && scalar != "+" { return false }
        }
        // Words of a sentence glued together have no digits; identifiers like "ReplaySearchLibraryTests" no digits either.
        return digits >= 3 && letters >= 6 && (upper > 0 && lower > 0 || digits >= 6)
    }

    private static func luhn(_ text: String) -> Bool {
        let digits = text.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count) else { return false }
        var sum = 0
        for (offset, digit) in digits.reversed().enumerated() {
            if offset % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    // MARK: Edit distance

    /// Levenshtein distance, giving up past `limit`. Used for typos: "orcamneto" is 2 away from "orcamento".
    static func distance(_ a: [UInt8], _ b: [UInt8], limit: Int) -> Int {
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        var before = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var rowMin = current[0]
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var value = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                // A swap of two letters ("termnial") counts as one typo.
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { value = min(value, before[j - 2] + 1) }
                current[j] = value
                rowMin = min(rowMin, value)
            }
            if rowMin > limit { return limit + 1 }
            swap(&before, &previous)
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
