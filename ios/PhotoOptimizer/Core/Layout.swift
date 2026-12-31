import CoreGraphics

/// Pure geometry: which part of the photo goes where on which canvas. Top-left origin.
struct Layout: Equatable, Sendable {
    /// Part of the (upright, rotated) source that is used.
    var crop: CGRect
    /// Output size in whole pixels.
    var canvas: CGSize
    /// Where `crop` lands on the canvas. Smaller than the canvas when a border is added.
    var content: CGRect

    var isCropped: Bool
    var hasBorder: Bool { content.size != canvas }

    /// False for a picture that was made for another format; showing it would distort it.
    func fits(width: Int, height: Int) -> Bool {
        abs(CGFloat(width) / CGFloat(height) / (canvas.width / canvas.height) - 1) < 0.01
    }

    /// `shrink` < 1 reduces the output further when a byte limit cannot be met otherwise.
    static func make(source: CGSize, settings: Settings, focus: CGPoint, kind: MediaKind = .photo,
                     shrink: CGFloat = 1) -> Layout {
        if kind == .video { return makeVideo(source: source, settings: settings, focus: focus) }
        let limits = settings.platform.limits
        let sourceRatio = source.width / source.height
        let fixed = settings.platform.pixelSize(for: settings.format)

        var ratio = sourceRatio
        if let fixed {
            ratio = fixed.width / fixed.height
        } else {
            if let lo = limits.minRatio { ratio = max(ratio, lo) }
            if let hi = limits.maxRatio { ratio = min(ratio, hi) }
        }

        let maxW = fixed?.width ?? limits.maxWidth.map { CGFloat($0) } ?? .greatestFiniteMagnitude
        let maxH = fixed?.height ?? limits.maxHeight.map { CGFloat($0) } ?? .greatestFiniteMagnitude
        return make(source: source, ratio: ratio, maxW: maxW, maxH: maxH, fit: settings.fit, focus: focus, shrink: shrink, step: 1)
    }

    /// Videos keep every ratio in Auto and fit into 1080 x 1920 or 1920 x 1080.
    private static func makeVideo(source: CGSize, settings: Settings, focus: CGPoint) -> Layout {
        let ratio = settings.format.ratio ?? source.width / source.height
        let unlimited = settings.platform == .original
        let maxW: CGFloat = unlimited ? .greatestFiniteMagnitude : ratio > 1 ? 1920 : 1080
        let maxH: CGFloat = unlimited ? .greatestFiniteMagnitude : ratio > 1 ? 1080 : 1920
        // Video codecs need even dimensions.
        return make(source: source, ratio: ratio, maxW: maxW, maxH: maxH, fit: settings.fit, focus: focus, shrink: 1, step: 2)
    }

    private static func make(source: CGSize, ratio: CGFloat, maxW: CGFloat, maxH: CGFloat, fit: FitMode,
                             focus: CGPoint, shrink: CGFloat, step: CGFloat) -> Layout {
        let sourceRatio = source.width / source.height
        // Less than half a percent off is invisible; do not add hairline borders for it.
        let matches = abs(ratio / sourceRatio - 1) < 0.005

        if matches || fit == .crop {
            var size = source
            if ratio > sourceRatio { size.height = source.width / ratio } else { size.width = source.height * ratio }
            let origin = CGPoint(x: (source.width - size.width) * focus.x.clamped01,
                                 y: (source.height - size.height) * focus.y.clamped01)
            let canvas = fitted(size, maxW: maxW, maxH: maxH, shrink: shrink, step: step)
            return Layout(crop: CGRect(origin: origin, size: size), canvas: canvas,
                          content: CGRect(origin: .zero, size: canvas), isCropped: !matches)
        }

        var frame = source
        if ratio > sourceRatio { frame.width = source.height * ratio } else { frame.height = source.width / ratio }
        let canvas = fitted(frame, maxW: maxW, maxH: maxH, shrink: shrink, step: step)
        let scale = min(canvas.width / source.width, canvas.height / source.height)
        let size = CGSize(width: min(canvas.width, (source.width * scale).rounded()),
                          height: min(canvas.height, (source.height * scale).rounded()))
        let origin = CGPoint(x: ((canvas.width - size.width) / 2).rounded(.down),
                             y: ((canvas.height - size.height) / 2).rounded(.down))
        return Layout(crop: CGRect(origin: .zero, size: source), canvas: canvas,
                      content: CGRect(origin: origin, size: size), isCropped: false)
    }

    /// Scales down to the limits, never up: enlarging adds no detail, only artefacts.
    private static func fitted(_ size: CGSize, maxW: CGFloat, maxH: CGFloat, shrink: CGFloat, step: CGFloat) -> CGSize {
        let scale = min(1, maxW / size.width, maxH / size.height) * shrink
        return CGSize(width: max(step, (size.width * scale / step).rounded() * step),
                      height: max(step, (size.height * scale / step).rounded() * step))
    }
}

extension CGFloat {
    var clamped01: CGFloat { Swift.min(1, Swift.max(0, self)) }
}
