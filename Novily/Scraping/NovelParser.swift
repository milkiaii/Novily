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
        // Drop "#novel-chapters" style fragments so the same novel always has the same address.
        var source = URLComponents(url: url, resolvingAgainstBaseURL: false)
        source?.fragment = nil
        return NovelInfo(sourceURL: source?.url?.absoluteString ?? url.absoluteString,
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

    // MARK: - Chapter URL pattern, list pages, pagination

    /// The shared URL shape of a novel's chapters: a path prefix and a path depth.
    struct ChapterPattern {
        let prefix: String
        let depth: Int
    }

    /// Works out the URL shape shared by a set of chapter links.
    static func pattern(of links: [ChapterLink]) -> ChapterPattern? {
        let segments: [[String]] = links.compactMap { URL(string: $0.url) }
            .map { normalizedPath($0.path).split(separator: "/").map(String.init) }
        guard segments.count >= 2 else { return nil }
        let depthCounts = Dictionary(grouping: segments, by: { $0.count }).mapValues { $0.count }
        guard let depth = depthCounts.max(by: { $0.value < $1.value })?.key, depth >= 1 else { return nil }

        let same = segments.filter { $0.count == depth }
        var common = same[0]
        for s in same.dropFirst() {
            var i = 0
            while i < common.count && i < s.count && common[i] == s[i] { i += 1 }
            common = Array(common.prefix(i))
        }
        // The shared part must stop before each chapter's own slug.
        let keep = min(common.count, depth - 1)
        let prefix = keep == 0 ? "/" : "/" + common.prefix(keep).joined(separator: "/") + "/"
        return ChapterPattern(prefix: prefix, depth: depth)
    }

    /// Chapter links on a page that match a known chapter URL shape (wherever the page lives).
    static func chapters(html: String, url: URL, pattern: ChapterPattern) -> [ChapterLink] {
        guard let doc = try? SwiftSoup.parse(html, url.absoluteString) else { return [] }
        let list = entries(doc: doc, page: url, scope: pattern.prefix).filter { $0.depth == pattern.depth }
        return orderLinks(list.map { ChapterLink(url: $0.url, title: $0.title) })
    }

    /// Links such as "All chapters" / "جميع الفصول" that lead to the full list.
    static func listPages(html: String, url: URL) -> [URL] {
        guard let doc = try? SwiftSoup.parse(html, url.absoluteString),
              let anchors = try? doc.select("a[href]").array() else { return [] }
        let words = "(all chapters|chapter list|chapters list|view all|see all|جميع الفصول|كل الفصول|قائمة الفصول|عرض الكل|عرض جميع|فهرس)"
        var out: [URL] = []
        for a in anchors {
            guard let abs = try? a.absUrl("href"), let u = URL(string: abs),
                  u.host?.lowercased() == url.host?.lowercased(), u.fragment == nil else { continue }
            let text = (try? a.text()) ?? ""
            guard text.count < 40, ParseHelpers.matches(text, words),
                  u.path != url.path || u.query != nil, !out.contains(u) else { continue }
            out.append(u)
        }
        return Array(out.prefix(3))
    }

    /// "Next page" style links of a paginated list.
    static func paginationLinks(html: String, url: URL) -> [URL] {
        guard let doc = try? SwiftSoup.parse(html, url.absoluteString),
              let anchors = try? doc.select("a[href]").array() else { return [] }
        var out: [URL] = []
        for a in anchors {
            guard let abs = try? a.absUrl("href"), let u = URL(string: abs),
                  u.host?.lowercased() == url.host?.lowercased() else { continue }
            let rel = ((try? a.attr("rel")) ?? "").lowercased()
            let isPage = rel.contains("next")
                || ParseHelpers.matches(u.absoluteString, "[?&](page|paged|pg|p)=\\d+")
                || ParseHelpers.matches(u.path, "/page/\\d+/?$")
            guard isPage else { continue }
            var comps = URLComponents(url: u, resolvingAgainstBaseURL: false)
            comps?.fragment = nil
            guard let clean = comps?.url, clean != url, !out.contains(clean) else { continue }
            out.append(clean)
        }
        return out
    }

    /// Links inside breadcrumb navigation (usually the novel page is one of them).
    static func breadcrumbs(html: String, url: URL) -> [URL] {
        guard let doc = try? SwiftSoup.parse(html, url.absoluteString),
              let anchors = try? doc.select("[class*=breadcrumb] a[href], nav[aria-label*=readcrumb] a[href], [itemtype*=BreadcrumbList] a[href]").array() else { return [] }
        var out: [URL] = []
        for a in anchors {
            guard let abs = try? a.absUrl("href"), let u = URL(string: abs),
                  u.host?.lowercased() == url.host?.lowercased(),
                  u.path != "/", !u.path.isEmpty, u.path != url.path, !out.contains(u) else { continue }
            out.append(u)
        }
        return out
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
        var indexByKey: [String: Int] = [:]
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
            let title = titleOf(a, url: key)

            // The same chapter is often linked twice ("Continue reading", "Latest chapters", the list):
            // keep the entry with the cleanest chapter title.
            if let existing = indexByKey[key] {
                if titleScore(title) > titleScore(out[existing].title) {
                    out[existing] = Entry(url: key, path: path, depth: out[existing].depth, title: title)
                }
                continue
            }
            indexByKey[key] = out.count
            let depth = path.split(separator: "/").count
            out.append(Entry(url: key, path: path, depth: depth, title: title))
        }
        return out
    }

    private static func titleScore(_ t: String) -> Int {
        var score = 0
        if ParseHelpers.matches(t, chapterWord) { score += 2 }
        if ParseHelpers.matches(t, "(أكمل|تابع|continue|resume|read now|start reading)") { score -= 4 }
        if t.count > 100 { score -= 1 }
        return score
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
