import SwiftData
import SwiftUI

struct NovelDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(DownloadManager.self) private var downloads
    let novel: Novel

    @State private var expandSynopsis = false
    @State private var isRefreshing = false
    @State private var message: String?
    @State private var coverRequest: CoverRequest?
    @State private var didScrollToCurrent = false
    @State private var chapterSearch = ""

    private static func digits(_ s: String) -> String {
        let map: [Character: Character] = ["٠":"0","١":"1","٢":"2","٣":"3","٤":"4","٥":"5","٦":"6","٧":"7","٨":"8","٩":"9"]
        return String(s.map { map[$0] ?? $0 })
    }

    /// A number matches that chapter's position or any number in its title; text matches the title.
    private func filtered(_ all: [Chapter]) -> [Chapter] {
        let q = Self.digits(chapterSearch.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return all }
        if let n = Int(q) {
            return all.filter { $0.index + 1 == n || Self.digits($0.title).contains(q) }
        }
        return all.filter { Self.digits($0.title).localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        let allChapters = novel.sortedChapters
        let chapters = filtered(allChapters)
        let searching = !chapterSearch.trimmingCharacters(in: .whitespaces).isEmpty
        let resume = resumeChapter(in: allChapters)

        ScrollViewReader { proxy in
            List {
                if !searching {
                    header(chapters: allChapters, resume: resume)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }

                Section {
                    ForEach(chapters) { chapter in
                        NavigationLink(value: chapter) {
                            ChapterRow(chapter: chapter,
                                       isCurrent: chapter.url == novel.lastReadChapterURL)
                        }
                    }
                } header: {
                    Text(searching ? "\(chapters.count) found" : "Chapters · \(chapters.count)")
                        .font(.headline)
                        .textCase(nil)
                }
            }
            .listStyle(.plain)
            .searchable(text: $chapterSearch, prompt: "Chapter number or name")
            .onAppear {
                guard !didScrollToCurrent, novel.lastReadChapterURL != nil, let resume else { return }
                didScrollToCurrent = true
                DispatchQueue.main.async {
                    proxy.scrollTo(resume.id, anchor: .center)
                }
            }
        }
        .navigationTitle(novel.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        coverRequest = CoverRequest(novel: novel)
                    } label: {
                        Label("Change cover", systemImage: "photo")
                    }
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
        .coverPicker(request: $coverRequest)
        .alert("Update", isPresented: Binding(get: { message != nil },
                                              set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: - Header

    @ViewBuilder
    private func header(chapters: [Chapter], resume: Chapter?) -> some View {
        VStack(spacing: 14) {
            CoverView(data: novel.coverData, title: novel.title)
                .frame(width: 150)
                .padding(.top, 8)

            Text(novel.title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            if !novel.author.isEmpty {
                Text(novel.author)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                if let resume {
                    // The link sits invisibly on top so the list row shows no disclosure chevron.
                    Label(novel.lastReadChapterURL == nil ? "Start" : "Continue",
                          systemImage: "book.fill")
                        .glassCapsuleLabel(prominent: true)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            NavigationLink(value: resume) { EmptyView() }.opacity(0)
                        }
                }
                Menu {
                    Button("All remaining") { downloads.enqueue(chapters) }
                    Button("Next 10 unread") { downloads.enqueue(nextUnread(10, in: chapters)) }
                    Button("Next 50 unread") { downloads.enqueue(nextUnread(50, in: chapters)) }
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                        .glassCapsuleLabel()
                        .frame(maxWidth: .infinity)
                }
            }

            if novel.readFraction > 0 {
                VStack(spacing: 4) {
                    ProgressView(value: novel.readFraction)
                    Text("\(Int((novel.readFraction * 100).rounded()))% read · \(novel.downloadedCount) of \(chapters.count) downloaded")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)
            } else {
                Text("\(novel.downloadedCount) of \(chapters.count) downloaded")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            downloadStatus

            if !novel.synopsis.isEmpty {
                Text(novel.synopsis)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(expandSynopsis ? nil : 4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onTapGesture { withAnimation { expandSynopsis.toggle() } }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var downloadStatus: some View {
        if downloads.isRunning {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(downloads.done + downloads.failed),
                             total: Double(max(downloads.total, 1)))
                HStack {
                    Text("Downloading \(downloads.done + downloads.failed) of \(downloads.total)")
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

    // MARK: - Helpers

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
    var isCurrent = false

    var body: some View {
        if chapter.isDeleted || chapter.modelContext == nil {
            EmptyView()
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            if isCurrent {
                Image(systemName: "bookmark.fill")
                    .font(.footnote)
                    .foregroundStyle(Ink.accent)
            }
            Text(chapter.title.isEmpty ? "Chapter \(chapter.index + 1)" : chapter.title)
                .foregroundStyle(isCurrent ? Ink.accent : (chapter.isRead ? Color.secondary : Color.primary))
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
