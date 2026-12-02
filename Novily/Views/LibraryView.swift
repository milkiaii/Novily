import SwiftData
import SwiftUI

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(DownloadManager.self) private var downloads
    @Query(sort: \Novel.addedAt, order: .reverse) private var novels: [Novel]
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue
    @State private var showAdd = false

    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 14, alignment: .top)]

    var body: some View {
        NavigationStack {
            Group {
                if novels.isEmpty {
                    ContentUnavailableView {
                        Label("No novels yet", systemImage: "books.vertical")
                    } description: {
                        Text("Tap + and paste a link to a novel or a chapter.")
                    } actions: {
                        Button("Add novel") { showAdd = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(novels) { novel in
                                NavigationLink(value: novel) {
                                    NovelCard(novel: novel)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        delete(novel)
                                    } label: {
                                        Label("Remove from library", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: Novel.self) { NovelDetailView(novel: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Appearance", selection: $appearance) {
                            ForEach(Appearance.allCases) { option in
                                Text(option.title).tag(option.rawValue)
                            }
                        }
                    } label: {
                        Image(systemName: "circle.lefthalf.filled")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showAdd) { AddNovelView() }
        }
    }

    private func delete(_ novel: Novel) {
        // Stop queued downloads first so nothing writes to chapters that are about to disappear.
        downloads.cancel(novelURL: novel.url)
        context.delete(novel)
        try? context.save()
    }
}

struct NovelCard: View {
    let novel: Novel

    var body: some View {
        if novel.isDeleted || novel.modelContext == nil {
            EmptyView()
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverView(data: novel.coverData, title: novel.title)
            Text(novel.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text("\(novel.downloadedCount)/\(novel.chapters.count) downloaded")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

struct CoverView: View {
    let data: Data?
    let title: String

    var body: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                // A filled image is larger than its frame; it must not catch taps meant for a neighbor.
                Group {
                    if let data, let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            LinearGradient(colors: [.indigo, .purple],
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing)
                            Text(title)
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .padding(8)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
    }
}
