import Foundation

enum JapaneseRomajiConverter {
    /// Converts Japanese text (Kanji, Hiragana, Katakana) to readable Latin Romaji offline
    /// using CoreFoundation's `CFStringTokenizer` with `ja-JP` locale.
    static func toRomaji(_ japanese: String) -> String {
        let trimmed = japanese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let cfText = trimmed as CFString
        let fullRange = CFRangeMake(0, CFStringGetLength(cfText))
        let locale = Locale(identifier: "ja-JP") as CFLocale

        let options = kCFStringTokenizerUnitWord | kCFStringTokenizerAttributeLatinTranscription
        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfText,
            fullRange,
            options,
            locale
        ) else {
            return fallbackTransform(trimmed)
        }

        var tokens: [String] = []
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)

        while tokenType != [] {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer,
                kCFStringTokenizerAttributeLatinTranscription
            ) as? String, !latin.isEmpty {
                let normalized = latin
                    .applyingTransform(.stripDiacritics, reverse: false)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? latin
                if !normalized.isEmpty {
                    tokens.append(normalized)
                }
            } else if tokenRange.location != kCFNotFound, tokenRange.length > 0,
                      let sub = CFStringCreateWithSubstring(kCFAllocatorDefault, cfText, tokenRange) as String? {
                let piece = sub.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    if isJapanesePunctuation(piece) {
                        tokens.append(mapPunctuation(piece))
                    } else {
                        tokens.append(fallbackTransform(piece))
                    }
                }
            }
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }

        let joined = tokens.joined(separator: " ")
        return joined
            .replacingOccurrences(of: " ,", with: ",")
            .replacingOccurrences(of: " .", with: ".")
            .replacingOccurrences(of: " ?", with: "?")
            .replacingOccurrences(of: " !", with: "!")
    }

    private static func fallbackTransform(_ text: String) -> String {
        let mutable = NSMutableString(string: text)
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        return (mutable as String).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isJapanesePunctuation(_ token: String) -> Bool {
        return ["、", "。", "！", "？", "…", "「", "」", "・"].contains(token)
    }

    private static func mapPunctuation(_ token: String) -> String {
        switch token {
        case "、": return ","
        case "。": return "."
        case "！": return "!"
        case "？": return "?"
        case "…": return "..."
        default: return token
        }
    }
}
