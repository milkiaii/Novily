import SwiftUI

struct RootView: View {
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }
            LibraryView()
                .tabItem { Label("Library", systemImage: "books.vertical.fill") }
            MoreView()
                .tabItem { Label("More", systemImage: "ellipsis") }
        }
        .modifier(MinimizeTabBar())
        .tint(Ink.accent)
        .preferredColorScheme(Appearance(rawValue: appearance)?.scheme)
    }
}

struct MoreView: View {
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        ForEach(Appearance.allCases) { option in
                            Text(option.title).tag(option.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                    Text("Novily reads web novels you add by link and keeps the text on this device, without ads or popups.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("More")
        }
    }
}
