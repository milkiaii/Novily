import Foundation

enum Scraper {
    /// Fetches novel metadata and chapter list. Accepts a novel page or a chapter page:
    /// for a chapter URL it walks up the URL path looking for the page with the chapter list.
    static func fetchNovel(from url: URL,
                           progress: @escaping @MainActor (String) -> Void) async throws -> NovelInfo {
        await progress("Loading page…")
        let page = try await PageLoader.load(url)
        var best = try NovelParser.parse(html: page.html, url: page.url)
        if best.chapters.count >= 3 { return best }

        // Looks like a chapter page (or a volume page): try parent pages for the full list.
        var ancestor = url
        for _ in 0..<3 {
            let trimmed = ancestor.deletingLastPathComponent()
            if trimmed.path.count <= 1 || trimmed == ancestor { break }
            ancestor = trimmed
            await progress("Looking for the chapter list…")
            guard let parentPage = try? await PageLoader.load(ancestor),
                  let info = try? NovelParser.parse(html: parentPage.html, url: parentPage.url) else { continue }
            if info.chapters.count > best.chapters.count { best = info }
        }
        if best.chapters.count >= 2 { return best }

        // Fallback: treat the pasted link as a single chapter.
        let content = try ChapterParser.parse(html: page.html, url: page.url)
        guard content.charCount >= 50 else { throw ScrapeError.noChapters }
        var single = try NovelParser.parse(html: page.html, url: page.url)
        single.chapters = [ChapterLink(url: page.url.absoluteString,
                                       title: content.title.isEmpty ? single.title : content.title)]
        return single
    }

    static func fetchChapter(url: URL) async throws -> ChapterContent {
        var page = try await PageLoader.load(url)
        var content = try ChapterParser.parse(html: page.html, url: page.url)
        if content.charCount < 200 && !page.usedWebView {
            // Probably rendered by JavaScript; retry in a real browser view.
            page = try await PageLoader.load(url, forceWebView: true)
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
}
