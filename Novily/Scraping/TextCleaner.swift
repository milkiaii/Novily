import Foundation

/// Removes anti-scraping text that some sites hide inside chapters (invisible in a browser,
/// but present in the page source): "this app steals from our site" notices, random tokens, etc.
enum TextCleaner {
    private static let phrases = ["فضاء الروايات", "يسرق من موقع", "هذا التطبيق يسرق"]

    // A 8-16 character hex token mixing digits and letters, like "39bd2b4b4c".
    private static let tokenPattern =
        "(?<![0-9A-Za-z])(?=[0-9a-f]*[0-9])(?=[0-9a-f]*[a-f])[0-9a-f]{8,16}(?![0-9A-Za-z])"

    /// Arabic text without stretching (tatweel) and vowel marks, for matching.
    private static func normalize(_ s: String) -> String {
        let kept = s.unicodeScalars.filter { scalar in
            let v = scalar.value
            return v != 0x0640 && v != 0x0670 && !(0x064B...0x065F).contains(v)
        }
        return String(String.UnicodeScalarView(kept))
    }

    static func isWatermark(_ s: String) -> Bool {
        var tatweel = 0
        for scalar in s.unicodeScalars where scalar.value == 0x0640 {
            tatweel += 1
            if tatweel >= 3 { return true }
        }
        let n = normalize(s)
        if phrases.contains(where: { n.contains($0) }) { return true }
        return n.range(of: tokenPattern, options: .regularExpression) != nil
    }

    /// Drops watermark sentences from a paragraph, keeping the real text around them.
    static func clean(_ text: String) -> String {
        guard isWatermark(text) else { return text }
        var kept: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { sentence, _, _, _ in
            if let sentence, !isWatermark(sentence) {
                kept.append(sentence.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return kept.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
