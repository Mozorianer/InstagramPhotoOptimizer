import AVFoundation
import XCTest
@testable import PhotoOptimizer

final class VideoTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("video-tests-\(UUID().uuidString)")

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// wide.mov: 1280 x 720, H.264, red top left, blue bottom right, GPS. hlg-portrait.mov: sideways HEVC HLG, light grey.
    private func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).mov")
    }

    private func run(_ name: String, _ settings: Settings, edit: Edit = Edit()) async throws -> (OptimizedPhoto, VideoInfo, AVURLAsset) {
        let r = try await Optimizer.shared.optimizeVideo(fixture(name), settings: settings, edit: edit,
                                                         name: UUID().uuidString, in: folder) { _ in }
        let loaded = await VideoInfo.load(r.url)
        let info = try XCTUnwrap(loaded)
        print("RESULT \(name) \(settings.format) \(r.width)x\(r.height) \(r.bytes) B \(info.fps) fps copy=\(r.isCopy)")
        XCTAssertEqual(info.size, CGSize(width: r.width, height: r.height))
        return (r, info, AVURLAsset(url: r.url))
    }

    private func pixel(_ url: URL, _ x: CGFloat, _ y: CGFloat) async throws -> [Int] {
        let frame = await VideoInfo.frame(of: url, at: 0.5, maxPixel: 4096)
        let image = try XCTUnwrap(frame)
        let part = try XCTUnwrap(image.cropping(to: CGRect(x: CGFloat(image.width) * x, y: CGFloat(image.height) * y, width: 1, height: 1)))
        var p = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return p.prefix(3).map(Int.init)
    }

    func testIdealVideoIsCopiedWithoutLocation() async throws {
        let (r, info, asset) = try await run("wide", Settings())
        XCTAssertTrue(r.isCopy)
        XCTAssertEqual(info.codec, kCMVideoCodecType_H264)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1)
        let metadata = try await asset.load(.commonMetadata)
        XCTAssertTrue(AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierLocation).isEmpty)
        XCTAssertNil(try Data(contentsOf: r.url).range(of: Data("+52.5".utf8)))
    }

    func testStoryWithBorderIsEncodedUpright() async throws {
        let (r, info, asset) = try await run("wide", Settings(format: .story, fit: .black))
        XCTAssertFalse(r.isCopy)
        XCTAssertEqual(info.codec, kCMVideoCodecType_H264)
        XCTAssertEqual(info.fps, 30, accuracy: 0.5)
        XCTAssertEqual(info.duration, 2, accuracy: 0.1)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1)
        let border = try await pixel(r.url, 0.5, 0.05)
        XCTAssertTrue(border.allSatisfy { $0 < 12 }, "\(border)")
        let red = try await pixel(r.url, 0.05, 0.38)
        XCTAssertTrue(red[0] > 180 && red[1] < 80 && red[2] < 80, "\(red)")
        XCTAssertNil(try Data(contentsOf: r.url).range(of: Data("+52.5".utf8)))
    }

    func testRotationAndCrop() async throws {
        let (r, _, _) = try await run("wide", Settings(format: .square), edit: Edit(turns: 2, focus: .zero))
        XCTAssertEqual(r.width, r.height)
        let corner = try await pixel(r.url, 0.05, 0.05)
        XCTAssertTrue(corner[2] > 180 && corner[0] < 80, "blue moves to the top left: \(corner)")
    }

    func testHDRPortraitBecomesStandardRange() async throws {
        let (r, info, _) = try await run("hlg-portrait", Settings())
        XCTAssertEqual([r.width, r.height], [1080, 1920])
        XCTAssertFalse(info.isHDR)
        XCTAssertEqual(info.fps, 60, accuracy: 1)
        let grey = try await pixel(r.url, 0.5, 0.5)
        // iOS's own conversion of the source is the reference.
        let reference = try await pixel(fixture("hlg-portrait"), 0.5, 0.5)
        print("RESULT HLG 75 % became", grey, "reference", reference)
        XCTAssertTrue(grey.allSatisfy { $0 > 150 }, "too dark: \(grey)")
        XCTAssertLessThan(grey.max()! - grey.min()!, 12, "colour cast: \(grey)")
    }

    func testBitrateRespectsByteLimit() {
        let info = VideoInfo(size: CGSize(width: 1920, height: 1080), duration: 600, fps: 30, bitrate: 50_000_000,
                             codec: kCMVideoCodecType_HEVC, isHDR: false)
        let rate = Optimizer.videoBitrate(canvas: info.size, fps: 30, info: info, settings: Settings(platform: .bluesky))
        XCTAssertLessThan(rate * 600 / 8, 300_000_000)
        XCTAssertLessThanOrEqual(Optimizer.videoBitrate(canvas: info.size, fps: 60, info: info, settings: Settings()), 25_000_000)
    }

    /// squeezed.mov stores 480 x 360 pixels that are shown as 640 x 360, with a white square in the middle.
    func testNonSquarePixelsKeepTheirShape() async throws {
        let (r, info, _) = try await run("squeezed", Settings(format: .landscape169))
        XCTAssertFalse(r.isCopy)
        XCTAssertTrue(info.hasSquarePixels)
        XCTAssertEqual([r.width, r.height], [640, 360])
        // The square covers 260...380 x 120...240.
        for (x, y, white) in [(0.42, 0.5, true), (0.58, 0.5, true), (0.39, 0.5, false), (0.61, 0.5, false), (0.5, 0.36, true), (0.5, 0.31, false)] {
            let value = try await pixel(r.url, x, y)[1]
            XCTAssertEqual(value > 128, white, "\(x) \(y): \(value)")
        }
    }

    func testCancelStopsEncoding() async throws {
        let source = fixture("hlg-portrait"), folder = folder
        let task = Task {
            try await Optimizer.shared.optimizeVideo(source, settings: Settings(), edit: Edit(), name: "cancel", in: folder) { _ in }
        }
        try await Task.sleep(for: .milliseconds(80))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("must be cancelled")
        } catch {}
    }
}
