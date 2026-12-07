import SwiftData
import SwiftUI

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(DownloadManager.self) private var downloads
    @Query(sort: \Novel.addedAt, order: .reverse) private var novels: [Novel]

    @State private var search = ""
    @State private var filter = Filter.all
    @AppStorage("library.sort") private var sortRaw = Sort.recent.rawValue
    @State private var showAdd = false
    @State private var coverRequest: CoverRequest?
    @State private var pendingDelete: Novel?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case downloaded = "Downloaded"
        case unread = "Unread"
        var id: String { rawValue }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case recent = "Recently read"
        case title = "Title"
        case added = "Date added"
        var id: String { rawValue }
    }

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 16, alignment: .top)]

    private var visible: [Novel] {
        var items = novels.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
        switch filter {
        case .all: break
        case .downloaded: items = items.filter { $0.downloadedCount > 0 }
        case .unread: items = items.filter { $0.lastReadChapterURL == nil }
        }
        switch Sort(rawValue: sortRaw) ?? .recent {
        case .recent:
            items.sort { ($0.lastReadAt ?? $0.addedAt) > ($1.lastReadAt ?? $1.addedAt) }
        case .title:
            items.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .added:
            break   // already newest first
        }
        return items
    }

    var body: some View {
        NavigationStack {
            Group {
                if novels.isEmpty {
                    ContentUnavailableView {
                        Label("Your library is empty", systemImage: "books.vertical")
                    } description: {
                        Text("Tap + and paste a link to a novel or a chapter.")
                    } actions: {
                        Button("Add a novel") { showAdd = true }
                            .glassCapsuleLabel(prominent: true)
                            .buttonStyle(.plain)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            filterChips

                            if visible.isEmpty {
                                Text("No books match.")
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 40)
                            } else {
                                LazyVGrid(columns: columns, spacing: 22) {
                                    ForEach(visible) { novel in
                                        BookCell(novel: novel,
                                                 onChangeCover: { coverRequest = CoverRequest(novel: novel) },
                                                 onDelete: { pendingDelete = novel })
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                        .padding(.bottom, 24)
                    }
                }
            }
            .navigationTitle("Library")
            .searchable(text: $search, prompt: "Search library")
            .navigationDestination(for: Novel.self) { NovelDetailView(novel: $0) }
            .navigationDestination(for: Chapter.self) { ReaderView(chapter: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Sort by", selection: $sortRaw) {
                            ForEach(Sort.allCases) { option in
                                Text(option.rawValue).tag(option.rawValue)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showAdd) { AddNovelView() }
            .coverPicker(request: $coverRequest)
            .alert("Remove from library?",
                   isPresented: Binding(get: { pendingDelete != nil },
                                        set: { if !$0 { pendingDelete = nil } })) {
                Button("Remove", role: .destructive) {
                    if let novel = pendingDelete { delete(novel) }
                    pendingDelete = nil
                }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("Its downloaded chapters will be deleted from this device.")
            }
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Filter.allCases) { option in
                    Button { filter = option } label: {
                        Text(option.rawValue)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(filter == option ? Color.white : Color.primary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .glassSurface(in: Capsule(),
                                          tint: filter == option ? Color.accentColor : nil,
                                          interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
    }

    private func delete(_ novel: Novel) {
        // Stop queued downloads first so nothing writes to chapters that are about to disappear.
        downloads.cancel(novelURL: novel.url)
        context.delete(novel)
        try? context.save()
    }
}

/// One book in the grid: the cover, then its reading status and a menu.
struct BookCell: View {
    let novel: Novel
    let onChangeCover: () -> Void
    let onDelete: () -> Void

    var body: some View {
        if novel.isDeleted || novel.modelContext == nil {
            EmptyView()
        } else {
            cell
        }
    }

    private var cell: some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: novel) {
                CoverView(data: novel.coverData, title: novel.title)
            }
            .buttonStyle(.plain)

            Text(novel.title)
                .font(.caption.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 6) {
                status
                Spacer(minLength: 0)
                Menu {
                    Button(action: onChangeCover) {
                        Label("Change cover", systemImage: "photo")
                    }
                    Button(role: .destructive, action: onDelete) {
                        Label("Remove from library", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 24)
                        .contentShape(Rectangle())
                }
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        let percent = Int((novel.readFraction * 100).rounded())
        if percent > 0 {
            Text("\(percent)%")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        } else {
            Text("NEW")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor, in: Capsule())
        }
    }
}
