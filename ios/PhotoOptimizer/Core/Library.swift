import CoreTransferable
import Observation
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Copies the untouched original (HEIC, RAW, ...) out of the picker without loading it into memory.
struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { PickedFile(url: try Workspace.importCopy(of: $0.file)) }
        FileRepresentation(importedContentType: .movie) { PickedFile(url: try Workspace.importCopy(of: $0.file)) }
    }
}

enum Workspace {
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent("work", isDirectory: true)
    static let originals = root.appendingPathComponent("originals", isDirectory: true)
    static let results = root.appendingPathComponent("results", isDirectory: true)

    static func reset() { try? FileManager.default.removeItem(at: root) }

    static func importCopy(of url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        let copy = originals.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }
}

/// A photo or video on the home screen.
struct Photo: Identifiable {
    let id = UUID()
    let source: URL
    let sourceSize: CGSize
    let sourceBytes: Int
    let number: Int
    var kind = MediaKind.photo
    /// Seconds, videos only.
    var duration = 0.0
    /// 0...1 while a video is being encoded.
    var progress = 0.0
    var edit = Edit()
    var result: OptimizedPhoto?
    var thumbnail: UIImage?
    var error: String?
    var isSaved = false

    var isDone: Bool { result != nil || error != nil }

    var turnedSize: CGSize {
        edit.turns % 2 == 0 ? sourceSize : CGSize(width: sourceSize.height, height: sourceSize.width)
    }

    func layout(_ settings: Settings) -> Layout {
        Layout.make(source: turnedSize, settings: settings, focus: edit.focus, kind: kind)
    }
}

