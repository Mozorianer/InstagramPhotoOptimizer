import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PhotoOptimizer

final class LayoutTests: XCTestCase {
    private func layout(_ w: CGFloat, _ h: CGFloat, _ s: Settings, focus: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> Layout {
        Layout.make(source: CGSize(width: w, height: h), settings: s, focus: focus)
    }

    func testAutoKeepsSupportedRatioWithoutCropping() {
        let l = layout(3024, 4032, Settings())
        XCTAssertEqual(l.canvas, CGSize(width: 1440, height: 1920))
        XCTAssertFalse(l.isCropped)
        XCTAssertFalse(l.hasBorder)
    }

    func testRecommendedPixelSizes() {
        var s = Settings()
        for (platform, format, size) in [
            (Platform.instagram, OutputFormat.portrait45, CGSize(width: 1440, height: 1800)),
            (.instagram, .portrait34, CGSize(width: 1440, height: 1920)),
            (.instagram, .square, CGSize(width: 1440, height: 1440)),
            (.instagram, .landscape191, CGSize(width: 1440, height: 754)),
            (.instagram, .landscape169, CGSize(width: 1440, height: 810)),
            (.instagram, .landscape32, CGSize(width: 1440, height: 960)),
            (.instagram, .landscape43, CGSize(width: 1440, height: 1080)),
            (.instagram, .story, CGSize(width: 1080, height: 1920)),
            (.facebook, .portrait45, CGSize(width: 1638, height: 2048)),
            (.pinterest, .pin23, CGSize(width: 2000, height: 3000)),
            (.x, .landscape169, CGSize(width: 4096, height: 2304)),
        ] {
            s.platform = platform
            s.format = format
            XCTAssertEqual(layout(8000, 8000, s).canvas, size, "\(platform) \(format)")
        }
    }

    func testFocusMovesCrop() {
        var s = Settings()
        s.format = .square
        XCTAssertEqual(layout(4000, 3000, s, focus: .zero).crop.minX, 0)
        XCTAssertEqual(layout(4000, 3000, s, focus: CGPoint(x: 1, y: 0)).crop.maxX, 4000)
    }

    func testBorderShowsWholePhoto() {
        var s = Settings()
        s.format = .square
        s.fit = .white
        let l = layout(4000, 3000, s)
        XCTAssertEqual(l.canvas, CGSize(width: 1440, height: 1440))
        XCTAssertEqual(l.content, CGRect(x: 0, y: 180, width: 1440, height: 1080))
        XCTAssertFalse(l.isCropped)
    }

    func testNeverEnlarges() {
        for platform in Platform.allCases {
            for format in platform.formats {
                var s = Settings()
                s.platform = platform
                s.format = format
                let l = layout(300, 200, s)
                XCTAssertLessThanOrEqual(l.canvas.width, 300, "\(platform) \(format)")
                XCTAssertLessThanOrEqual(l.canvas.height, 200, "\(platform) \(format)")
            }
        }
    }

    /// Every format, fit mode and photo shape: arithmetic only, no rendering.
    func testInstagramSizesForEveryShape() {
        for source in [CGSize(width: 4032, height: 3024), CGSize(width: 3024, height: 4032), CGSize(width: 3000, height: 3000), CGSize(width: 9000, height: 2400)] {
            for format in Platform.instagram.formats {
                for fit in FitMode.allCases {
                    let s = Settings(format: format, fit: fit), l = layout(source.width, source.height, s)
                    XCTAssertEqual(l.canvas.width, format == .story ? 1080 : 1440, "\(source) \(format) \(fit)")
                    if let size = Platform.instagram.pixelSize(for: format) { XCTAssertEqual(l.canvas, size) }
                    XCTAssertTrue(CGRect(origin: .zero, size: source).insetBy(dx: -0.01, dy: -0.01).contains(l.crop))
                    XCTAssertTrue(CGRect(origin: .zero, size: l.canvas).contains(l.content))
                    // Compare view and output rely on an undistorted picture.
                    XCTAssertEqual(l.crop.width / l.crop.height, l.content.width / l.content.height, accuracy: 0.01)
                }
            }
        }
    }

    func testVideoSizes() {
        func size(_ w: CGFloat, _ h: CGFloat, _ format: OutputFormat = .auto, _ platform: Platform = .instagram) -> CGSize {
            Layout.make(source: CGSize(width: w, height: h), settings: Settings(platform: platform, format: format),
                        focus: CGPoint(x: 0.5, y: 0.5), kind: .video).canvas
        }
        XCTAssertEqual(size(3840, 2160), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(size(2160, 3840), CGSize(width: 1080, height: 1920))
        XCTAssertEqual(size(3840, 2160, .story), CGSize(width: 1080, height: 1920))
        XCTAssertEqual(size(3840, 2160, .portrait45), CGSize(width: 1080, height: 1350))
        XCTAssertEqual(size(3840, 2160, .square), CGSize(width: 1080, height: 1080))
        XCTAssertEqual(size(1280, 720), CGSize(width: 1280, height: 720))
        XCTAssertEqual(size(3840, 2160, .auto, .original), CGSize(width: 3840, height: 2160))
        for platform in Platform.allCases {
            for format in platform.formats {
                let s = size(3841, 2161, format, platform)
                XCTAssertEqual(Int(s.width) % 2 + Int(s.height) % 2, 0, "\(platform) \(format)")
            }
        }
    }

    func testFormatFallsBackWhenPlatformDoesNotOfferIt() {
        var s = Settings(platform: .bluesky, format: .story)
        s.normalize()
        XCTAssertEqual(s.format, .auto)
    }

    func testSettingsSurviveRestart() {
        let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
        XCTAssertEqual(Settings.load(from: defaults), Settings())
        let s = Settings(platform: .x, format: .square, fit: .blur, compact: true, sharpen: true, keepHDR: true,
                         keepCameraInfo: false, keepLocation: true, autoSave: true)
        s.save(to: defaults)
        XCTAssertEqual(Settings.load(from: defaults), s)
    }
}

final class OptimizerTests: XCTestCase {
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tests-\(UUID().uuidString)")
    private static var photo: URL!

    override class func setUp() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        photo = makePhoto(width: 2800, height: 2100, orientation: 6)
    }

    override class func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// Display P3 photo with fine grain and GPS. Upright view: red top left, green top right, blue bottom left.
    private static func makePhoto(width: Int, height: Int, orientation: Int, grain: CGFloat = 0.35) -> URL {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!.cropped(to: extent)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: grain, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: grain, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: grain, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0.3, y: 0.3, z: 0.3, w: 1)])
        // Stored rotated for orientation 6: upright top left = stored bottom left, upright top right = stored top left.
        let w = CGFloat(width), h = CGFloat(height), side = h / 5
        func patch(_ c: CIColor, _ x: CGFloat, _ y: CGFloat) -> CIImage {
            CIImage(color: c).cropped(to: CGRect(x: x, y: y, width: side, height: side))
        }
        let image = patch(.red, 0, 0).composited(over: patch(.green, 0, h - side))
            .composited(over: patch(.blue, w - side, 0)).composited(over: noise)
        let cg = CIContext().createCGImage(image, from: extent, format: .RGBA8, colorSpace: space)!
        let url = folder.appendingPathComponent("\(UUID().uuidString).jpg")
        let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, cg, [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 52.5, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 13.4, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:01:02 03:04:05"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Test Camera"],
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        return url
    }

    private func run(_ s: Settings, edit: Edit = Edit(), source: URL? = nil) async throws -> OptimizedPhoto {
        try await Optimizer.shared.optimize(source ?? Self.photo, settings: s, edit: edit, name: UUID().uuidString, in: Self.folder)
    }

    private func properties(_ url: URL) -> [CFString: Any] {
        CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil) as! [CFString: Any]
    }

    /// Average colour of a small area; x and y are 0...1 from the top left.
    private func color(_ url: URL, _ x: CGFloat, _ y: CGFloat) -> [Int] {
        let image = CIImage(contentsOf: url)!, e = image.extent
        let r = CGRect(x: e.width * x - 4, y: e.height * (1 - y) - 4, width: 8, height: 8)
        var p = [UInt8](repeating: 0, count: 4)
        CIContext().render(image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)]),
                           toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return p.prefix(3).map(Int.init)
    }

    private func assertColor(_ c: [Int], _ channel: Int, _ message: String, line: UInt = #line) {
        XCTAssertGreaterThan(c[channel], 180, "\(message) \(c)", line: line)
        for i in 0..<3 where i != channel { XCTAssertLessThan(c[i], 110, "\(message) \(c)", line: line) }
    }

    /// One real picture for each kind of limit. All other sizes are covered by the arithmetic in LayoutTests.
    func testOutputMeetsPlatformLimits() async throws {
        for (platform, format) in [(Platform.instagram, OutputFormat.auto), (.instagram, .landscape169), (.x, .auto), (.bluesky, .auto)] {
            let r = try await run(Settings(platform: platform, format: format))
            let label = "\(platform) \(format): \(r.width)x\(r.height) \(r.bytes) B q\(r.quality)"
            let l = platform.limits, p = properties(r.url)
            XCTAssertEqual(p[kCGImagePropertyPixelWidth] as? Int, r.width, label)
            XCTAssertEqual(p[kCGImagePropertyPixelHeight] as? Int, r.height, label)
            XCTAssertTrue((p[kCGImagePropertyProfileName] as? String)?.contains("sRGB") == true, label)
            XCTAssertLessThanOrEqual(r.bytes, l.maxBytes!, label)
            if let m = l.maxBytesPerPixel { XCTAssertLessThanOrEqual(Double(r.bytes), Double(r.width * r.height) * m, label) }
            XCTAssertGreaterThanOrEqual(r.quality, 0.7, label)
        }
    }

    func testOrientationIsAppliedExactlyOnce() async throws {
        let r = try await run(Settings())
        XCTAssertEqual([r.width, r.height], [1440, 1920])
        assertColor(color(r.url, 0.08, 0.06), 0, "top left red")
        assertColor(color(r.url, 0.92, 0.06), 1, "top right green")
        assertColor(color(r.url, 0.08, 0.94), 2, "bottom left blue")
    }

    func testRotation() async throws {
        let r = try await run(Settings(), edit: Edit(turns: 1))
        XCTAssertEqual([r.width, r.height], [1440, 1080])
        assertColor(color(r.url, 0.94, 0.08), 0, "red moves to the top right")
        assertColor(color(r.url, 0.06, 0.08), 2, "blue moves to the top left")
    }

    func testCropPosition() async throws {
        let s = Settings(format: .square)
        let top = try await run(s, edit: Edit(focus: CGPoint(x: 0.5, y: 0)))
        assertColor(color(top.url, 0.08, 0.08), 0, "top crop shows red")
        let bottom = try await run(s, edit: Edit(focus: CGPoint(x: 0.5, y: 1)))
        assertColor(color(bottom.url, 0.08, 0.92), 2, "bottom crop shows blue")
    }

    func testBorderColors() async throws {
        let white = try await run(Settings(format: .square, fit: .white))
        XCTAssertTrue(color(white.url, 0.03, 0.5).allSatisfy { $0 > 250 })
        let black = try await run(Settings(format: .square, fit: .black))
        XCTAssertTrue(color(black.url, 0.03, 0.5).allSatisfy { $0 < 5 })
        let blur = try await run(Settings(format: .square, fit: .blur))
        XCTAssertFalse(color(blur.url, 0.03, 0.5).allSatisfy { $0 > 250 || $0 < 5 })
    }

    func testCompactSetting() async throws {
        let normal = try await run(Settings())
        let small = try await run(Settings(compact: true))
        XCTAssertLessThanOrEqual(small.bytes, 1_600_000)
        XCTAssertLessThan(small.bytes, normal.bytes)
    }

    func testSharpenChangesPicture() async throws {
        let a = try await run(Settings()), b = try await run(Settings(sharpen: true))
        XCTAssertNotEqual(try Data(contentsOf: a.url), try Data(contentsOf: b.url))
        XCTAssertEqual([a.width, a.height], [b.width, b.height])
    }

    func testMetadataSettings() async throws {
        let standard = properties(try await run(Settings()).url)
        XCTAssertNil(standard[kCGImagePropertyGPSDictionary])
        XCTAssertEqual((standard[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String,
                       "2026:01:02 03:04:05")
        XCTAssertEqual((standard[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String, "Test Camera")

        let located = properties(try await run(Settings(keepCameraInfo: false, keepLocation: true)).url)
        XCTAssertNotNil(located[kCGImagePropertyGPSDictionary])
        XCTAssertNil((located[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel])
        XCTAssertNil((located[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal])
    }

    func testHDR() async throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("needs iOS 18") }
        let extent = CGRect(x: 0, y: 0, width: 2000, height: 2500)
        let sdr = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: extent)
        let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        let bright = CIImage(color: CIColor(red: 3, green: 3, blue: 3, colorSpace: space)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 1000, height: 2500))
        let url = Self.folder.appendingPathComponent("hdr.heic")
        try CIContext().heifRepresentation(of: sdr, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!,
                                           options: [.hdrImage: bright.composited(over: sdr)])!.write(to: url)
        func hasGainMap(_ u: URL) -> Bool {
            let s = CGImageSourceCreateWithURL(u as CFURL, nil)!
            return CGImageSourceCopyAuxiliaryDataInfoAtIndex(s, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil
                || CGImageSourceCopyAuxiliaryDataInfoAtIndex(s, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
        }
        XCTAssertTrue(hasGainMap(url), "test photo must be HDR")
        let on = try await run(Settings(keepHDR: true), source: url)
        XCTAssertTrue(on.isHDR)
        XCTAssertTrue(hasGainMap(on.url))
        XCTAssertEqual([on.width, on.height], [1440, 1800])
        let off = try await run(Settings(), source: url)
        XCTAssertFalse(off.isHDR)
        XCTAssertFalse(hasGainMap(off.url))
    }

    func testUnreadableFileFails() async {
        let url = Self.folder.appendingPathComponent("broken.jpg")
        try? Data("not a photo".utf8).write(to: url)
        do {
            _ = try await run(Settings(), source: url)
            XCTFail("must throw")
        } catch { XCTAssertTrue(error is OptimizerError) }
    }
}
