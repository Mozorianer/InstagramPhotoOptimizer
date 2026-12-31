import XCTest
@testable import PhotoOptimizer
/// Temporary
final class QualityProbe: XCTestCase {
    func testMeasureQuality() async throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PROBE_DIR"]!)
        for (format, tag) in [(OutputFormat.auto, "auto"), (.landscape169, "169")] {
            let s = Settings(format: format)
            for name in ["src.jpg", "small.jpg"] {
                let r = try await Optimizer.shared.optimize(dir.appendingPathComponent(name), settings: s, edit: Edit(), name: "out-\(name)-\(tag)", in: dir)
                print("RESULT \(name) \(tag) \(r.width)x\(r.height) q\(r.quality) \(r.bytes) B")
            }
            for name in ["v4k.mov", "v1080.mov", "vsar.mov", "vhevc.mov"] {
                let url = dir.appendingPathComponent(name)
                let i = await VideoInfo.load(url)!
                let r = try await Optimizer.shared.optimizeVideo(url, settings: s, edit: Edit(), name: "out-\(name)-\(tag)", in: dir) { _ in }
                let o = await VideoInfo.load(r.url)!
                print("RESULT \(name) \(tag) in \(i.size) \(i.bitrate / 1e6) Mbit \(i.fps) -> \(r.width)x\(r.height) copy=\(r.isCopy) out \(o.size) \(o.bitrate / 1e6) Mbit \(o.fps)")
            }
        }
    }
}