@MainActor @Observable
final class Library {
    var photos: [Photo] = []
    var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            if !settings.rendersSame(as: oldValue) { rerender() }
        }
    }
    private(set) var importing = 0
    private(set) var isSaving = false
    var message: String?

    private var work: Task<Void, Never>?
    private var nextNumber = 1

    init() {
        settings = .load()
        Workspace.reset()
    }

    var finished: [OptimizedPhoto] { photos.compactMap(\.result) }
    var pending: Int { photos.count { !$0.isDone } }
    var isBusy: Bool { importing > 0 || pending > 0 }
    var allSaved: Bool { !finished.isEmpty && photos.allSatisfy { $0.result == nil || $0.isSaved } }
    /// Crop/border only matters if at least one photo does not already have the target shape.
    var needsFitChoice: Bool {
        photos.contains { let l = $0.layout(settings); return l.isCropped || l.hasBorder }
    }

    // MARK: Import

    func add(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        importing += items.count
        var failed = 0
        for item in items {
            if let file = try? await item.loadTransferable(type: PickedFile.self), await append(file.url) {} else { failed += 1 }
            importing -= 1
        }
        finishImport(failed: failed)
    }

    /// Photos and videos handed over by another app or Files.
    func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        let copy = try? Workspace.importCopy(of: url)
        if scoped { url.stopAccessingSecurityScopedResource() }
        importing += 1
        Task {
            var ok = false
            if let copy { ok = await append(copy) }
            importing -= 1
            finishImport(failed: ok ? 0 : 1)
        }
    }

    private func append(_ url: URL) async -> Bool {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if let size = Thumbnail.size(of: url) {
            photos.append(Photo(source: url, sourceSize: size, sourceBytes: bytes, number: nextNumber))
        } else if let video = await VideoInfo.load(url) {
            photos.append(Photo(source: url, sourceSize: video.size, sourceBytes: bytes, number: nextNumber,
                                kind: .video, duration: video.duration))
        } else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        nextNumber += 1
        startWork()
        return true
    }

    private func finishImport(failed: Int) {
        if failed > 0 { message = String(localized: "\(failed) files could not be loaded.") }
        startWork()
    }

    func remove(_ id: Photo.ID) {
        guard let photo = photos.first(where: { $0.id == id }) else { return }
        photos.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: photo.source)
        if let url = photo.result?.url { try? FileManager.default.removeItem(at: url) }
    }

    func removeAll() {
        work?.cancel()
        work = nil
        UIApplication.shared.isIdleTimerDisabled = false
        photos = []
        nextNumber = 1
        Workspace.reset()
    }

    // MARK: Optimize

    func update(_ id: Photo.ID, _ change: (inout Edit) -> Void) {
        guard let i = photos.firstIndex(where: { $0.id == id }) else { return }
        let before = photos[i].edit
        change(&photos[i].edit)
        guard photos[i].edit != before else { return }
        invalidate(i)
        restartWork()
    }

    private func rerender() {
        photos.indices.forEach(invalidate)
        restartWork()
    }

    private func invalidate(_ i: Int) {
        // The old thumbnail stays visible until the new one is ready.
        if let url = photos[i].result?.url { try? FileManager.default.removeItem(at: url) }
        photos[i].result = nil
        photos[i].error = nil
        photos[i].isSaved = false
        photos[i].progress = 0
    }

    private func restartWork() {
        work?.cancel()
        work = nil
        startWork()
    }

    private func startWork() {
        guard work == nil else { return }
        work = Task { [weak self] in
            // Lets several quick taps collapse into one run.
            try? await Task.sleep(for: .milliseconds(120))
            await self?.run()
        }
    }

    private func setProgress(_ value: Double, of id: Photo.ID) {
        guard let i = photos.firstIndex(where: { $0.id == id }), !photos[i].isDone else { return }
        photos[i].progress = value
    }

    private func run() async {
        // Videos take a while; the screen must not lock meanwhile.
        UIApplication.shared.isIdleTimerDisabled = true
        while !Task.isCancelled, let photo = photos.first(where: { !$0.isDone }) {
            let settings = settings
            let name = String(format: "%@-%03d-%@", settings.platform.rawValue, photo.number, String(UUID().uuidString.prefix(4)))
            var output: OptimizedPhoto?
            var thumbnail: UIImage?
            var failure: String?
            do {
                let result: OptimizedPhoto
                if photo.kind == .video {
                    result = try await Optimizer.shared.optimizeVideo(
                        photo.source, settings: settings, edit: photo.edit, name: name, in: Workspace.results
                    ) { [weak self] value in
                        Task { @MainActor in self?.setProgress(value, of: photo.id) }
                    }
                    thumbnail = await VideoInfo.frame(of: result.url, at: 0, maxPixel: 700).map { UIImage(cgImage: $0) }
                } else {
                    result = try await Optimizer.shared.optimize(photo.source, settings: settings, edit: photo.edit,
                                                                 name: name, in: Workspace.results)
                    thumbnail = await Task.detached { Thumbnail.make(result.url, maxPixel: 700).map { UIImage(cgImage: $0) } }.value
                }
                output = result
            } catch {
                // iOS stops the graphics chip for apps in the background. Try again once the app is visible.
                if !Task.isCancelled, UIApplication.shared.applicationState != .active {
                    while !Task.isCancelled, UIApplication.shared.applicationState != .active {
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    continue
                }
                failure = error.localizedDescription
            }
            // Settings changed, or the photo was removed, while this one was rendering.
            guard !Task.isCancelled, let i = photos.firstIndex(where: { $0.id == photo.id }) else {
                if let output { try? FileManager.default.removeItem(at: output.url) }
                if Task.isCancelled { return }
                continue
            }
            photos[i].result = output
            photos[i].thumbnail = thumbnail
            photos[i].error = failure
        }
        guard !Task.isCancelled else { return }
        work = nil
        UIApplication.shared.isIdleTimerDisabled = false
        if settings.autoSave, importing == 0, !allSaved { await save() }
    }

    // MARK: Save

    func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            message = String(localized: "Please allow access to Photos in Settings to save your photos.")
            return
        }
        var failed = 0
        for photo in photos where !photo.isSaved {
            guard let result = photo.result else { continue }
            let type: PHAssetResourceType = photo.kind == .video ? .video : .photo
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    // The file is added as is; UIImage-based saving would compress it a second time.
                    PHAssetCreationRequest.forAsset().addResource(with: type, fileURL: result.url, options: nil)
                }
                if let i = photos.firstIndex(where: { $0.id == photo.id && $0.result == result }) { photos[i].isSaved = true }
            } catch {
                failed += 1
            }
        }
        if failed > 0 { message = String(localized: "\(failed) files could not be saved.") }
    }
}
