import SwiftUI

/// The four Kindle page colors.
enum ReaderTheme: String, CaseIterable, Identifiable {
    case white, cream, green, black

    var id: String { rawValue }

    var title: String {
        switch self {
        case .white: return "White"
        case .cream: return "Cream"
        case .green: return "Green"
        case .black: return "Black"
        }
    }

    var background: Color {
        switch self {
        case .white: return .white
        case .cream: return Color(red: 0.98, green: 0.94, blue: 0.85)
        case .green: return Color(red: 0.78, green: 0.90, blue: 0.84)
        case .black: return .black
        }
    }

    var text: Color {
        switch self {
        case .white: return Color(red: 0.10, green: 0.10, blue: 0.11)
        case .cream: return Color(red: 0.23, green: 0.18, blue: 0.12)
        case .green: return Color(red: 0.12, green: 0.18, blue: 0.15)
        case .black: return Color(red: 0.80, green: 0.80, blue: 0.80)
        }
    }

    var isDark: Bool { self == .black }

    /// With "Update Page Using System Theme" on, dark mode always reads on black and
    /// light mode never does; the chosen light color is kept.
    static func resolved(selected: ReaderTheme, followSystem: Bool, systemIsDark: Bool) -> ReaderTheme {
        guard followSystem else { return selected }
        if systemIsDark { return .black }
        return selected == .black ? .white : selected
    }
}

enum ReaderFont: String, CaseIterable, Identifiable {
    case system, serif, georgia, palatino, charter, iowan, geeza, damascus, alNile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Publisher Default"
        case .serif: return "New York"
        case .georgia: return "Georgia"
        case .palatino: return "Palatino"
        case .charter: return "Charter"
        case .iowan: return "Iowan Old Style"
        case .geeza: return "Geeza Pro (Arabic)"
        case .damascus: return "Damascus (Arabic)"
        case .alNile: return "Al Nile (Arabic)"
        }
    }

    private var postScriptName: String? {
        switch self {
        case .georgia: return "Georgia"
        case .palatino: return "Palatino-Roman"
        case .charter: return "Charter-Roman"
        case .iowan: return "IowanOldStyle-Roman"
        case .geeza: return "GeezaPro"
        case .damascus: return "Damascus"
        case .alNile: return "AlNile"
        case .system, .serif: return nil
        }
    }

    func font(size: CGFloat) -> Font {
        if let name = postScriptName { return .custom(name, size: size) }
        return .system(size: size, design: self == .serif ? .serif : .default)
    }
}

struct ReaderPreset: Identifiable {
    let id: String
    let name: String
    let font: ReaderFont
    let size: Double
    let lineSpacing: Double
    let margin: Double
    let theme: ReaderTheme

    static let all = [
        ReaderPreset(id: "original", name: "Original", font: .system, size: 20, lineSpacing: 8, margin: 20, theme: .white),
        ReaderPreset(id: "paper", name: "Paper", font: .georgia, size: 21, lineSpacing: 10, margin: 24, theme: .cream),
        ReaderPreset(id: "forest", name: "Forest", font: .palatino, size: 21, lineSpacing: 10, margin: 24, theme: .green),
        ReaderPreset(id: "night", name: "Night", font: .system, size: 20, lineSpacing: 8, margin: 20, theme: .black)
    ]
}

struct ReaderSettingsView: View {
    @AppStorage("reader.fontSize") private var fontSize = 20.0
    @AppStorage("reader.lineSpacing") private var lineSpacing = 8.0
    @AppStorage("reader.margin") private var margin = 20.0
    @AppStorage("reader.font") private var fontRaw = ReaderFont.system.rawValue
    @AppStorage("reader.theme") private var themeRaw = ReaderTheme.white.rawValue
    @AppStorage("reader.followSystem") private var followSystem = true
    @AppStorage("reader.keepAwake") private var keepAwake = false
    @AppStorage("reader.readAhead") private var readAhead = 2

    @State private var tab = Tab.font

