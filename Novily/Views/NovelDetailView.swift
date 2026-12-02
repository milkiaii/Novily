import SwiftData
import SwiftUI

struct NovelDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(DownloadManager.self) private var downloads
    let novel: Novel

    @State private var expandSynopsis = false
    @State private var isRefreshing = false
    @State private var message: String?

    var body: some View {
        let chapters = novel.sortedChapters

        List {
            Section {
                header
            }

            Section {
                if let resume = resumeChapter(in: chapters) {
                    NavigationLink(value: resume) {
                        Label(novel.lastReadChapterURL == nil ? "Start reading" : "Continue reading",
                              systemImage: "book.fill")
                    }
                }
                Menu {
                    Button("All remaining") {
                        downloads.enqueue(chapters)
                    }
                    Button("Next 10 unread") {
                        downloads.enqueue(nextUnread(10, in: chapters))
                    }
                    Button("Next 50 unread") {
                        downloads.enqueue(nextUnread(50, in: chapters))
                    }
                } label: {
                    Label("Download chapters", systemImage: "arrow.down.circle")
                }
                if downloads.isRunning {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: Double(downloads.done + downloads.failed),
                                     total: Double(max(downloads.total, 1)))
                        HStack {
                            Text("Downloading \(downloads.done + downloads.failed)/\(downloads.total)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Cancel", role: .destructive) { downloads.cancel() }
                                .font(.footnote)
                                .buttonStyle(.borderless)
                        }
                    }
                } else if downloads.failed > 0 {
                    Text("\(downloads.failed) chapter(s) failed. \(downloads.lastError ?? "")")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section("Chapters (\(chapters.count))") {
                ForEach(chapters) { chapter in
                    NavigationLink(value: chapter) {
                        ChapterRow(chapter: chapter)
                    }
                }
            }
        }
        .navigationTitle(novel.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: Chapter.self) { ReaderView(chapter: $0) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Task { await refresh(replace: false) }
                    } label: {
                        Label("Check for new chapters", systemImage: "arrow.clockwise")
                    }
                    Button {
                        Task { await refresh(replace: true) }
                    } label: {
                        Label("Rebuild chapter list", systemImage: "list.number")
                    }
                    Button {
                        UIPasteboard.general.string = debugInfo(chapters)
                        message = "Debug info copied. Paste it to Claude."
                    } label: {
                        Label("Copy debug info", systemImage: "doc.on.clipboard")
                    }
                    Button(role: .destructive) {
                        for c in novel.chapters { c.content = nil }
                        try? context.save()
                    } label: {
                        Label("Delete downloaded text", systemImage: "trash")
                    }
                } label: {
                    if isRefreshing { ProgressView() } else { Image(systemName: "ellipsis.circle") }
                }
            }
        }
        .alert("Update", isPresented: Binding(get: { message != nil },
                                              set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            CoverView(data: novel.coverData, title: novel.title)
                .frame(width: 100)
            VStack(alignment: .leading, spacing: 6) {
                Text(novel.title).font(.headline)
                if !novel.author.isEmpty {
                    Text(novel.author).font(.subheadline).foregroundStyle(.secondary)
                }
                if !novel.synopsis.isEmpty {
                    Text(novel.synopsis)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(expandSynopsis ? nil : 5)
                        .onTapGesture { withAnimation { expandSynopsis.toggle() } }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func resumeChapter(in chapters: [Chapter]) -> Chapter? {
        if let url = novel.lastReadChapterURL, let c = chapters.first(where: { $0.url == url }) {
            return c
        }
        return chapters.first
    }

    private func nextUnread(_ count: Int, in chapters: [Chapter]) -> [Chapter] {
        let startIndex: Int
        if let url = novel.lastReadChapterURL, let c = chapters.first(where: { $0.url == url }) {
            startIndex = c.index
        } else {
            startIndex = chapters.first?.index ?? 0
        }
        return Array(chapters.filter { $0.index >= startIndex && $0.content == nil }.prefix(count))
    }

    private func debugInfo(_ chapters: [Chapter]) -> String {
        var lines = [
            "Novel: \(novel.title)",
            "Page: \(novel.url)",
            "Chapters: \(chapters.count), downloaded: \(novel.downloadedCount)"
        ]
        let sample = Array(chapters.prefix(3)) + Array(chapters.suffix(3))
        for c in sample {
            lines.append("#\(c.index) \(c.title) | \(c.url)")
        }
        return lines.joined(separator: "\n")
    }

    /// `replace: false` only adds chapters that are new. `replace: true` makes the site's
    /// list authoritative: reorders everything and drops undownloaded chapters it no longer lists.
    @MainActor
    private func refresh(replace: Bool) async {
        guard let url = URL(string: novel.url) else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let info = try await Scraper.fetchNovel(from: url) { _ in }
            guard !novel.isDeleted else { return }

            var existing: [String: Chapter] = [:]
            for c in novel.chapters { existing[c.url] = c }
            var next = replace ? 0 : (novel.chapters.map { $0.index }.max() ?? -1) + 1
            var added = 0
            for link in info.chapters {
                if let c = existing.removeValue(forKey: link.url) {
                    if replace {
                        c.index = next
                        if !link.title.isEmpty { c.title = link.title }
                        next += 1
                    }
                } else {
                    let chapter = Chapter(url: link.url, title: link.title, index: next)
                    context.insert(chapter)
                    chapter.novel = novel
                    next += 1
                    added += 1
                }
            }
            var removed = 0
            if replace {
                for (_, c) in existing {
                    if c.content == nil {
                        context.delete(c)
                        removed += 1
                    } else {
                        c.index = next
                        next += 1
                    }
                }
            }
            try? context.save()
            if replace {
                message = "Chapter list rebuilt: \(info.chapters.count) chapters found, \(removed) removed."
            } else {
                message = added == 0 ? "No new chapters." : "Added \(added) new chapter(s)."
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

struct ChapterRow: View {
    @Environment(DownloadManager.self) private var downloads
    let chapter: Chapter

    var body: some View {
        if chapter.isDeleted || chapter.modelContext == nil {
            EmptyView()
        } else {
            row
        }
    }

    private var row: some View {
        HStack {
            Text(chapter.title.isEmpty ? "Chapter \(chapter.index + 1)" : chapter.title)
                .foregroundStyle(chapter.isRead ? .secondary : .primary)
                .lineLimit(2)
            Spacer()
            if downloads.isBusy(chapter) {
                ProgressView()
            } else if chapter.isDownloaded {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button {
                    downloads.enqueue([chapter])
                } label: {
                    Image(systemName: "arrow.down.circle")
                }
                .buttonStyle(.borderless)
            }
        }
    }
}
