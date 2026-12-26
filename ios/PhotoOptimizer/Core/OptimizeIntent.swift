import AppIntents
import Foundation

extension Platform: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "App"
    static let caseDisplayRepresentations: [Platform: DisplayRepresentation] = [
        .instagram: "Instagram", .threads: "Threads", .facebook: "Facebook", .x: "X", .tiktok: "TikTok",
        .linkedin: "LinkedIn", .pinterest: "Pinterest", .snapchat: "Snapchat", .whatsapp: "WhatsApp",
        .bluesky: "Bluesky", .original: "Original size",
    ]
}

/// Lets Shortcuts optimize photos without opening the app, e.g. from the share sheet or an automation.
struct OptimizePhotosIntent: AppIntent {
    static let title: LocalizedStringResource = "Optimize Photos"
    static let description = IntentDescription("Prepares photos for upload using the settings from the app.")

    @Parameter(title: "Photos", supportedTypeIdentifiers: ["public.image"])
    var photos: [IntentFile]

    @Parameter(title: "App", default: .instagram)
    var platform: Platform

    static var parameterSummary: some ParameterSummary {
        Summary("Optimize \(\.$photos) for \(\.$platform)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        var settings = Settings.load()
        settings.platform = platform
        settings.normalize()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("intent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var results: [IntentFile] = []
        for (index, photo) in photos.enumerated() {
            let input = folder.appendingPathComponent("input-\(index)")
            try photo.data.write(to: input)
            defer { try? FileManager.default.removeItem(at: input) }
            let output = try await Optimizer.shared.optimize(
                input, settings: settings, edit: Edit(), name: "\(platform.rawValue)-\(index + 1)", in: folder)
            results.append(IntentFile(fileURL: output.url, filename: output.url.lastPathComponent, type: .jpeg))
        }
        return .result(value: results)
    }
}
