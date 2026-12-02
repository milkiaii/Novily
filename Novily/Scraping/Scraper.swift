import Foundation

enum Scraper {
    /// Fetches novel metadata and the full chapter list.
    /// Accepts the novel's page or any chapter link. For a chapter link it checks parent pages,
    /// but only accepts one whose chapter list actually contains the chapter you pasted, so
    /// site-wide index pages are never mistaken for the novel.
    static func fetchNovel(from url: URL,
                           progress: @escaping @MainActor (String) -> Void) async throws -> NovelInfo {
        await progress("Loading page…")
        let first = try await PageLoader.load(url, expand: true)
        let firstInfo = try await novelInfo(from: first, progress: progress)
        if firstInfo.chapters.count >= 5 { return firstInfo }

        // Probably a chapter page: look for the novel page above it.
        let target = key(first.url.absoluteString)
        var best: NovelInfo?
        for ancestor in ancestors(of: first.url) {
            await progress("Looking for the chapter list…")
            guard let page = try? await PageLoader.load(ancestor),
                  let info = try? await novelInfo(from: page, progress: progress) else {
                if best != nil { break }
                continue
            }
            let containsChapter = info.chapters.contains { key($0.url) == target }
            if containsChapter && info.chapters.count >= 3 {
                if best == nil || info.chapters.count >= (best?.chapters.count ?? 0) { best = info }
            } else if best != nil {
                break
            }
        }
        if let best { return best }
        if firstInfo.chapters.count >= 2 { return firstInfo }

        // Fallback: treat the pasted link as a single chapter.
        let content = try ChapterParser.parse(html: first.html, url: first.url)
        guard content.charCount >= 50 else { throw ScrapeError.noChapters }
        var single = firstInfo
        single.chapters = [ChapterLink(url: first.url.absoluteString,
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

    // MARK: - Helpers

    /// Parses a novel page; when it links to volume pages, loads each one and merges their chapters.
    private static func novelInfo(from page: LoadedPage,
                                  progress: @escaping @MainActor (String) -> Void) async throws -> NovelInfo {
        var info = try NovelParser.parse(html: page.html, url: page.url)

        let volumes = NovelParser.volumes(html: page.html, url: page.url)
        guard volumes.count >= 2 && volumes.count <= 60 else { return info }

        var merged: [ChapterLink] = []
        for (i, volume) in volumes.enumerated() {
            await progress("Loading volume \(i + 1) of \(volumes.count)…")
            guard let volumeURL = URL(string: volume.url),
                  let volumePage = try? await PageLoader.load(volumeURL) else { continue }
            merged += NovelParser.chapters(html: volumePage.html, url: volumePage.url)
        }
        merged += info.chapters

        var seen = Set<String>()
        let unique = merged.filter { seen.insert(key($0.url)).inserted }
        let combined = NovelParser.orderLinks(unique)
        if combined.count > info.chapters.count { info.chapters = combined }
        return info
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