    enum Tab: String, CaseIterable, Identifiable {
        case font = "Font", layout = "Layout", themes = "Themes", more = "More"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch tab {
                    case .font: fontTab
                    case .layout: layoutTab
                    case .themes: themesTab
                    case .more: moreTab
                    }
                }
                .padding(20)
            }
        }
        .presentationDragIndicator(.visible)
    }

    // MARK: - Tabs

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases) { t in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { tab = t }
                } label: {
                    VStack(spacing: 10) {
                        Text(t.rawValue)
                            .font(.body)
                            .foregroundStyle(tab == t ? Color.accentColor : Color.primary)
                        Rectangle()
                            .fill(tab == t ? Color.accentColor : Color.clear)
                            .frame(height: 2)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 22)
    }

    private var fontTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "textformat.size.smaller")
                Slider(value: $fontSize, in: 14...36, step: 1)
                Image(systemName: "textformat.size.larger")
            }

            VStack(spacing: 0) {
                ForEach(ReaderFont.allCases) { f in
                    Button {
                        fontRaw = f.rawValue
                    } label: {
                        HStack {
                            Text(f.title)
                                .font(f.font(size: 19))
                            Spacer()
                            if fontRaw == f.rawValue {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }

    private var layoutTab: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Page Colour").font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 18) {
                ForEach(ReaderTheme.allCases) { t in
                    Button {
                        themeRaw = t.rawValue
                    } label: {
                        Circle()
                            .fill(t.background)
                            .frame(width: 44, height: 44)
                            .overlay(Circle().stroke(Color.gray.opacity(0.4), lineWidth: 1))
                            .overlay {
                                if themeRaw == t.rawValue {
                                    Circle().stroke(Color.accentColor, lineWidth: 3).padding(-4)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t.title)
                }
            }
            .padding(.leading, 4)

            Button {
                followSystem.toggle()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: followSystem ? "checkmark.square.fill" : "square")
                        .font(.title3)
                        .foregroundStyle(followSystem ? Color.accentColor : Color.secondary)
                    Text("Update Page Using System Theme")
                        .font(.subheadline)
                        .foregroundStyle(Color.primary)
                }
            }
            .buttonStyle(.plain)

            Divider()

            Text("Margins").font(.subheadline).foregroundStyle(.secondary)
            Picker("Margins", selection: $margin) {
                Text("Narrow").tag(12.0)
                Text("Medium").tag(20.0)
                Text("Wide").tag(32.0)
            }
            .pickerStyle(.segmented)

            Text("Line spacing").font(.subheadline).foregroundStyle(.secondary)
            Picker("Line spacing", selection: $lineSpacing) {
                Text("Compact").tag(4.0)
                Text("Normal").tag(8.0)
                Text("Relaxed").tag(14.0)
            }
            .pickerStyle(.segmented)
        }
    }

    private var themesTab: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
            ForEach(ReaderPreset.all) { preset in
                Button {
                    fontRaw = preset.font.rawValue
                    fontSize = preset.size
                    lineSpacing = preset.lineSpacing
                    margin = preset.margin
                    themeRaw = preset.theme.rawValue
                } label: {
                    VStack(spacing: 6) {
                        Text("Aa")
                            .font(preset.font.font(size: 30))
                        Text(preset.name)
                            .font(.footnote)
                    }
                    .foregroundStyle(preset.theme.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(preset.theme.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.gray.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var moreTab: some View {
        VStack(alignment: .leading, spacing: 20) {
            Toggle("Keep screen on while reading", isOn: $keepAwake)

            VStack(alignment: .leading, spacing: 8) {
                Text("Download ahead").font(.subheadline).foregroundStyle(.secondary)
                Picker("Download ahead", selection: $readAhead) {
                    Text("Off").tag(0)
                    Text("2").tag(2)
                    Text("5").tag(5)
                    Text("10").tag(10)
                }
                .pickerStyle(.segmented)
                Text("Chapters fetched in the background while you read.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button("Reset reading settings", role: .destructive) {
                fontSize = 20
                lineSpacing = 8
                margin = 20
                fontRaw = ReaderFont.system.rawValue
                themeRaw = ReaderTheme.white.rawValue
                followSystem = true
                keepAwake = false
                readAhead = 2
            }
        }
    }
}
