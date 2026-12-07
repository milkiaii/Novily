import SwiftData
import SwiftUI

struct HomeView: View {
    @Query(sort: \Novel.addedAt, order: .reverse) private var novels: [Novel]
    @State private var showAdd = false
    @State private var search = ""

    /// Novels you have opened, most recently read first.
    private var recents: [Novel] {
        novels
            .filter { $0.lastReadAt != nil }
            .sorted { ($0.lastReadAt ?? .distantPast) > ($1.lastReadAt ?? .distantPast) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if novels.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing to read yet", systemImage: "book.closed")
                    } description: {
                        Text("Add a novel by pasting a link to it or to any chapter.")
                    } actions: {
                        Button("Add a novel") { showAdd = true }
                            .glassCapsuleLabel(prominent: true)
                            .buttonStyle(.plain)
                    }
                } else if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                    let hits = novels.filter {
                        $0.title.localizedCaseInsensitiveContains(search) || $0.author.localizedCaseInsensitiveContains(search)
                    }
                    if hits.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else {
                        List(hits) { novel in
                            NavigationLink(value: novel) {
                                HStack(spacing: 14) {
                                    CoverView(data: novel.coverData, title: novel.title).frame(width: 48)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(novel.title).font(.body.weight(.medium)).lineLimit(2)
                                        if !novel.author.isEmpty {
                                            Text(novel.author).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                        .listStyle(.plain)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            if let current = recents.first {
                                ContinueCard(novel: current)
                            } else {
                                Text("Pick a book from your library to start reading.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal)
                            }
                            Shelf(title: "Recently read", novels: Array(recents.dropFirst().prefix(12)))
                            Shelf(title: "Recently added", novels: Array(novels.prefix(12)))
                        }
                        .padding(.vertical)
                    }
                }
            }
            .navigationTitle("Home")
            .searchable(text: $search, prompt: "Search your books")
            .navigationDestination(for: Novel.self) { NovelDetailView(novel: $0) }
            .navigationDestination(for: Chapter.self) { ReaderView(chapter: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showAdd) { AddNovelView() }
        }
    }
}

/// The big "pick up where you left off" card.
struct ContinueCard: View {
    let novel: Novel

    var body: some View {
        if novel.isDeleted || novel.modelContext == nil {
            EmptyView()
        } else {
            card
        }
    }

    private var card: some View {
        let chapter = novel.lastReadChapter ?? novel.sortedChapters.first
        let percent = Int((novel.readFraction * 100).rounded())

        return HStack(alignment: .bottom, spacing: 16) {
            NavigationLink(value: novel) {
                CoverView(data: novel.coverData, title: novel.title)
                    .frame(width: 112)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 8) {
                Text("CONTINUE READING")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.75))
                Text(novel.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let chapter {
                    Text(chapter.title.isEmpty ? "Chapter \(chapter.index + 1)" : chapter.title)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                }
                ProgressView(value: novel.readFraction)
                    .tint(.white)
                Text("\(percent)% · \(novel.chapters.count) chapters")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                if let chapter {
                    NavigationLink(value: chapter) {
                        Label("Continue", systemImage: "book.fill")
                            .glassCapsuleLabel(prominent: true)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { backdrop }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal)
    }

    @ViewBuilder
    private var backdrop: some View {
        if let data = novel.coverData, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .blur(radius: 30)
                .overlay(Color.black.opacity(0.5))
        } else {
            LinearGradient(colors: [.indigo, .purple],
                           startPoint: .topLeading,
                           endPoint: .bottomTrailing)
        }
    }
}
