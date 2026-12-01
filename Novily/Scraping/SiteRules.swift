import Foundation

/// Optional per-site overrides. The generic extractor is tried for every site;
/// a rule only gives it a head start (a known content selector, extra junk to strip).
/// To support a stubborn site, add a rule here.
struct SiteRule {
    var hosts: [String]
    /// CSS selectors tried, in order, for the chapter body.
    var contentSelectors: [String] = []
    /// Restricts chapter-list discovery to links matching this selector.
    var chapterListSelector: String?
    /// Extra elements to strip from the chapter body.
    var removeSelectors: [String] = []
}

enum SiteRules {
    // Best-effort starting points; the generic extractor is the fallback if these miss.
    static let all: [SiteRule] = [
        SiteRule(hosts: ["royalroad.com"],
                 contentSelectors: [".chapter-content"],
                 chapterListSelector: "#chapters a[href]"),
        SiteRule(hosts: ["readnovelfull.com", "novelfull.com"],
                 contentSelectors: ["#chr-content", "#chapter-content"])
    ]

    static func rule(for url: URL) -> SiteRule? {
        let host = (url.host ?? "").lowercased()
        return all.first { rule in
            rule.hosts.contains { h in host == h || host.hasSuffix("." + h) }
        }
    }
}
