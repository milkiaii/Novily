import SwiftData
import SwiftUI

struct ReaderView: View {
    @Environment(\.modelContext) private var context
    @Environment(DownloadManager.self) private var downloads
    @State var chapter: Chapter

    @AppStorage("reader.fontSize") private var fontSize = 19.0
    @AppStorage("reader.lineSpacing") private var lineSpacing = 8.0
    @AppStorage("reader.font") private var fontRaw = ReaderFont.system.rawValue
    @AppStorage("reader.theme") private var themeRaw = ReaderTheme.system.rawValue

    @State private var showSettings = false
    @State private var hideBars = false
    @State private var isLoading = false
    @State private var loadError: String?

    private var theme: ReaderTheme { ReaderTheme(rawValue: themeRaw) ?? .system }
    private var font: ReaderFont { ReaderFont(rawValue: fontRaw) ?? .system }

    private var siblings: [Chapter] { chapter.novel?.sortedChapters ?? [chapter] }
    private var position: Int { siblings.firstIndex(where: { $0.url == chapter.url }) ?? 0 }
    private var previous: Chapter? { position > 0 ? siblings[position - 1] : nil }
    private var next: Chapter? { position + 1 < siblings.count ? siblings[position + 1] : nil }

    private var isRTL: Bool {
        guard let content = chapter.content else { return false }
        var rtl = 0
        var letters = 0
        for scalar in content.unicodeScalars.prefix(400) where scalar.properties.isAlphabetic {
            letters += 1
            if (0x0590...0x08FF).contains(scalar.value) { rtl += 1 }
        }
        return letters > 0 && Double(rtl) / Double(letters) > 0.3
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: lineSpacing + 10) {
                    Text(chapter.title)
                        .font(.system(size: fontSize + 6, weight: .bold, design: font.design))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 6)
                        .id("top")

                    if let content = chapter.content {
                        // Also cleans chapters downloaded before the watermark filter existed.
                        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)
                            .map { TextCleaner.clean(String($0)) }
                            .filter { !$0.isEmpty }
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: fontSize, design: font.design))
                                .lineSpacing(lineSpacing)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        chapterNav
                    } else if isLoading {
                        ProgressView("Downloading…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    } else if let loadError {
                        VStack(spacing: 12) {
                            Text(loadError).foregroundStyle(.red).multilineTextAlignment(.center)
                            Button("Try again") { Task { await load() } }
                                .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    }
                }
                .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .onChange(of: chapter.url) {
                proxy.scrollTo("top", anchor: .top)
            }
        }
        .foregroundStyle(theme.text)
        .background(theme.background.ignoresSafeArea())
        .preferredColorScheme(theme.scheme)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation { hideBars.toggle() } }
        .toolbar(hideBars ? .hidden : .visible, for: .navigationBar)
        .toolbar(hideBars ? .hidden : .visible, for: .bottomBar)
        .statusBarHidden(hideBars)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "textformat.size") }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button { go(to: previous) } label: { Image(systemName: "chevron.left") }
                    .disabled(previous == nil)
                Spacer()
                Text("\(position + 1) / \(siblings.count)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button { go(to: next) } label: { Image(systemName: "chevron.right") }
                    .disabled(next == nil)
            }
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsView().presentationDetents([.medium, .large])
        }
        .task(id: chapter.url) { await open() }
    }

    private var chapterNav: some View {
        HStack {
            Button { go(to: previous) } label: { Label("Previous", systemImage: "chevron.left") }
                .disabled(previous == nil)
            Spacer()
            Button { go(to: next) } label: { Label("Next", systemImage: "chevron.right").labelStyle(.titleAndIcon) }
                .disabled(next == nil)
        }
        .buttonStyle(.bordered)
        .padding(.top, 24)
    }

    private func go(to target: Chapter?) {
        guard let target else { return }
        chapter = target
    }

    @MainActor
    private func open() async {
        chapter.isRead = true
        chapter.novel?.lastReadChapterURL = chapter.url
        try? context.save()

        if chapter.content == nil {
            await load()
        }
        // Read-ahead: quietly fetch the next two chapters.
        let ahead = siblings.dropFirst(position + 1).prefix(2)
        downloads.enqueue(Array(ahead))
    }

    @MainActor
    private func load() async {
        guard let url = URL(string: chapter.url) else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let content = try await Scraper.fetchChapter(url: url)
            chapter.content = content.paragraphs.joined(separator: "\n")
            if chapter.title.isEmpty { chapter.title = content.title }
            try? context.save()
        } catch {
            loadError = error.localizedDescription
        }
    }
}
