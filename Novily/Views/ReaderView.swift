import SwiftData
import SwiftUI

struct ReaderView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var systemScheme
    @Environment(DownloadManager.self) private var downloads
    @State var chapter: Chapter

    @AppStorage("reader.fontSize") private var fontSize = 20.0
    @AppStorage("reader.lineSpacing") private var lineSpacing = 8.0
    @AppStorage("reader.margin") private var margin = 20.0
    @AppStorage("reader.font") private var fontRaw = ReaderFont.system.rawValue
    @AppStorage("reader.theme") private var themeRaw = ReaderTheme.white.rawValue
    @AppStorage("reader.followSystem") private var followSystem = true
    @AppStorage("reader.keepAwake") private var keepAwake = false
    @AppStorage("reader.readAhead") private var readAhead = 2

    @State private var showSettings = false
    @State private var hideBars = false
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var sliderValue = 1.0

    private var theme: ReaderTheme {
        ReaderTheme.resolved(selected: ReaderTheme(rawValue: themeRaw) ?? .white,
                             followSystem: followSystem,
                             systemIsDark: systemScheme == .dark)
    }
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
                LazyVStack(alignment: .leading, spacing: lineSpacing + 12) {
                    Text(chapter.title)
                        .font(font.font(size: fontSize + 6))
                        .fontWeight(.bold)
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
                                .font(font.font(size: fontSize))
                                .lineSpacing(lineSpacing)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if isLoading {
                        ProgressView("Downloading…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    } else if let loadError {
                        VStack(spacing: 12) {
                            Text(loadError).foregroundStyle(.red).multilineTextAlignment(.center)
                            Button("Try again") { Task { await load() } }
                                .glassCapsuleLabel(prominent: true)
                                .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    }
                }
                .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
                .padding(.horizontal, margin)
                .padding(.top, 12)
                .padding(.bottom, 130)
            }
            .onChange(of: chapter.url) {
                proxy.scrollTo("top", anchor: .top)
                sliderValue = Double(position + 1)
            }
        }
        .foregroundStyle(theme.text)
        .background(theme.background.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { withAnimation { hideBars.toggle() } }
        .navigationTitle(chapter.novel?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(hideBars ? .hidden : .visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbarBackground(theme.background, for: .navigationBar)
        .toolbarColorScheme(theme.isDark ? .dark : .light, for: .navigationBar)
        .statusBarHidden(hideBars)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "textformat.size") }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !hideBars { footer }
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsView()
                .presentationDetents([.fraction(0.55), .large])
        }
        .task(id: chapter.url) { await open() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            sliderValue = Double(position + 1)
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Button { go(to: previous) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 36, height: 36)
            }
            .disabled(previous == nil)

            VStack(spacing: 2) {
                Slider(value: $sliderValue, in: 1...Double(max(siblings.count, 2)), step: 1) { editing in
                    if !editing { jump(to: Int(sliderValue)) }
                }
                .disabled(siblings.count < 2)
                Text("Chapter \(Int(sliderValue)) of \(siblings.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Button { go(to: next) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 36, height: 36)
            }
            .disabled(next == nil)
        }
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassSurface(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    // MARK: - Actions

    private func go(to target: Chapter?) {
        guard let target else { return }
        chapter = target
    }

    private func jump(to number: Int) {
        let all = siblings
        guard all.indices.contains(number - 1), all[number - 1].url != chapter.url else { return }
        chapter = all[number - 1]
    }

    @MainActor
    private func open() async {
        chapter.isRead = true
        chapter.novel?.lastReadChapterURL = chapter.url
        chapter.novel?.lastReadAt = Date()
        try? context.save()

        if chapter.content == nil {
            await load()
        }
        // Read-ahead: quietly fetch the next few chapters.
        if readAhead > 0 {
            let ahead = siblings.dropFirst(position + 1).prefix(readAhead)
            downloads.enqueue(Array(ahead))
        }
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
