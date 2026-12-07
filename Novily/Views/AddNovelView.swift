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

    private var isEmpty: Bool { urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    Image(systemName: "books.vertical.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.secondary)
                        .padding(.top, 20)

                    VStack(spacing: 6) {
                        Text("Add a novel").font(.title2.weight(.bold))
                        Text("Paste the link to a novel or any of its chapters. Novily finds the chapters, cover and description for you.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    HStack(spacing: 10) {
                        Image(systemName: "link").foregroundStyle(.secondary)
                        TextField("https://…", text: $urlText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            if let s = UIPasteboard.general.string { urlText = s }
                        } label: {
                            Image(systemName: "doc.on.clipboard")
                                .frame(width: 36, height: 36)
                                .glassSurface(in: Circle(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Paste from clipboard")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassSurface(in: Capsule())

                    Button {
                        Task { await add() }
                    } label: {
                        HStack(spacing: 10) {
                            if isLoading { ProgressView().tint(Ink.onAccent) }
                            Text(isLoading ? "Working…" : "Add to library")
                        }
                        .frame(maxWidth: .infinity)
                        .glassCapsuleLabel(prominent: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoading || isEmpty)
                    .opacity(isLoading || isEmpty ? 0.5 : 1)

                    if !status.isEmpty {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        Task { await copyReport() }
                    } label: {
                        Label("Copy page report", systemImage: "stethoscope")
                            .font(.footnote)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .disabled(isLoading || isEmpty)
                    .padding(.top, 8)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 30)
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
    private func copyReport() async {
        guard let url = normalizedURL(urlText) else {
            errorMessage = ScrapeError.badURL.localizedDescription
            return
        }
        isLoading = true
        errorMessage = nil
        status = "Reading the page…"
        defer { isLoading = false }
        do {
            let page = try await PageLoader.load(url, expand: true)
            UIPasteboard.general.string = PageReport.make(page: page)
            status = "Report copied. Paste it to Claude."
        } catch {
            status = ""
            errorMessage = error.localizedDescription
        }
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
            status = ""
            errorMessage = error.localizedDescription
        }
    }
}
