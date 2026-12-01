import SwiftUI

enum ReaderTheme: String, CaseIterable, Identifiable {
    case system, light, sepia, dark, black

    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    var background: Color {
        switch self {
        case .system: return Color(.systemBackground)
        case .light: return .white
        case .sepia: return Color(red: 0.957, green: 0.925, blue: 0.847)
        case .dark: return Color(red: 0.11, green: 0.11, blue: 0.118)
        case .black: return .black
        }
    }

    var text: Color {
        switch self {
        case .system: return .primary
        case .light: return Color(red: 0.11, green: 0.11, blue: 0.118)
        case .sepia: return Color(red: 0.357, green: 0.275, blue: 0.212)
        case .dark: return Color(red: 0.9, green: 0.9, blue: 0.91)
        case .black: return Color(red: 0.82, green: 0.82, blue: 0.82)
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light, .sepia: return .light
        case .dark, .black: return .dark
        }
    }
}

enum ReaderFont: String, CaseIterable, Identifiable {
    case system, serif, rounded, mono

    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    var design: Font.Design {
        switch self {
        case .system: return .default
        case .serif: return .serif
        case .rounded: return .rounded
        case .mono: return .monospaced
        }
    }
}

struct ReaderSettingsView: View {
    @AppStorage("reader.fontSize") private var fontSize = 19.0
    @AppStorage("reader.lineSpacing") private var lineSpacing = 8.0
    @AppStorage("reader.font") private var fontRaw = ReaderFont.system.rawValue
    @AppStorage("reader.theme") private var themeRaw = ReaderTheme.system.rawValue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Text size") {
                    HStack {
                        Image(systemName: "textformat.size.smaller")
                        Slider(value: $fontSize, in: 13...36, step: 1)
                        Image(systemName: "textformat.size.larger")
                    }
                    Text("Preview text — \(Int(fontSize)) pt")
                        .font(.system(size: fontSize,
                                      design: (ReaderFont(rawValue: fontRaw) ?? .system).design))
                }

                Section("Line spacing") {
                    Slider(value: $lineSpacing, in: 0...24, step: 1)
                }

                Section("Font") {
                    Picker("Font", selection: $fontRaw) {
                        ForEach(ReaderFont.allCases) { f in
                            Text(f.title).tag(f.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Theme") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(ReaderTheme.allCases) { t in
                                Button {
                                    themeRaw = t.rawValue
                                } label: {
                                    VStack(spacing: 6) {
                                        Circle()
                                            .fill(t.background)
                                            .frame(width: 44, height: 44)
                                            .overlay(Text("Aa").font(.footnote.bold()).foregroundStyle(t.text))
                                            .overlay(
                                                Circle().stroke(themeRaw == t.rawValue ? Color.accentColor : Color.gray.opacity(0.4),
                                                                lineWidth: themeRaw == t.rawValue ? 3 : 1)
                                            )
                                        Text(t.title).font(.caption2).foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Reading")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
