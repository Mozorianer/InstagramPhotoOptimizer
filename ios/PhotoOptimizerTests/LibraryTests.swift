import UIKit
import XCTest
@testable import PhotoOptimizer

/// Needs UIKit and therefore the simulator. Everything else also runs natively, see Package.swift.
final class LibraryTests: XCTestCase {
    /// 1600 x 2134, close to 3:4.
    private func makePhoto() throws -> URL {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 2134), format: format).jpegData(withCompressionQuality: 0.9) {
            UIColor.systemTeal.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 1600, height: 2134))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        try data.write(to: url)
        return url
    }

    @MainActor func testLibraryBatchAndSettingsChange() async throws {
        let photo = try makePhoto()
        defer { try? FileManager.default.removeItem(at: photo) }
        let library = Library()
        library.settings = Settings()
        library.open(photo)
        library.open(photo)
        try await wait(library)
        XCTAssertEqual(library.finished.map(\.width), [1440, 1440])
        library.settings.format = .story
        XCTAssertEqual(library.pending, 2)
        try await wait(library)
        XCTAssertEqual(library.finished.map(\.height), [1920, 1920])
        XCTAssertEqual(library.finished.map(\.width), [1080, 1080])
        library.update(library.photos[0].id) { $0.turns = 1 }
        XCTAssertEqual(library.pending, 1, "only the edited photo is rendered again")
        try await wait(library)
        library.remove(library.photos[0].id)
        XCTAssertEqual(library.photos.count, 1)
        library.removeAll()
        library.settings = Settings()
    }

    @MainActor private func wait(_ library: Library) async throws {
        for _ in 0..<300 where library.isBusy { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(library.isBusy)
    }
}
