import SwiftData
import SwiftUI

struct AddNovelView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var existing: [Novel]

    @State private var urlText = ""
    @State private var status = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://…", text: $urlText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Paste from clipboard") {
                        if let s = UIPasteboard.general.string { urlText = s }
                    }
                } header: {
                    Text("Novel or chapter link")
                } footer: {
                    Text("Paste the novel's page, or any chapter. Novily finds the chapter list, cover and description automatically.")
                }

                Section {
                    Button {
                        Task { await add() }
                    } label: {
                        HStack {
                            Text("Add to library")
                            Spacer()
                            if isLoading { ProgressView() }
                        }
                    }
                    .disabled(isLoading || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if isLoading && !status.isEmpty {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let errorMessage {
                        Text(errorMessage).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Add Novel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func normalizedURL(_ text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        guard let url = URL(string: s), url.host != nil else { return nil }
        return url
    }

    @MainActor
    private func add() async {
        guard let url = normalizedURL(urlText) else {
            errorMessage = ScrapeError.badURL.localizedDescription
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let info = try await Scraper.fetchNovel(from: url) { status = $0 }
            if existing.contains(where: { $0.url == info.sourceURL }) {
                errorMessage = "That novel is already in your library."
                return
            }
            status = "Downloading cover…"
            let cover = await Scraper.fetchImage(info.coverURL, referer: info.sourceURL)

            let novel = Novel(url: info.sourceURL,
                              title: info.title,
                              synopsis: info.synopsis,
                              author: info.author,
                              coverURL: info.coverURL,
                              coverData: cover)
            context.insert(novel)
            for (i, link) in info.chapters.enumerated() {
                let chapter = Chapter(url: link.url, title: link.title, index: i)
                context.insert(chapter)
                chapter.novel = novel
            }
            try context.save()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
