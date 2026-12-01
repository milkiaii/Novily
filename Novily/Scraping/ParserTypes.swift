import Foundation
import SwiftSoup

struct ChapterLink: Hashable {
    let url: String
    let title: String
}

struct NovelInfo {
    var sourceURL: String
    var title: String
    var synopsis: String
    var author: String
    var coverURL: String
    var chapters: [ChapterLink]
}

struct ChapterContent {
    var title: String
    var paragraphs: [String]
    var nextURL: String?

    var charCount: Int { paragraphs.reduce(0) { $0 + $1.count } }
}

enum ParseHelpers {
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Reads a <meta> tag by property or name.
    static func meta(_ doc: Document, _ keys: [String]) -> String {
        for key in keys {
            for selector in ["meta[property=\(key)]", "meta[name=\(key)]"] {
                if let el = try? doc.select(selector).first(),
                   let value = try? el.attr("content") {
                    let cleaned = clean(value)
                    if !cleaned.isEmpty { return cleaned }
                }
            }
        }
        return ""
    }

    static func text(_ doc: Document, _ selector: String) -> String {
        guard let el = try? doc.select(selector).first(), let t = try? el.text() else { return "" }
        return clean(t)
    }

    static func absolute(_ href: String, base: URL) -> String {
        if href.isEmpty { return "" }
        return URL(string: href, relativeTo: base)?.absoluteURL.absoluteString ?? ""
    }

    /// Drops trailing " | Site Name" / " - Site Name" suffixes from page titles.
    static func stripSiteSuffix(_ title: String) -> String {
        for separator in [" | ", " – ", " — ", " - "] {
            if let range = title.range(of: separator) {
                let head = String(title[title.startIndex..<range.lowerBound])
                if head.count >= 3 { return clean(head) }
            }
        }
        return clean(title)
    }

    /// First number in a string, understanding Arabic-Indic and Persian digits.
    static func firstNumber(in s: String) -> Int? {
        var normalized = ""
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x0660...0x0669: normalized.append(Character(UnicodeScalar(scalar.value - 0x0660 + 0x30)!))
            case 0x06F0...0x06F9: normalized.append(Character(UnicodeScalar(scalar.value - 0x06F0 + 0x30)!))
            default: normalized.unicodeScalars.append(scalar)
            }
        }
        guard let range = normalized.range(of: "\\d+", options: .regularExpression) else { return nil }
        return Int(normalized[range])
    }
}
