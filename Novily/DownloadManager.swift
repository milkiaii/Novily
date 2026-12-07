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
    private var stopRequested = false
    private var unsaved = 0
    private let maxConcurrent = 5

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

    // MARK: - Worker pool

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        stopRequested = false
        worker = Task { [weak self] in
            await self?.run()
        }
    }

    /// Several workers pull chapters from the queue at once; each starts its next chapter the
    /// moment it finishes one, so nothing waits for a slow neighbor.
    private func run() async {
        repeat {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<maxConcurrent {
                    group.addTask { [weak self] in
                        await self?.workerLoop()
                    }
                }
            }
        } while !queue.isEmpty && !stopRequested

        try? context?.save()
        unsaved = 0
        worker = nil
    }

    private func workerLoop() async {
        while !stopRequested, let job = takeNext() {
            let result = await Self.fetch(job.url)
            apply(job, result)
        }
    }

    private func takeNext() -> Job? {
        guard !queue.isEmpty else { return nil }
        let job = queue.removeFirst()
        queuedURLs.remove(job.url)
        inFlight.insert(job.url)
        return job
    }

    private func apply(_ job: Job, _ result: Result<ChapterContent, Error>) {
        inFlight.remove(job.url)
        guard let chapter = chapter(for: job.id) else {
            // Deleted while downloading.
            total = max(total - 1, 0)
            return
        }

        switch result {
        case .success(let content):
            chapter.content = content.paragraphs.joined(separator: "\n")
            if chapter.title.isEmpty { chapter.title = content.title }
            done += 1
        case .failure(let error):
            failed += 1
            lastError = error.localizedDescription
            if (error as? ScrapeError) == .blocked { stopBecauseBlocked() }
        }

        unsaved += 1
        if unsaved >= 5 {
            try? context?.save()
            unsaved = 0
        }
    }

    /// Don't hammer a site that is refusing us; the person can retry after verifying.
    private func stopBecauseBlocked() {
        stopRequested = true
        for job in queue { queuedURLs.remove(job.url) }
        queue.removeAll()
        lastError = "The site's bot protection blocked the download. Open a chapter in the reader, finish the check, then download again."
    }

    private func chapter(for id: PersistentIdentifier) -> Chapter? {
        guard let context else { return nil }
        var descriptor = FetchDescriptor<Chapter>(predicate: #Predicate { $0.persistentModelID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private nonisolated static func fetch(_ urlString: String) async -> Result<ChapterContent, Error> {
        guard let url = URL(string: urlString) else { return .failure(ScrapeError.badURL) }
        do {
            return .success(try await Scraper.fetchChapter(url: url))
        } catch {
            return .failure(error)
        }
    }
}
