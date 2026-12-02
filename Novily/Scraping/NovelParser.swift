import Foundation
import SwiftSoup

enum NovelParser {
    static let chapterWord = "(chapter|chap\\b|episode|\\bch[-_ .]?\\d|فصل|حلقة)"
    // Volume links start with a volume word ("Volume 2", "المجلد 2", "الجزء 3").
    static let volumeStart = "^\\s*(ال)?(volume|vol\\b|book\\b|part\\b|arc\\b|مجلد|كتاب|جزء)"

    private struct Entry {
        let url: String
        let path: String
        let depth: Int
        let title: String
    }

    // MARK: - Public

    static func parse(html: String, url: URL) throws -> NovelInfo {
        let doc = try SwiftSoup.parse(html, url.absoluteString)
        let meta = metadata(doc, url)
        var chapters = chapterLinks(doc: doc, page: url, scope: normalizedPath(url.path))
        if chapters.isEmpty {
            chapters = clusterFallback(doc: doc, page: url)
        }
        return NovelInfo(sourceURL: url.absoluteString,
                         title: meta.title,
                         synopsis: meta.synopsis,
                         author: meta.author,
                         coverURL: meta.cover,
                         chapters: chapters)
    }

    /// Chapter links living under the given page's own path.
    static func chapters(html: String, url: URL) -> [ChapterLink] {
        guard let doc = try? SwiftSoup.parse(html, url.absoluteString) else { return [] }
        return chapterLinks(doc: doc, page: url, scope: normalizedPath(url.path))
    }

    /// Links to volume / book sub-pages that live under the given page's own path.
    static func volumes(html: String, url: URL) -> [ChapterLink] {
        guard let doc = try? SwiftSoup.parse(html, url.absoluteString) else { return [] }
        let all = entries(doc: doc, page: url, scope: normalizedPath(url.path))
        let groups = Dictionary(grouping: all, by: { $0.depth })
        var best: [Entry] = []
        for depth in groups.keys.sorted() {
            let group = groups[depth] ?? []
            let vols = group.filter { ParseHelpers.matches($0.title, volumeStart) }
            if vols.count >= 2,
               Double(vols.count) / Double(group.count) >= 0.6,
               vols.count > best.count {
                best = vols
            }
        }
        return orderLinks(best.map { ChapterLink(url: $0.url, title: $0.title) })
    }

    /// Sorts by chapter number when numbering is consistent; otherwise keeps page order
    /// (reversed when the page lists newest first).
    static func orderLinks(_ links: [ChapterLink]) -> [ChapterLink] {
        guard links.count > 1 else { return links }
        let numbers: [Int?] = links.map { ParseHelpers.chapterNumber(title: $0.title, url: $0.url) }

        if numbers.allSatisfy({ $0 != nil }) {
            let nums = numbers.map { $0! }
            if Set(nums).count * 100 >= nums.count * 95 {
                let order = nums.indices.sorted { nums[$0] != nums[$1] ? nums[$0] < nums[$1] : $0 < $1 }
                return order.map { links[$0] }
            }
        }

        var asc = 0
        var desc = 0
        for i in 1..<links.count {
            if let a = numbers[i - 1], let b = numbers[i] {
                if b > a { asc += 1 } else if b < a { desc += 1 }
            }
        }
        return desc > asc ? Array(links.reversed()) : links
    }

    static func normalizedPath(_ path: String) -> String {
        path.hasSuffix("/") ? path : path + "/"
    }

    // MARK: - Metadata

    private static func metadata(_ doc: Document, _ url: URL) -> (title: String, synopsis: String, author: String, cover: String) {
        var title = ParseHelpers.meta(doc, ["og:title", "twitter:title"])
        if title.isEmpty { title = ParseHelpers.text(doc, "h1") }
        if title.isEmpty { title = ParseHelpers.clean((try? doc.title()) ?? "") }
        title = ParseHelpers.stripSiteSuffix(title)
        if title.isEmpty { title = url.host ?? "Untitled" }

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

        var author = ParseHelpers.meta(doc, ["book:author", "author", "article:author"])
        if author.isEmpty { author = ParseHelpers.text(doc, ".author a, .author-content a, [itemprop=author]") }
        if author.hasPrefix("http") { author = "" }

        var cover = ParseHelpers.meta(doc, ["og:image", "twitter:image"])
        if cover.isEmpty {
            let coverSelectors = [".summary_image img", ".book-img img", ".novel-cover img", "[class*=cover] img", "img[itemprop=image]"]
            for selector in coverSelectors {
                if let img = try? doc.select(selector).first() {
                    let lazy = (try? img.attr("data-src")) ?? ""
                    let src = lazy.isEmpty ? ((try? img.attr("src")) ?? "") : lazy
                    if !src.isEmpty { cover = src; break }
                }
            }
        }
        cover = ParseHelpers.absolute(cover, base: url)
        return (title, synopsis, author, cover)
    }

