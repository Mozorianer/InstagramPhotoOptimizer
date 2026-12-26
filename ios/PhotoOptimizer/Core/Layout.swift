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

    /// `shrink` < 1 reduces the output further when a byte limit cannot be met otherwise.
    static func make(source: CGSize, settings: Settings, focus: CGPoint, shrink: CGFloat = 1) -> Layout {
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
        // Less than half a percent off is invisible; do not add hairline borders for it.
        let matches = abs(ratio / sourceRatio - 1) < 0.005

        if matches || settings.fit == .crop {
            var size = source
            if ratio > sourceRatio { size.height = source.width / ratio } else { size.width = source.height * ratio }
            let origin = CGPoint(x: (source.width - size.width) * focus.x.clamped01,
                                 y: (source.height - size.height) * focus.y.clamped01)
            let canvas = fitted(size, maxW: maxW, maxH: maxH, shrink: shrink)
            return Layout(crop: CGRect(origin: origin, size: size), canvas: canvas,
                          content: CGRect(origin: .zero, size: canvas), isCropped: !matches)
        }

        var frame = source
        if ratio > sourceRatio { frame.width = source.height * ratio } else { frame.height = source.width / ratio }
        let canvas = fitted(frame, maxW: maxW, maxH: maxH, shrink: shrink)
        let scale = min(canvas.width / source.width, canvas.height / source.height)
        let size = CGSize(width: min(canvas.width, (source.width * scale).rounded()),
                          height: min(canvas.height, (source.height * scale).rounded()))
        let origin = CGPoint(x: ((canvas.width - size.width) / 2).rounded(.down),
                             y: ((canvas.height - size.height) / 2).rounded(.down))
        return Layout(crop: CGRect(origin: .zero, size: source), canvas: canvas,
                      content: CGRect(origin: origin, size: size), isCropped: false)
    }

    /// Scales down to the limits, never up: enlarging adds no detail, only artefacts.
    private static func fitted(_ size: CGSize, maxW: CGFloat, maxH: CGFloat, shrink: CGFloat) -> CGSize {
        let scale = min(1, maxW / size.width, maxH / size.height) * shrink
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }
}

extension CGFloat {
    var clamped01: CGFloat { Swift.min(1, Swift.max(0, self)) }
}
