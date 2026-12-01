import Foundation
import SwiftSoup

enum NovelParser {
    private static let strictPattern = "(chapter|chap\\b|episode|ch[-_ ]?\\d|فصل|الفصل|حلقة|الحلقة|الفصول)"

    static func parse(html: String, url: URL) throws -> NovelInfo {
        let doc = try SwiftSoup.parse(html, url.absoluteString)
        let rule = SiteRules.rule(for: url)

        // Title
        var title = ParseHelpers.meta(doc, ["og:title", "twitter:title"])
        if title.isEmpty { title = ParseHelpers.text(doc, "h1") }
        if title.isEmpty { title = ParseHelpers.clean((try? doc.title()) ?? "") }
        title = ParseHelpers.stripSiteSuffix(title)
        if title.isEmpty { title = url.host ?? "Untitled" }

        // Synopsis: take the longest of meta description and common in-page blocks.
        var synopsis = ParseHelpers.meta(doc, ["og:description", "description", "twitter:description"])
        let synopsisSelectors = [
            ".summary__content", ".description-summary", ".novel-summary", ".synopsis",
            "#synopsis", ".description", ".summary", "[itemprop=description]"
        ]
        for selector in synopsisSelectors {
            let candidate = ParseHelpers.text(doc, selector)
            if candidate.count > synopsis.count { synopsis = candidate }
        }
        if synopsis.count > 2000 { synopsis = String(synopsis.prefix(2000)) }

        // Author
        var author = ParseHelpers.meta(doc, ["book:author", "author", "article:author"])
        if author.isEmpty { author = ParseHelpers.text(doc, ".author a, .author-content a, [itemprop=author]") }
        if author.hasPrefix("http") { author = "" }

        // Cover
        var cover = ParseHelpers.meta(doc, ["og:image", "twitter:image"])
        if cover.isEmpty {
            let coverSelectors = [".summary_image img", ".book-img img", ".novel-cover img", "[class*=cover] img", "img[itemprop=image]"]
            for selector in coverSelectors {
                if let img = try? doc.select(selector).first() {
                    let src = ((try? img.attr("data-src")) ?? "").isEmpty
                        ? ((try? img.attr("src")) ?? "")
                        : ((try? img.attr("data-src")) ?? "")
                    if !src.isEmpty { cover = src; break }
                }
            }
        }
        cover = ParseHelpers.absolute(cover, base: url)

        let chapters = findChapters(doc: doc, novelURL: url, rule: rule)

        return NovelInfo(sourceURL: url.absoluteString,
                         title: title,
                         synopsis: synopsis,
                         author: author,
                         coverURL: cover,
                         chapters: chapters)
    }

    // MARK: - Chapter list

    private static func findChapters(doc: Document, novelURL: URL, rule: SiteRule?) -> [ChapterLink] {
        var anchors: [Element] = []
        if let selector = rule?.chapterListSelector, let found = try? doc.select(selector).array(), found.count >= 2 {
            anchors = found
        } else {
            anchors = (try? doc.select("a[href]").array()) ?? []
        }

        // Strategy 1: links living under the novel's own URL (very common layout).
        let novelPath = normalizedPath(novelURL.path)
        let host = novelURL.host?.lowercased()
        var underNovel: [Element] = []
        for a in anchors {
            guard let href = try? a.absUrl("href"), let u = URL(string: href),
                  u.host?.lowercased() == host, !href.contains("#") else { continue }
            let path = normalizedPath(u.path)
            guard path != novelPath, path.hasPrefix(novelPath) else { continue }
            underNovel.append(a)
        }
        if underNovel.count >= 2 {
            return toLinks(underNovel, base: novelURL)
        }

        // Strategy 2: the densest cluster of chapter-looking links.
        let strict = anchors.filter { a in
            let href = ((try? a.absUrl("href")) ?? "").lowercased()
            let text = ((try? a.text()) ?? "").lowercased()
            return !href.contains("#")
                && (text.range(of: strictPattern, options: .regularExpression) != nil
                    || href.range(of: strictPattern, options: .regularExpression) != nil)
        }
        guard strict.count >= 2 else { return toLinks(strict, base: novelURL) }

        var counts: [ObjectIdentifier: Int] = [:]
        for a in strict {
            var current = a.parent()
            var depth = 0
            while let p = current, depth < 6 {
                counts[ObjectIdentifier(p), default: 0] += 1
                current = p.parent()
                depth += 1
            }
        }
        var groups: [ObjectIdentifier: [Element]] = [:]
        for a in strict {
            var current = a.parent()
            var depth = 0
            while let p = current, depth < 6 {
                if (counts[ObjectIdentifier(p)] ?? 0) >= 5 {
                    groups[ObjectIdentifier(p), default: []].append(a)
                    break
                }
                current = p.parent()
                depth += 1
            }
        }
        if let best = groups.values.max(by: { $0.count < $1.count }) {
            return toLinks(best, base: novelURL)
        }
        return toLinks(strict, base: novelURL)
    }

    private static func normalizedPath(_ path: String) -> String {
        path.hasSuffix("/") ? path : path + "/"
    }

    private static func toLinks(_ anchors: [Element], base: URL) -> [ChapterLink] {
        var seen = Set<String>()
        var links: [ChapterLink] = []
        for a in anchors {
            guard let href = try? a.absUrl("href"), !href.isEmpty else { continue }
            if seen.contains(href) { continue }
            seen.insert(href)

            var title = ParseHelpers.clean((try? a.text()) ?? "")
            if title.isEmpty { title = ParseHelpers.clean((try? a.attr("title")) ?? "") }
            if title.isEmpty, let last = URL(string: href)?.pathComponents.last(where: { $0 != "/" }) {
                title = (last.removingPercentEncoding ?? last).replacingOccurrences(of: "-", with: " ")
            }
            links.append(ChapterLink(url: href, title: title))
        }

        // Many sites list newest first; we always want oldest first.
        if links.count > 1,
           let first = ParseHelpers.firstNumber(in: links.first!.title),
           let last = ParseHelpers.firstNumber(in: links.last!.title),
           first > last {
            links.reverse()
        }
        return links
    }
}
