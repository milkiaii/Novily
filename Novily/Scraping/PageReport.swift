import Foundation
import SwiftSoup

/// A compact description of a page's structure, for debugging a site that doesn't parse well.
enum PageReport {
    static func make(page: LoadedPage) -> String {
        let url = page.url
        var out: [String] = []
        out.append("URL: \(url.absoluteString)")
        out.append("HTML: \(page.html.count) chars, rendered in browser view: \(page.usedWebView)")

        guard let doc = try? SwiftSoup.parse(page.html, url.absoluteString) else {
            return out.joined(separator: "\n")
        }
        out.append("Title: \((try? doc.title()) ?? "")")

        // Links on this site, grouped by how deep their path is.
        let host = url.host?.lowercased()
        let anchors = (try? doc.select("a[href]").array()) ?? []
        var byDepth: [Int: [String]] = [:]
        for a in anchors {
            guard let abs = try? a.absUrl("href"), let u = URL(string: abs),
                  u.host?.lowercased() == host, u.path != "/" else { continue }
            let text = String(ParseHelpers.clean((try? a.text()) ?? "").prefix(40))
            let depth = u.path.split(separator: "/").count
            byDepth[depth, default: []].append("\(text) | \(u.path.prefix(90))\(u.query == nil ? "" : "?" + (u.query ?? ""))")
        }
        out.append("")
        out.append("LINKS BY PATH DEPTH")
        for depth in byDepth.keys.sorted() {
            let items = byDepth[depth] ?? []
            out.append("depth \(depth): \(items.count) links")
            for sample in (items.prefix(2) + items.suffix(2)) { out.append("  \(sample)") }
        }

        let pages = NovelParser.paginationLinks(html: page.html, url: url)
        out.append("")
        out.append("PAGINATION LINKS: \(pages.count)")
        for p in pages.prefix(5) { out.append("  \(p.absoluteString.prefix(120))") }

        let lists = NovelParser.listPages(html: page.html, url: url)
        out.append("ALL-CHAPTERS LINKS: \(lists.count)")
        for l in lists { out.append("  \(l.absoluteString.prefix(120))") }

        let volumes = NovelParser.volumes(html: page.html, url: url)
        out.append("VOLUME LINKS: \(volumes.count)")
        for v in volumes.prefix(3) { out.append("  \(v.title.prefix(40)) | \(v.url.prefix(100))") }

        // Containers whose names suggest a chapter list.
        out.append("")
        out.append("LIST-LIKE CONTAINERS")
        var shown = 0
        if let elements = try? doc.select("[class],[id]").array() {
            for el in elements where shown < 12 {
                let name = ((try? el.className()) ?? "") + " " + el.id()
                guard ParseHelpers.matches(name, "(chapter|volume|list|tab|accordion|pagin|load|more)") else { continue }
                let links = (try? el.select("a[href]").size()) ?? 0
                guard links >= 3 else { continue }
                out.append("  <\(el.tagName()) id=\(el.id()) class=\(name.prefix(60))> links=\(links)")
                shown += 1
            }
        }

        // Scripts that load data (AJAX endpoints and similar).
        out.append("")
        out.append("DATA-LOADING SCRIPTS")
        var scriptsShown = 0
        if let scripts = try? doc.select("script").array() {
            for s in scripts where scriptsShown < 6 {
                let code = s.data()
                guard let r = code.range(of: "(ajax|chapters|nonce|fetch\\(|/api/)", options: [.regularExpression, .caseInsensitive]) else { continue }
                let start = code.index(r.lowerBound, offsetBy: -60, limitedBy: code.startIndex) ?? code.startIndex
                let end = code.index(r.upperBound, offsetBy: 100, limitedBy: code.endIndex) ?? code.endIndex
                out.append("  " + ParseHelpers.clean(String(code[start..<end])))
                scriptsShown += 1
            }
        }

        // The first volume-like section's markup (header and buttons), with the long chapter list cut out.
        out.append("")
        out.append("FIRST VOLUME SECTION")
        if let section = try? doc.select("section[class*=volume], div[class*=volume__], [class*=volume-]").first(),
           var markup = try? section.outerHtml() {
            markup = markup.replacingOccurrences(of: "<li[\\s\\S]*?</li>", with: "", options: .regularExpression)
            out.append(ParseHelpers.clean(String(markup.prefix(2500))).prefix(1200).description)
        }

        // Names of AJAX actions the page's scripts and buttons use.
        var actions = Set<String>()
        if let scripts = try? doc.select("script").array() {
            for s in scripts {
                let code = s.data()
                var searchStart = code.startIndex
                while let r = code.range(of: "action['\"]?\\s*[:=]\\s*['\"][A-Za-z0-9_\\-]+['\"]",
                                         options: .regularExpression,
                                         range: searchStart..<code.endIndex) {
                    actions.insert(String(code[r]))
                    searchStart = r.upperBound
                    if actions.count > 12 { break }
                }
            }
        }
        if let tagged = try? doc.select("[data-action]").array() {
            for el in tagged.prefix(8) { actions.insert("data-action=" + ((try? el.attr("data-action")) ?? "")) }
        }
        out.append("")
        out.append("AJAX ACTIONS: " + actions.sorted().joined(separator: " ; "))

        // As a chapter page.
        out.append("")
        let tatweel = page.html.unicodeScalars.filter { $0.value == 0x0640 }.count
        out.append("STRETCHED LETTERS (tatweel) IN PAGE: \(tatweel)")
        if let content = try? ChapterParser.parse(html: page.html, url: url) {
            out.append("AS CHAPTER: \(content.paragraphs.count) paragraphs, \(content.charCount) chars, watermark removed: \(content.sawWatermark)")
            out.append("title: \(content.title)")
            for line in content.paragraphs.prefix(3) { out.append("  \(line.prefix(100))") }
        }

        return String(out.joined(separator: "\n").prefix(8000))
    }
}
