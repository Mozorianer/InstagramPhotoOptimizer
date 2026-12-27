import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct MacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Photo Optimizer", id: "main") {
            MainView()
                .environment(delegate.library)
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open …") { delegate.library.open(Files.choose()) }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { Task { await delegate.library.save() } }
                    .keyboardShortcut("s")
                    .disabled(delegate.library.isBusy || delegate.library.finished.isEmpty || delegate.library.allSaved)
            }
        }
        // `Settings` alone is the app's own model.
        SwiftUI.Settings { MacSettingsView().environment(delegate.library) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let library = Library()

    /// Files dropped on the Dock icon or opened from Finder.
    func application(_ application: NSApplication, open urls: [URL]) { library.open(Files.expand(urls)) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) { Workspace.reset() }

    #if DEBUG
    /// CI screenshots: DEMO_DIR points to a folder of sample files.
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        guard let path = ProcessInfo.processInfo.environment["DEMO_DIR"], !path.isEmpty else { return }
        library.open(Files.expand([URL(fileURLWithPath: path)]))
    }
    #endif
}

@MainActor
enum Files {
    static func choose() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie, .folder]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        return panel.runModal() == .OK ? expand(panel.urls) : []
    }

    static func chooseFolder(startingAt folder: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = String(localized: "Choose")
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Replaces folders by the photos and videos in them.
    static func expand(_ urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return [url] }
            let found = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.contentTypeKey],
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants])
            return (found?.allObjects as? [URL] ?? []).filter {
                guard let type = try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
                return type.conforms(to: .image) || type.conforms(to: .movie)
            }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
    }

    /// Files from Finder, or pictures dragged out of Photos or a browser.
    nonisolated static func receive(_ providers: [NSItemProvider], then: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup(), lock = NSLock()
        var found = [URL?](repeating: nil, count: providers.count)
        func finish(_ index: Int, _ url: URL?) {
            lock.withLock { found[index] = url }
            group.leave()
        }
        for (index, provider) in providers.enumerated() {
            group.enter()
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in finish(index, url) }
            } else if let type = [UTType.image, .movie].first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) {
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                    // The file disappears as soon as this closure returns.
                    finish(index, url.flatMap { try? Workspace.export($0, to: Workspace.root.appendingPathComponent("drop/\(UUID().uuidString)")) })
                }
            } else { group.leave() }
        }
        group.notify(queue: .main) { MainActor.assumeIsolated { then(expand(found.compactMap { $0 })) } }
    }

    /// Dragging hands out a copy, because the receiver may move the file away.
    static func drag(_ url: URL?) -> NSItemProvider {
        guard let url, let copy = try? Workspace.export(url, to: Workspace.root.appendingPathComponent("drag/\(UUID().uuidString)"))
        else { return NSItemProvider() }
        return NSItemProvider(object: copy as NSURL)
    }
}