    // MARK: - Chapter links

    private static func entries(doc: Document, page: URL, scope: String) -> [Entry] {
        guard let anchors = try? doc.select("a[href]").array() else { return [] }
        let host = page.host?.lowercased()
        let skipExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "css", "js", "xml", "pdf", "svg"]
        var seen = Set<String>()
        var out: [Entry] = []

        for a in anchors {
            guard let abs = try? a.absUrl("href"), !abs.isEmpty,
                  let u = URL(string: abs),
                  u.host?.lowercased() == host,
                  u.scheme?.hasPrefix("http") == true,
                  u.query == nil else { continue }
            let path = normalizedPath(u.path)
            guard path != scope, path.hasPrefix(scope) else { continue }
            if skipExtensions.contains(u.pathExtension.lowercased()) { continue }

            var comps = URLComponents(url: u, resolvingAgainstBaseURL: false)
            comps?.fragment = nil
            let key = comps?.url?.absoluteString ?? abs
            if !seen.insert(key).inserted { continue }

            let depth = path.split(separator: "/").count
            out.append(Entry(url: key, path: path, depth: depth, title: titleOf(a, url: key)))
        }
        return out
    }

    private static func titleOf(_ a: Element, url: String) -> String {
        var t = ParseHelpers.clean((try? a.text()) ?? "")
        if t.isEmpty { t = ParseHelpers.clean((try? a.attr("title")) ?? "") }
        if t.isEmpty, let last = URL(string: url)?.pathComponents.last(where: { $0 != "/" }) {
            t = (last.removingPercentEncoding ?? last).replacingOccurrences(of: "-", with: " ")
        }
        return t
    }

    private static func chapterLinks(doc: Document, page: URL, scope: String) -> [ChapterLink] {
        let all = entries(doc: doc, page: page, scope: scope)
        guard !all.isEmpty else { return [] }

        // Chapters share one URL depth; volume links, tags and pagination sit at other depths.
        let groups = Dictionary(grouping: all, by: { $0.depth })
        var best: [Entry] = []
        var bestScore = 0.0
        for depth in groups.keys.sorted() {
            let group = groups[depth] ?? []
            let chapterish = group.filter {
                ParseHelpers.matches($0.title, chapterWord) || ParseHelpers.matches($0.path, chapterWord)
            }.count
            let volumeish = group.filter { ParseHelpers.matches($0.title, volumeStart) }.count
            let chapterFraction = Double(chapterish) / Double(group.count)
            let volumeFraction = Double(volumeish) / Double(group.count)
            var score = Double(group.count) * (1 + 3 * chapterFraction)
            if volumeFraction > 0.6 { score *= 0.1 }
            if score > bestScore {
                bestScore = score
                best = group
            }
        }
        guard best.count >= 2 else { return [] }
        return orderLinks(best.map { ChapterLink(url: $0.url, title: $0.title) })
    }

    /// For sites whose chapters aren't under the novel's URL: the densest cluster of chapter-looking links.
    private static func clusterFallback(doc: Document, page: URL) -> [ChapterLink] {
        guard let anchors = try? doc.select("a[href]").array() else { return [] }
        let host = page.host?.lowercased()
        let strict = anchors.filter { a in
            guard let href = try? a.absUrl("href"), let u = URL(string: href),
                  u.host?.lowercased() == host, u.fragment == nil, u.query == nil else { return false }
            let text = (try? a.text()) ?? ""
            return ParseHelpers.matches(text, chapterWord) || ParseHelpers.matches(u.path, chapterWord)
        }
        guard strict.count >= 5 else { return [] }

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
        guard let bestGroup = groups.values.max(by: { $0.count < $1.count }) else { return [] }

        var seen = Set<String>()
        var links: [ChapterLink] = []
        for a in bestGroup {
            guard let href = try? a.absUrl("href"), seen.insert(href).inserted else { continue }
            links.append(ChapterLink(url: href, title: titleOf(a, url: href)))
        }
        return orderLinks(links)
    }
}
