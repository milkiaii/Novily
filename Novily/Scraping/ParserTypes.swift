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
    /// True when anti-scraping text was found (and removed) in the chapter.
    var sawWatermark: Bool = false

    var charCount: Int { paragraphs.reduce(0) { $0 + $1.count } }
}

enum ParseHelpers {
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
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

    /// Converts Arabic-Indic and Persian digits to ASCII digits.
    static func normalizeDigits(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x0660...0x0669: out.append(UnicodeScalar(scalar.value - 0x0660 + 0x30)!)
            case 0x06F0...0x06F9: out.append(UnicodeScalar(scalar.value - 0x06F0 + 0x30)!)
            default: out.append(scalar)
            }
        }
        return String(out)
    }

    /// First number in a string, understanding Arabic-Indic and Persian digits.
    static func firstNumber(in s: String) -> Int? {
        let n = normalizeDigits(s)
        guard let range = n.range(of: "\\d+", options: .regularExpression) else { return nil }
        return Int(n[range])
    }

    /// The chapter number: the digits after a chapter keyword in the title, else the
    /// last number in the link's final path component, else the first number in the title.
    static func chapterNumber(title: String, url: String) -> Int? {
        let t = normalizeDigits(title)
        let keyword = "(?:\\bchapter|\\bchap|\\bch|\\bepisode|\\bep|فصل|حلقة)\\.?\\s*[:#\\-]?\\s*\\d+"
        if let r = t.range(of: keyword, options: [.regularExpression, .caseInsensitive]),
           let n = firstNumber(in: String(t[r])) {
            return n
        }
        if let u = URL(string: url),
           let last = u.pathComponents.last(where: { $0 != "/" }) {
            let decoded = normalizeDigits(last.removingPercentEncoding ?? last)
            if let r = decoded.range(of: "\\d+(?!.*\\d)", options: .regularExpression),
               let n = Int(decoded[r]) {
                return n
            }
        }
        return firstNumber(in: t)
    }
}
