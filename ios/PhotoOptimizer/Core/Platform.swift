import CoreGraphics
import Foundation

enum MediaKind: Sendable { case photo, video }

/// Upload targets. Limits are documented with sources in ios/README.md.
enum Platform: String, CaseIterable, Codable, Identifiable, Sendable {
    case instagram, threads, facebook, x, tiktok, linkedin, pinterest, snapchat, whatsapp, bluesky, original

    var id: String { rawValue }

    var name: String {
        switch self {
        case .instagram: "Instagram"
        case .threads: "Threads"
        case .facebook: "Facebook"
        case .x: "X"
        case .tiktok: "TikTok"
        case .linkedin: "LinkedIn"
        case .pinterest: "Pinterest"
        case .snapchat: "Snapchat"
        case .whatsapp: "WhatsApp"
        case .bluesky: "Bluesky"
        case .original: String(localized: "Original size")
        }
    }

    var symbol: String {
        switch self {
        case .instagram: "camera"
        case .threads: "at"
        case .facebook: "person.2"
        case .x: "xmark"
        case .tiktok: "music.note"
        case .linkedin: "briefcase"
        case .pinterest: "pin"
        case .snapchat: "bolt"
        case .whatsapp: "message"
        case .bluesky: "cloud"
        case .original: "photo"
        }
    }

    var limits: Limits {
        switch self {
        case .instagram: Limits(maxWidth: 1440, maxHeight: 1920, maxBytes: 8_000_000, minRatio: 3.0 / 4, maxRatio: 1.91)
        case .threads: Limits(maxWidth: 1440, maxHeight: 2560, maxBytes: 8_000_000, minRatio: 0.1, maxRatio: 10)
        case .facebook: Limits(maxWidth: 2048, maxHeight: 2048, maxBytes: 4_000_000)
        // X keeps a JPEG untouched only up to 1 byte per pixel.
        case .x: Limits(maxWidth: 4096, maxHeight: 4096, maxBytes: 5_000_000, maxBytesPerPixel: 1)
        case .tiktok: Limits(maxWidth: 1080, maxHeight: 1920, maxBytes: 20_000_000, minRatio: 1 / 2.2, maxRatio: 2.2)
        case .linkedin: Limits(maxWidth: 2048, maxHeight: 2560, maxBytes: 5_000_000, minRatio: 4.0 / 5, maxRatio: 3)
        case .pinterest: Limits(maxWidth: 2000, maxHeight: 4200, maxBytes: 20_000_000, minRatio: 2 / 4.2, maxRatio: nil)
        case .snapchat: Limits(maxWidth: 1080, maxHeight: 1920, maxBytes: 5_000_000)
        case .whatsapp: Limits(maxWidth: 4096, maxHeight: 4096, maxBytes: 16_000_000)
        case .bluesky: Limits(maxWidth: 4000, maxHeight: 4000, maxBytes: 2_000_000)
        case .original: Limits()
        }
    }

    /// Video byte limits. All platforms get at most 1080p; only `.original` keeps larger sizes.
    var maxVideoBytes: Int? {
        switch self {
        case .instagram, .bluesky: 300_000_000
        case .x: 512_000_000
        case .tiktok: 280_000_000
        case .whatsapp: 100_000_000
        case .snapchat: 500_000_000
        case .threads, .facebook, .linkedin, .pinterest: 1_000_000_000
        case .original: nil
        }
    }

    /// Meta, TikTok and WhatsApp take HEVC as it is; the others document H.264 only.
    var acceptsHEVC: Bool {
        switch self {
        case .instagram, .threads, .facebook, .tiktok, .whatsapp, .original: true
        default: false
        }
    }

    /// Recommended fixed formats. `.auto` is always first and never changes a supported aspect ratio.
    var formats: [OutputFormat] {
        switch self {
        case .instagram: [.auto, .portrait45, .portrait34, .square, .landscape43, .landscape32, .landscape169, .landscape191, .story]
        case .threads: [.auto, .portrait45, .portrait34, .square, .landscape43, .landscape169]
        case .facebook: [.auto, .portrait45, .square, .landscape191, .story]
        case .x: [.auto, .landscape169, .square, .portrait34]
        case .tiktok: [.auto, .story, .portrait34, .square]
        case .linkedin: [.auto, .portrait45, .square, .landscape191]
        case .pinterest: [.auto, .pin23, .square]
        case .snapchat: [.auto, .story]
        case .whatsapp: [.auto, .story]
        case .bluesky: [.auto, .landscape169, .square, .portrait45]
        case .original: [.auto]
        }
    }

