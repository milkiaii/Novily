import Foundation

enum Scraper {
    /// Fetches novel metadata and the full chapter list.
    /// Accepts the novel's page or any chapter link. For a chapter link it only accepts a list
    /// that actually contains the chapter you pasted, so unrelated pages are never mistaken for the novel.
    static func fetchNovel(from url: URL,
                           progress: @escaping @MainActor (String) -> Void) async throws -> NovelInfo {
        await progress("Loading page…")

        // The plain page often lists every chapter, while the scrolled/rendered page can hide some.
        // Read both and keep everything either of them shows.
        let host = (url.host ?? "").lowercased()
        var plain: LoadedPage?
        if !HostPolicy.needsWebView(host),
           let page = try? await PageLoader.loadWithURLSession(url),
           !PageLoader.looksBlocked(page.html) {
            plain = page
        }

        let first = try await PageLoader.load(url, expand: true)
        var info = try await novelInfo(from: first, progress: progress)
        if let plain {
            let plainChapters = NovelParser.chapters(html: plain.html, url: plain.url)
            let merged = NovelParser.orderLinks(unique(info.chapters + plainChapters))
            if merged.count > info.chapters.count { info.chapters = merged }
        }
        if info.chapters.count >= 5 { return info }

        // Probably a chapter page: find a list that contains it.
        if let found = await findFromChapter(first, progress: progress) { return found }
        if info.chapters.count >= 2 { return info }

        // Fallback: treat the pasted link as a single chapter.
        let content = try ChapterParser.parse(html: first.html, url: first.url)
        guard content.charCount >= 50 else { throw ScrapeError.noChapters }
        var single = info
        single.chapters = [ChapterLink(url: first.url.absoluteString,
                                       title: content.title.isEmpty ? single.title : content.title)]
        return single
    }

    static func fetchChapter(url: URL) async throws -> ChapterContent {
        let host = (url.host ?? "").lowercased()
        let rendered = HostPolicy.needsRendering(host)
        var page = try await PageLoader.load(url, forceWebView: rendered, markHidden: rendered)
        var content = try ChapterParser.parse(html: page.html, url: page.url)

        if !rendered && content.charCount < 200 && !page.usedWebView {
            // Content built by JavaScript: read the rendered page instead.
            page = try await PageLoader.load(url, forceWebView: true, markHidden: true)
            content = try ChapterParser.parse(html: page.html, url: page.url)
        }
        guard content.charCount >= 50 else { throw ScrapeError.noContent }
        return content
    }

