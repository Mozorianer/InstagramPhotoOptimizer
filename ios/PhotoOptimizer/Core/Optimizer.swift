import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct OptimizedPhoto: Equatable, Sendable {
    let url: URL
    let width: Int
    let height: Int
    let bytes: Int
    /// JPEG quality; 1 for videos.
    var quality = 1.0
    var isHDR = false
    /// The video already met all limits and was taken over without encoding it again.
    var isCopy = false
}

enum OptimizerError: LocalizedError {
    case unreadable, renderFailed

    var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "This file could not be read as a photo.")
        case .renderFailed: String(localized: "This photo could not be processed.")
        }
    }
}

/// Renders one photo at a time. An actor keeps memory bounded even for large batches of 48 MP photos.
actor Optimizer {
    static let shared = Optimizer()

    let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .workingFormat: CIFormat.RGBAh,
        .cacheIntermediates: false,
    ])
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    func optimize(_ source: URL, settings: Settings, edit: Edit, name: String, in directory: URL) throws -> OptimizedPhoto {
        try autoreleasepool {
            guard let base = CIImage(contentsOf: source, options: [.applyOrientationProperty: true]),
                  base.extent.width >= 1, base.extent.height >= 1, !base.extent.isInfinite
            else { throw OptimizerError.unreadable }

            let sdr = Self.turned(base, edit.turns)
            let hdr = settings.keepHDR ? Self.hdrVersion(of: source).map { Self.turned($0, edit.turns) } : nil
            let metadata = Self.metadata(of: source, settings: settings)

            var shrink: CGFloat = 1
            while true {
                try Task.checkCancellation()
                let layout = Layout.make(source: sdr.extent.size, settings: settings, focus: edit.focus, shrink: shrink)
                let width = Int(layout.canvas.width), height = Int(layout.canvas.height)
                let budget = settings.platform.limits.byteBudget(width: width, height: height, compact: settings.compact)
                let encode = try encoder(sdr: sdr, hdr: hdr, layout: layout, settings: settings, metadata: metadata)

                if let (data, quality) = try Self.bestQuality(within: budget, encode: encode) {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let url = directory.appendingPathComponent(name).appendingPathExtension("jpg")
                    try data.write(to: url, options: .atomic)
                    return OptimizedPhoto(url: url, width: width, height: height, bytes: data.count,
                                          quality: quality, isHDR: hdr != nil)
                }
                shrink *= 0.9
                if shrink < 0.1 { throw OptimizerError.renderFailed }
            }
        }
    }

    // MARK: Encoding

    /// Highest JPEG quality that fits the budget; nil if even the lowest acceptable quality is too large.
    static func bestQuality(within budget: Int?, encode: (Double) throws -> Data) throws -> (Data, Double)? {
        let top = try encode(1)
        guard let budget, top.count > budget else { return (top, 1) }

        var low = 70, high = 99
        var best: (Data, Double)?
        while low <= high {
            try Task.checkCancellation()
            let mid = (low + high) / 2
            let data = try autoreleasepool { try encode(Double(mid) / 100) }
            if data.count <= budget {
                best = (data, Double(mid) / 100)
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best
    }

    private func encoder(sdr: CIImage, hdr: CIImage?, layout: Layout, settings: Settings,
                         metadata: [CFString: Any]) throws -> (Double) throws -> Data {
        let rect = CGRect(origin: .zero, size: layout.canvas)
        let composed = Self.compose(sdr, layout: layout, settings: settings)

        if #available(iOS 18.0, macOS 15.0, *), let hdr {
            let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
            let composedHDR = Self.compose(hdr, layout: layout, settings: settings)
            let properties = Dictionary(uniqueKeysWithValues: metadata.map { ($0.key as String, $0.value) })
            let base = composed.settingProperties(properties)
            return { [context, sRGB] q in
                guard let data = context.jpegRepresentation(of: base, colorSpace: sRGB,
                                                            options: [quality: q, .hdrImage: composedHDR])
                else { throw OptimizerError.renderFailed }
                return data
            }
        }

        // Render once, then only the JPEG step repeats while searching for the best quality.
        guard let image = context.createCGImage(composed, from: rect, format: .RGBA8, colorSpace: sRGB)
        else { throw OptimizerError.renderFailed }
        return { q in
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw OptimizerError.renderFailed }
            var properties = metadata
            properties[kCGImageDestinationLossyCompressionQuality] = q
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw OptimizerError.renderFailed }
            return data as Data
        }
    }

    // MARK: Drawing

    static func compose(_ source: CIImage, layout: Layout, settings: Settings) -> CIImage {
        let canvas = CGRect(origin: .zero, size: layout.canvas)
        let height = source.extent.height
        // Layout uses a top-left origin, Core Image a bottom-left one.
        let crop = CGRect(x: layout.crop.minX, y: height - layout.crop.maxY,
                          width: layout.crop.width, height: layout.crop.height)
        var photo = resized(source, from: crop, to: layout.content.size)
        if settings.sharpen, layout.content.width < layout.crop.width {
            let filter = CIFilter.unsharpMask()
            filter.inputImage = photo.clampedToExtent()
            filter.radius = 0.7
            filter.intensity = 0.35
            photo = (filter.outputImage ?? photo).cropped(to: CGRect(origin: .zero, size: layout.content.size))
        }
        photo = photo.transformed(by: CGAffineTransform(
            translationX: layout.content.minX, y: layout.canvas.height - layout.content.maxY))

        let background: CIImage
        switch settings.fit {
        case .blur where layout.hasBorder:
            let ratio = canvas.width / canvas.height
            var size = source.extent.size
            if ratio > size.width / size.height { size.height = size.width / ratio } else { size.width = size.height * ratio }
            let window = CGRect(x: (source.extent.width - size.width) / 2, y: (source.extent.height - size.height) / 2,
                                width: size.width, height: size.height)
            background = resized(source, from: window, to: canvas.size)
                .clampedToExtent()
                .applyingGaussianBlur(sigma: Double(min(canvas.width, canvas.height)) * 0.04)
                .cropped(to: canvas)
        case .black where layout.hasBorder:
            background = CIImage(color: .black).cropped(to: canvas)
        default:
            // Also flattens transparent PNGs, which would otherwise turn black in a JPEG.
            background = CIImage(color: .white).cropped(to: canvas)
        }
        return photo.composited(over: background).cropped(to: canvas)
    }

    /// Lanczos in linear light: keeps fine detail and brightness without moiré.
    private static func resized(_ image: CIImage, from rect: CGRect, to size: CGSize) -> CIImage {
        let part = image.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let target = CGRect(origin: .zero, size: size)
        let sx = size.width / rect.width, sy = size.height / rect.height
        if abs(sx - 1) < 0.0001, abs(sy - 1) < 0.0001 { return part }
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = part.clampedToExtent()
        filter.scale = Float(sy)
        filter.aspectRatio = Float(sx / sy)
        return (filter.outputImage ?? part.transformed(by: CGAffineTransform(scaleX: sx, y: sy))).cropped(to: target)
    }

    static func turned(_ image: CIImage, _ turns: Int) -> CIImage {
        let orientation: CGImagePropertyOrientation = [.up, .right, .down, .left][((turns % 4) + 4) % 4]
        let result = image.oriented(orientation)
        return result.transformed(by: CGAffineTransform(translationX: -result.extent.minX, y: -result.extent.minY))
    }

    private static func hdrVersion(of url: URL) -> CIImage? {
        guard #available(iOS 18.0, macOS 15.0, *),
              let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true, .expandToHDR: true]),
              image.contentHeadroom > 1 else { return nil }
        return image
    }

    // MARK: Metadata

    /// Allow-list. Orientation is never copied: the pixels are already upright.
    private static func metadata(of url: URL, settings: Settings) -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return [:] }
        var result: [CFString: Any] = [:]
        if settings.keepCameraInfo {
            let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
            let tiff = all[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            let exifKeys = [kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifDateTimeDigitized,
                            kCGImagePropertyExifOffsetTimeOriginal, kCGImagePropertyExifSubsecTimeOriginal,
                            kCGImagePropertyExifFNumber, kCGImagePropertyExifExposureTime,
                            kCGImagePropertyExifISOSpeedRatings, kCGImagePropertyExifFocalLength,
                            kCGImagePropertyExifFocalLenIn35mmFilm, kCGImagePropertyExifLensModel]
            let tiffKeys = [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFDateTime]
            let keptExif = exif.filter { exifKeys.contains($0.key) }
            let keptTIFF = tiff.filter { tiffKeys.contains($0.key) }
            if !keptExif.isEmpty { result[kCGImagePropertyExifDictionary] = keptExif }
            if !keptTIFF.isEmpty { result[kCGImagePropertyTIFFDictionary] = keptTIFF }
        }
        if settings.keepLocation, let gps = all[kCGImagePropertyGPSDictionary] {
            result[kCGImagePropertyGPSDictionary] = gps
        }
        return result
    }
}

enum Thumbnail {
    /// Decodes a small, upright version without loading the full photo into memory.
    static func make(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary)
    }

    /// Upright pixel size, read from the header only.
    static func size(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat,
              w > 0, h > 0 else { return nil }
        let orientation = p[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }
}
