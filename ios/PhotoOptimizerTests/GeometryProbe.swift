import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PhotoOptimizer

/// Temporary: measures real output against the source.
final class GeometryProbe: XCTestCase {
    /// Grey picture with a big white circle in the centre and fine stripes.
    private func circle(_ w: Int, _ h: Int, type: UTType, dpiX: Int = 72, dpiY: Int = 72, orientation: Int = 1) throws -> URL {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(gray: 0.2, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let d = CGFloat(min(w, h)) * 0.6
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fillEllipse(in: CGRect(x: (CGFloat(w) - d) / 2, y: (CGFloat(h) - d) / 2, width: d, height: d))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(type.preferredFilenameExtension!)
        let out = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(out, c.makeImage()!, [kCGImagePropertyDPIWidth: dpiX, kCGImagePropertyDPIHeight: dpiY,
                                                        kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(out))
        return url
    }

    /// Width and height of the white circle.
    private func measure(_ image: CGImage) -> (Int, Int) {
        let w = image.width, h = image.height
        var p = [UInt8](repeating: 0, count: w * h)
        let c = CGContext(data: &p, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let row = (0..<w).filter { p[(h / 2) * w + $0] > 140 }.count
        let col = (0..<h).filter { p[$0 * w + w / 2] > 140 }.count
        return (row, col)
    }

    func testCircleStaysRound() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("probe")
        for (w, h, type, dx, dy, o) in [(6000, 3375, UTType.jpeg, 72, 72, 1), (6000, 4000, .jpeg, 300, 300, 1), (4032, 3024, .heic, 72, 72, 1),
                                        (4032, 3024, .jpeg, 72, 72, 6), (3840, 2160, .png, 144, 144, 1), (1920, 1080, .jpeg, 72, 72, 1),
                                        (4000, 2250, .jpeg, 300, 150, 1), (3000, 4000, .jpeg, 72, 72, 1)] {
            let url = try circle(w, h, type: type, dpiX: dx, dpiY: dy, orientation: o)
            for format in [OutputFormat.auto, .landscape169, .landscape191] {
                for hdr in [false, true] where !hdr || format == .landscape169 {
                    let r = try await Optimizer.shared.optimize(url, settings: Settings(format: format, keepHDR: hdr), edit: Edit(), name: UUID().uuidString, in: folder)
                    let s = CGImageSourceCreateWithURL(r.url as CFURL, nil)!, image = CGImageSourceCreateImageAtIndex(s, 0, nil)!
                    let m = measure(image)
                    let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as! [CFString: Any]
                    print("RESULT \(w)x\(h) \(type.preferredFilenameExtension!) o\(o) dpi\(dx)/\(dy) \(format) hdr=\(hdr) -> \(image.width)x\(image.height) circle \(m.0)x\(m.1) q\(r.quality) \(r.bytes) B")
                    if format == .landscape169 { print("RESULT props", String(describing: p).replacingOccurrences(of: "\n", with: " ")) }
                    XCTAssertEqual(Double(m.0) / Double(m.1), 1, accuracy: 0.01)
                }
            }
        }
    }
}
