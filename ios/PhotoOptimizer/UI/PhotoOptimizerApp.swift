import SwiftUI

@main
struct PhotoOptimizerApp: App {
    @State private var library = Library()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(library)
                .onOpenURL { library.open($0) }
                #if DEBUG
                .task { loadDemo() }
                #endif
        }
    }

    #if DEBUG
    /// CI screenshots: DEMO_DIR points to a folder of sample photos.
    private func loadDemo() {
        guard let path = ProcessInfo.processInfo.environment["DEMO_DIR"] else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)) ?? []
        files.sorted { $0.path < $1.path }.forEach(library.open)
    }
    #endif
}