    /// Exact pixel size of a fixed format, or nil for `.auto`.
    func pixelSize(for format: OutputFormat) -> CGSize? {
        guard let ratio = format.ratio else { return nil }
        if format == .story { return CGSize(width: 1080, height: 1920) }
        let l = limits
        let w = CGFloat(l.maxWidth ?? 4096), h = CGFloat(l.maxHeight ?? 4096)
        let width = min(w, h * ratio)
        return CGSize(width: width.rounded(), height: (width / ratio).rounded())
    }
}

struct Limits: Equatable, Sendable {
    var maxWidth: Int?
    var maxHeight: Int?
    var maxBytes: Int?
    var maxBytesPerPixel: Double?
    var minRatio: CGFloat?
    var maxRatio: CGFloat?

    func byteBudget(width: Int, height: Int, compact: Bool) -> Int? {
        var candidates: [Int] = []
        // 3 % headroom: the platforms do not say whether they count before or after their own metadata.
        if let maxBytes { candidates.append(Int(Double(maxBytes) * 0.97)) }
        if let maxBytesPerPixel { candidates.append(Int(Double(width * height) * maxBytesPerPixel * 0.97)) }
        if compact { candidates.append(1_600_000) }
        return candidates.min()
    }
}

enum OutputFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto, portrait45, portrait34, pin23, square, landscape43, landscape32, landscape169, landscape191, story

    var id: String { rawValue }

    var ratio: CGFloat? {
        switch self {
        case .auto: nil
        case .portrait45: 4.0 / 5
        case .portrait34: 3.0 / 4
        case .pin23: 2.0 / 3
        case .square: 1
        case .landscape43: 4.0 / 3
        case .landscape32: 3.0 / 2
        case .landscape169: 16.0 / 9
        case .landscape191: 1.91
        case .story: 9.0 / 16
        }
    }

    var label: String {
        switch self {
        case .auto: String(localized: "Auto")
        case .portrait45: "4:5"
        case .portrait34: "3:4"
        case .pin23: "2:3"
        case .square: "1:1"
        case .landscape43: "4:3"
        case .landscape32: "3:2"
        case .landscape169: "16:9"
        case .landscape191: "1.91:1"
        case .story: String(localized: "Story")
        }
    }

    /// Small shape icon so portrait and landscape are recognizable at a glance.
    var symbol: String {
        switch self {
        case .auto: "wand.and.stars"
        case .portrait45, .portrait34, .pin23: "rectangle.portrait"
        case .square: "square"
        case .landscape43, .landscape32, .landscape169, .landscape191: "rectangle"
        case .story: "iphone"
        }
    }
}

enum FitMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case crop, white, black, blur

    var id: String { rawValue }

    var label: String {
        switch self {
        case .crop: String(localized: "Crop to fill")
        case .white: String(localized: "White border")
        case .black: String(localized: "Black border")
        case .blur: String(localized: "Blurred border")
        }
    }

    var symbol: String {
        switch self {
        case .crop: "crop"
        case .white: "square.inset.filled"
        case .black: "square.dashed.inset.filled"
        case .blur: "drop.halffull"
        }
    }
}

struct Settings: Codable, Equatable, Sendable {
    var platform: Platform = .instagram
    var format: OutputFormat = .auto
    var fit: FitMode = .crop
    var compact = false
    var sharpen = false
    var keepHDR = false
    var keepCameraInfo = true
    var keepLocation = false
    var autoSave = false

    private static let key = "settings.v1"

    static func load(from defaults: UserDefaults = .standard) -> Settings {
        guard let data = defaults.data(forKey: key),
              var s = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        s.normalize()
        return s
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    /// A format the platform does not offer falls back to Auto.
    mutating func normalize() {
        if !platform.formats.contains(format) { format = .auto }
    }

    /// True if both settings produce the same file, so nothing needs to be rendered again.
    func rendersSame(as other: Settings) -> Bool {
        var a = self, b = other
        a.autoSave = false
        b.autoSave = false
        return a == b
    }
}

struct Edit: Equatable, Sendable {
    /// Clockwise quarter turns, 0...3.
    var turns = 0
    /// Position of the crop window inside the photo, 0...1 from the top left.
    var focus = CGPoint(x: 0.5, y: 0.5)
}
