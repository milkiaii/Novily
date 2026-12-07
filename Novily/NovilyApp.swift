import SwiftData
import SwiftUI

@main
struct NovilyApp: App {
    let container: ModelContainer
    @State private var downloads: DownloadManager

    init() {
        let c = try! ModelContainer(for: Novel.self, Chapter.self)
        container = c
        let manager = DownloadManager()
        manager.context = c.mainContext
        _downloads = State(initialValue: manager)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(downloads)
        }
        .modelContainer(container)
    }
}