    static func fetchImage(_ urlString: String, referer: String) async -> Data? {
        guard !urlString.isEmpty, let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(PageLoader.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count > 500 else { return nil }
        return data
    }

    // MARK: - Novel page

    /// Parses a novel page, then widens the chapter list from every place it can be found:
    /// volume sub-pages, "all chapters" pages and paginated lists.
    private static func novelInfo(from page: LoadedPage,
                                  progress: @escaping @MainActor (String) -> Void) async throws -> NovelInfo {
        var info = try NovelParser.parse(html: page.html, url: page.url)
        var all = info.chapters

        // Volume sub-pages.
        let volumes = NovelParser.volumes(html: page.html, url: page.url)
        if volumes.count >= 2 && volumes.count <= 60 {
            for (i, volume) in volumes.enumerated() {
                await progress("Loading volume \(i + 1) of \(volumes.count)…")
                guard let volumeURL = URL(string: volume.url),
                      let volumePage = try? await PageLoader.load(volumeURL) else { continue }
                all += NovelParser.chapters(html: volumePage.html, url: volumePage.url)
            }
        }

        // Pagination on this page, and separate "all chapters" pages.
        let pattern = NovelParser.pattern(of: all)
        if let pattern {
            all += await crawl(page, pattern: pattern, progress: progress)
        }
        for listURL in NovelParser.listPages(html: page.html, url: page.url) {
            await progress("Opening the full chapter list…")
            guard let listPage = try? await PageLoader.load(listURL, expand: true) else { continue }
            if let pattern {
                all += await crawl(listPage, pattern: pattern, progress: progress)
            } else if let listInfo = try? NovelParser.parse(html: listPage.html, url: listPage.url) {
                all += listInfo.chapters
            }
        }

        let combined = NovelParser.orderLinks(unique(all))
        if combined.count > info.chapters.count { info.chapters = combined }
        return info
    }

    /// Reads a list page and every following page of it, until pages stop adding chapters.
    private static func crawl(_ start: LoadedPage,
                              pattern: NovelParser.ChapterPattern,
                              progress: @escaping @MainActor (String) -> Void) async -> [ChapterLink] {
        var all = NovelParser.chapters(html: start.html, url: start.url, pattern: pattern)
        var known = Set(all.map { key($0.url) })
        var visited: Set<String> = [start.url.absoluteString]
        var frontier = NovelParser.paginationLinks(html: start.html, url: start.url)
        var pagesLoaded = 0
        var emptyStreak = 0

        while !frontier.isEmpty && pagesLoaded < 80 && emptyStreak < 2 {
            let next = frontier.removeFirst()
            guard visited.insert(next.absoluteString).inserted else { continue }
            pagesLoaded += 1
            await progress("Loading chapter list, page \(pagesLoaded + 1)…")
            guard let page = try? await PageLoader.load(next) else { continue }

            let fresh = NovelParser.chapters(html: page.html, url: page.url, pattern: pattern)
                .filter { known.insert(key($0.url)).inserted }
            emptyStreak = fresh.isEmpty ? emptyStreak + 1 : 0
            all += fresh

            for link in NovelParser.paginationLinks(html: page.html, url: page.url)
            where !visited.contains(link.absoluteString) && !frontier.contains(link) {
                frontier.append(link)
            }
        }
        return all
    }

    // MARK: - From a chapter page

    private static func findFromChapter(_ chapterPage: LoadedPage,
                                        progress: @escaping @MainActor (String) -> Void) async -> NovelInfo? {
        let target = key(chapterPage.url.absoluteString)

        // 1. Pages above the chapter (and breadcrumb links): accept one that lists this chapter.
        var candidates = ancestors(of: chapterPage.url)
        for crumb in NovelParser.breadcrumbs(html: chapterPage.html, url: chapterPage.url)
        where !candidates.contains(crumb) {
            candidates.append(crumb)
        }
        var best: NovelInfo?
        for candidate in candidates {
            await progress("Looking for the chapter list…")
            guard let page = try? await PageLoader.load(candidate),
                  let info = try? await novelInfo(from: page, progress: progress) else { continue }
            let containsChapter = info.chapters.contains { key($0.url) == target }
            if containsChapter && info.chapters.count >= 3 {
                if best == nil || info.chapters.count > (best?.chapters.count ?? 0) { best = info }
            }
        }
        if let best { return best }

        // 2. An "all chapters" link on the chapter page itself.
        let segments = chapterPage.url.path.split(separator: "/").map(String.init)
        let depth = segments.count
        guard depth >= 1 else { return nil }
        let keep = depth <= 2 ? depth - 1 : depth - 2
        let prefix = keep == 0 ? "/" : "/" + segments.prefix(keep).joined(separator: "/") + "/"
        let pattern = NovelParser.ChapterPattern(prefix: prefix, depth: depth)

        for listURL in NovelParser.listPages(html: chapterPage.html, url: chapterPage.url) {
            await progress("Opening the full chapter list…")
            guard let listPage = try? await PageLoader.load(listURL, expand: true) else { continue }
            let chapters = NovelParser.orderLinks(unique(await crawl(listPage, pattern: pattern, progress: progress)))
            guard chapters.count >= 3, chapters.contains(where: { key($0.url) == target }) else { continue }

            // Use the novel's own page for the cover and description when it can be found.
            var info = (try? NovelParser.parse(html: listPage.html, url: listPage.url))
            if keep > 0,
               let novelURL = URL(string: prefix, relativeTo: chapterPage.url)?.absoluteURL,
               let novelPage = try? await PageLoader.load(novelURL),
               let novelMeta = try? NovelParser.parse(html: novelPage.html, url: novelPage.url) {
                info = novelMeta
            }
            guard var result = info else { continue }
            result.chapters = chapters
            return result
        }
        return nil
    }

    // MARK: - Helpers

    private static func unique(_ links: [ChapterLink]) -> [ChapterLink] {
        var seen = Set<String>()
        return links.filter { seen.insert(key($0.url)).inserted }
    }

    /// Parent pages of a URL, nearest first, never the site's home page.
    private static func ancestors(of url: URL) -> [URL] {
        var out: [URL] = []
        var current = url
        for _ in 0..<4 {
            let parent = current.deletingLastPathComponent()
            if parent.path.isEmpty || parent.path == "/" || parent == current { break }
            out.append(parent)
            current = parent
        }
        return out
    }

    /// Host + path without trailing slash, so differently written links to one page compare equal.
    private static func key(_ s: String) -> String {
        guard let u = URL(string: s) else { return s }
        var path = u.path.lowercased()
        if path.hasSuffix("/") { path.removeLast() }
        return (u.host ?? "").lowercased() + path
    }
}
