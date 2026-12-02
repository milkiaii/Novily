import Foundation
import SwiftSoup

enum ChapterParser {
    private static let knownContentSelectors = [
        "#chr-content", "#chapter-content", ".chapter-content", ".reading-content",
        "#content-chapter", ".chapter-body", ".text-left", ".entry-content",
        ".post-content", ".single-content", "article"
    ]

    private static let noiseSelectors = [
        "script", "style", "noscript", "iframe", "ins", "form", "button", "nav", "aside",
        "select", "svg", ".adsbygoogle", "[class*=advert]", "[id*=advert]",
        "[class*=popup]", "[class*=sponsor]", "[class*=share]", "[class*=related]",
        "[class*=comment]", "[id*=comment]", "[class*=breadcrumb]", "[class*=social]",
        "[hidden]", "[aria-hidden=true]", "[data-nv-hidden]"
    ]

    private static let blockTags: Set<String> = [
        "p", "div", "br", "h1", "h2", "h3", "h4", "h5", "h6", "li",
        "blockquote", "section", "article", "tr", "hr"
    ]

    private static let hiddenStylePatterns = [
        "display\\s*:\\s*none",
        "visibility\\s*:\\s*hidden",
        "font-size\\s*:\\s*0(px|em|rem|pt|%)?\\s*(;|!|$)",
        "opacity\\s*:\\s*0(\\.0+)?\\s*(;|!|$)",
        "(left|top|text-indent)\\s*:\\s*-\\d{3,}"
    ]

    static func parse(html: String, url: URL) throws -> ChapterContent {
        let doc = try SwiftSoup.parse(html, url.absoluteString)
        let rule = SiteRules.rule(for: url)

        let next = findNext(doc, current: url)
        let title = chapterTitle(doc)
        let hiddenClasses = cssHiddenClasses(doc)

        guard let container = findContainer(doc, rule: rule) else {
            return ChapterContent(title: title, paragraphs: [], nextURL: next, sawWatermark: false)
        }

        // Strip junk and anything hidden from view, inside the content block only.
        let containerID = ObjectIdentifier(container)
        for selector in noiseSelectors + (rule?.removeSelectors ?? []) {
            guard let found = try? container.select(selector).array() else { continue }
            for el in found where ObjectIdentifier(el) != containerID {
                _ = try? el.remove()
            }
        }
        if let styled = try? container.select("[style]").array() {
            for el in styled where ObjectIdentifier(el) != containerID {
                if isHiddenStyle((try? el.attr("style")) ?? "") { _ = try? el.remove() }
            }
        }
        for cls in hiddenClasses {
            guard let found = try? container.select(".\(cls)").array() else { continue }
            for el in found where ObjectIdentifier(el) != containerID {
                _ = try? el.remove()
            }
        }

        var lines: [String] = []
        var current = ""
        collect(container, into: &lines, current: &current)
        flush(&lines, &current)

        var sawWatermark = false
        var paragraphs: [String] = []
        for line in lines {
            var text = line
            if TextCleaner.isWatermark(text) {
                sawWatermark = true
                text = TextCleaner.clean(text)
            }
            if !text.isEmpty && !isJunk(text) { paragraphs.append(text) }
        }
        return ChapterContent(title: title, paragraphs: paragraphs, nextURL: next, sawWatermark: sawWatermark)
    }

    // MARK: - Hidden content

    private static func isHiddenStyle(_ style: String) -> Bool {
        let lower = style.lowercased()
        return hiddenStylePatterns.contains { lower.range(of: $0, options: .regularExpression) != nil }
    }

    /// Class names that the page's own <style> blocks hide.
    private static func cssHiddenClasses(_ doc: Document) -> [String] {
        guard let styles = try? doc.select("style").array() else { return [] }
        var classes = Set<String>()
        for style in styles {
            let css = style.data()
            guard let regex = try? NSRegularExpression(pattern: "\\.([A-Za-z_][A-Za-z0-9_-]*)\\s*\\{([^}]*)\\}") else { continue }
            let range = NSRange(css.startIndex..., in: css)
            for match in regex.matches(in: css, range: range) {
                guard let nameRange = Range(match.range(at: 1), in: css),
                      let bodyRange = Range(match.range(at: 2), in: css) else { continue }
                if isHiddenStyle(String(css[bodyRange])) { classes.insert(String(css[nameRange])) }
            }
        }
        return Array(classes)
    }

