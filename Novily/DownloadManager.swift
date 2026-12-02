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

    /// Jobs hold identifiers, never live model objects, so a novel deleted mid-download can't crash us.
    private struct Job {
        let id: PersistentIdentifier
        let url: String
        let novelURL: String
    }

    private var queue: [Job] = []
    private var worker: Task<Void, Never>?
    private let batchSize = 2

    var isRunning: Bool { worker != nil }

    func isBusy(_ chapter: Chapter) -> Bool {
        inFlight.contains(chapter.url) || queuedURLs.contains(chapter.url)
    }

    func enqueue(_ chapters: [Chapter]) {
        let jobs: [Job] = chapters.compactMap { chapter in
            guard !chapter.isDeleted, chapter.modelContext != nil,
                  chapter.content == nil,
                  !queuedURLs.contains(chapter.url),
                  !inFlight.contains(chapter.url) else { return nil }
            return Job(id: chapter.persistentModelID, url: chapter.url, novelURL: chapter.novel?.url ?? "")
        }
        guard !jobs.isEmpty else { return }

        if !isRunning {
            total = 0
            done = 0
            failed = 0
            lastError = nil
        }
        total += jobs.count
        queue.append(contentsOf: jobs)
        for job in jobs { queuedURLs.insert(job.url) }
        startWorkerIfNeeded()
    }

    /// Stops everything that hasn't started yet. Chapters already being fetched finish on their own.
    func cancel() {
        queue.removeAll()
        queuedURLs.removeAll()
    }

    /// Drops queued chapters of one novel (call before deleting it).
    func cancel(novelURL: String) {
        for job in queue where job.novelURL == novelURL {
            queuedURLs.remove(job.url)
        }
        queue.removeAll { $0.novelURL == novelURL }
    }

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.run()
        }
    }

    private func run() async {
        while !queue.isEmpty {
            let batch = Array(queue.prefix(batchSize))
            queue.removeFirst(batch.count)
            for job in batch {
                queuedURLs.remove(job.url)
                inFlight.insert(job.url)
            }

            let results = await Self.fetchAll(batch.map { $0.url })

            var blocked = false
            for job in batch {
                inFlight.remove(job.url)
                guard let chapter = chapter(for: job.id) else {
                    // Deleted while downloading.
                    total = max(total - 1, 0)
                    continue
                }
                switch results[job.url] {
                case .success(let content)?:
                    chapter.content = content.paragraphs.joined(separator: "\n")
                    if chapter.title.isEmpty { chapter.title = content.title }
                    done += 1
                case .failure(let error)?:
                    failed += 1
                    lastError = error.localizedDescription
                    if (error as? ScrapeError) == .blocked { blocked = true }
                case nil:
                    failed += 1
                }
            }
            try? context?.save()

            if blocked {
                // Don't hammer a site that is refusing us; the person can retry after verifying.
                for job in queue { queuedURLs.remove(job.url) }
                queue.removeAll()
                lastError = "The site's bot protection blocked the download. Open a chapter in the reader, finish the check, then download again."
                break
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        worker = nil
    }

    private func chapter(for id: PersistentIdentifier) -> Chapter? {
        guard let context else { return nil }
        var descriptor = FetchDescriptor<Chapter>(predicate: #Predicate { $0.persistentModelID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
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
