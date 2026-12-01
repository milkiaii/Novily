import Foundation
import SwiftData
import SwiftUI

@MainActor
@Observable
final class DownloadManager {
    var context: ModelContext?

    private(set) var total = 0
    private(set) var done = 0
    private(set) var failed = 0
    private(set) var inFlight: Set<String> = []
    private(set) var queuedURLs: Set<String> = []
    var lastError: String?

    private var queue: [Chapter] = []
    private var worker: Task<Void, Never>?
    private let batchSize = 3

    var isRunning: Bool { worker != nil }

    func isBusy(_ chapter: Chapter) -> Bool {
        inFlight.contains(chapter.url) || queuedURLs.contains(chapter.url)
    }

    func enqueue(_ chapters: [Chapter]) {
        let fresh = chapters.filter { $0.content == nil && !queuedURLs.contains($0.url) && !inFlight.contains($0.url) }
        guard !fresh.isEmpty else { return }
        if !isRunning {
            total = 0
            done = 0
            failed = 0
            lastError = nil
        }
        total += fresh.count
        queue.append(contentsOf: fresh)
        for c in fresh { queuedURLs.insert(c.url) }
        startWorkerIfNeeded()
    }

    func cancel() {
        worker?.cancel()
        queue.removeAll()
        queuedURLs.removeAll()
    }

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.run()
        }
    }

    private func run() async {
        while !queue.isEmpty && !Task.isCancelled {
            let batch = Array(queue.prefix(batchSize))
            queue.removeFirst(batch.count)
            for c in batch {
                queuedURLs.remove(c.url)
                inFlight.insert(c.url)
            }

            let urls = batch.map { $0.url }
            let results = await Self.fetchAll(urls)

            for chapter in batch {
                inFlight.remove(chapter.url)
                switch results[chapter.url] {
                case .success(let content)?:
                    chapter.content = content.paragraphs.joined(separator: "\n")
                    if chapter.title.isEmpty { chapter.title = content.title }
                    done += 1
                case .failure(let error)?:
                    failed += 1
                    lastError = error.localizedDescription
                case nil:
                    failed += 1
                }
            }
            try? context?.save()
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        // Anything left after a cancel is dropped.
        for c in queue { queuedURLs.remove(c.url) }
        queue.removeAll()
        worker = nil
    }

    private nonisolated static func fetchAll(_ urls: [String]) async -> [String: Result<ChapterContent, Error>] {
        await withTaskGroup(of: (String, Result<ChapterContent, Error>).self) { group in
            for urlString in urls {
                group.addTask {
                    guard let url = URL(string: urlString) else {
                        return (urlString, .failure(ScrapeError.badURL))
                    }
                    do {
                        return (urlString, .success(try await Scraper.fetchChapter(url: url)))
                    } catch {
                        return (urlString, .failure(error))
                    }
                }
            }
            var out: [String: Result<ChapterContent, Error>] = [:]
            for await (key, result) in group { out[key] = result }
            return out
        }
    }
}
