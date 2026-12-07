import Foundation

/// Removes junk that some sites put inside chapters: hidden anti-scraping paragraphs
/// ("this app steals from our site" notices, random tokens) and app-store promo lines.
enum TextCleaner {
    // Matched against normalized text (no stretching, vowel marks, or hamza variants).
    private static let watermarkPhrases = [
        "فضاء الروايات", "يسرق من موقع", "هذا التطبيق يسرق", "انطوت الصفحة على اثرها"
    ]
    private static let promoPattern =
        "((غوغل|جوجل|google)\\s*(بلاي|play))|حمله من هنا|حمل التطبيق|روايات من تطبيق واحد"

    // A 8-16 character hex token mixing digits and letters, like "39bd2b4b4c".
    private static let tokenPattern =
        "(?<![0-9A-Za-z])(?=[0-9a-f]*[0-9])(?=[0-9a-f]*[a-f])[0-9a-f]{8,16}(?![0-9A-Za-z])"

    /// Arabic text without stretching (tatweel) and vowel marks, with أ إ آ unified to ا.
    private static func normalize(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in s.unicodeScalars {
            let v = scalar.value
            if v == 0x0640 || v == 0x0670 || (0x064B...0x065F).contains(v) { continue }
            if v == 0x0623 || v == 0x0625 || v == 0x0622 {
                out.append(Unicode.Scalar(UInt32(0x0627))!)
                continue
            }
            out.append(scalar)
        }
        return String(out)
    }

    static func isWatermark(_ s: String) -> Bool {
        var tatweel = 0
        for scalar in s.unicodeScalars where scalar.value == 0x0640 {
            tatweel += 1
            if tatweel >= 3 { return true }
        }
        let n = normalize(s)
        if watermarkPhrases.contains(where: { n.contains($0) }) { return true }
        return n.range(of: tokenPattern, options: .regularExpression) != nil
    }

    static func isPromo(_ s: String) -> Bool {
        normalize(s).range(of: promoPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Returns the paragraph without injected text, or "" when nothing worth keeping is left.
    static func clean(_ text: String) -> String {
        if isPromo(text) { return "" }
        guard isWatermark(text) else { return text }

        var kept: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { sentence, _, _, _ in
            if let sentence, !isWatermark(sentence) {
                kept.append(sentence.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        let remainder = kept.filter { !$0.isEmpty }

        // A short sentence left over is the lead-in of the injected paragraph ("انطوت الصفحة على أثرها.").
        if remainder.count <= 1 && remainder.joined().count < 70 { return "" }
        return remainder.joined(separator: " ")
    }
}