    // MARK: - Container detection

    private static func findContainer(_ doc: Document, rule: SiteRule?) -> Element? {
        let selectors = (rule?.contentSelectors ?? []) + knownContentSelectors
        for selector in selectors {
            if let el = try? doc.select(selector).first(), textLength(el) >= 300 {
                return el
            }
        }

        // Fallback: the block with the most paragraph-like text.
        guard let candidates = try? doc.select("div, article, section, main, td").array() else { return nil }
        var best: Element?
        var bestScore = 0
        for el in candidates {
            let s = score(el)
            if s > bestScore {
                bestScore = s
                best = el
            }
        }
        return bestScore >= 300 ? best : nil
    }

    private static func textLength(_ el: Element) -> Int {
        ((try? el.text()) ?? "").count
    }

    /// Text directly inside paragraphs / loose text, minus link text.
    private static func score(_ el: Element) -> Int {
        var total = 0
        for node in el.getChildNodes() {
            if let t = node as? TextNode {
                total += t.getWholeText().trimmingCharacters(in: .whitespacesAndNewlines).count
            } else if let child = node as? Element {
                let tag = child.tagName().lowercased()
                if tag == "p" {
                    total += ((try? child.text()) ?? "").count
                } else if tag == "a" {
                    total -= 3 * (((try? child.text()) ?? "").count)
                }
            }
        }
        return total
    }

    // MARK: - Text extraction

    private static func collect(_ node: Node, into lines: inout [String], current: inout String) {
        if let t = node as? TextNode {
            current += t.getWholeText()
            return
        }
        guard let el = node as? Element else { return }
        let tag = el.tagName().lowercased()
        let isBlock = blockTags.contains(tag)
        if isBlock { flush(&lines, &current) }
        if tag != "br" {
            for child in el.getChildNodes() {
                collect(child, into: &lines, current: &current)
            }
        }
        if isBlock { flush(&lines, &current) }
    }

    private static func flush(_ lines: inout [String], _ current: inout String) {
        let cleaned = ParseHelpers.clean(current)
        if !cleaned.isEmpty { lines.append(cleaned) }
        current = ""
    }

    private static func isJunk(_ line: String) -> Bool {
        let pattern = "^(advertisement|advertisements|ads?|sponsored|إعلان|إعلانات|اعلان|اعلانات)$"
        return line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: - Title and next link

    private static func isPlaceholderTitle(_ t: String) -> Bool {
        ParseHelpers.matches(t, "(محمي|محتوى|protected|loading|جاري)")
    }

    private static func chapterTitle(_ doc: Document) -> String {
        for selector in [".chapter-title", "#chapter-heading", ".entry-title", "h1", "h2"] {
            let t = ParseHelpers.text(doc, selector)
            if !t.isEmpty && t.count < 200 && !isPlaceholderTitle(t) { return t }
        }
        let og = ParseHelpers.meta(doc, ["og:title"])
        if !og.isEmpty && !isPlaceholderTitle(og) { return ParseHelpers.stripSiteSuffix(og) }
        return ParseHelpers.stripSiteSuffix(ParseHelpers.clean((try? doc.title()) ?? ""))
    }

    private static func findNext(_ doc: Document, current: URL) -> String? {
        func usable(_ href: String) -> String? {
            guard !href.isEmpty, !href.hasPrefix("javascript"), !href.hasSuffix("#"),
                  href != current.absoluteString else { return nil }
            return href
        }

        if let a = try? doc.select("a[rel=next]").first(),
           let href = try? a.absUrl("href"), let ok = usable(href) { return ok }
        if let l = try? doc.select("link[rel=next]").first(),
           let href = try? l.absUrl("href"), let ok = usable(href) { return ok }

        let anchors = (try? doc.select("a[href]").array()) ?? []
        for a in anchors {
            let text = ((try? a.text()) ?? "").lowercased()
            let cls = ((try? a.className()) ?? "").lowercased()
            let looksNext = text.contains("next") || text.contains("التالي") || text.contains("التالى")
                || cls.contains("next") || text == "›" || text == "»"
            if looksNext, let href = try? a.absUrl("href"), let ok = usable(href) { return ok }
        }
        return nil
    }
}
