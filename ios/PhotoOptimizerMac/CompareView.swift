import AppKit
import SwiftUI

/// Original and result exactly on top of each other with one shared zoom.
/// Drag the divider, hold the mouse button to see only the original, pinch, scroll or double-click to zoom.
struct CompareView: NSViewRepresentable {
    let original: CGImage?
    let result: CGImage?
    let layout: Layout
    /// Size of the rotated original in the units of `layout.crop`.
    let source: CGSize
    let onHold: (Bool) -> Void

    func makeNSView(context: Context) -> CompareNSView { CompareNSView() }

    func updateNSView(_ view: CompareNSView, context: Context) {
        view.onHold = onHold
        view.show(original: original, result: result, layout: layout, source: source)
    }
}

private class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class PictureView: FlippedView {
    var image: CGImage? { didSet { if image !== oldValue { needsDisplay = true } } }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.minificationFilter = .trilinear
        layer?.contents = image
    }
}

final class CompareNSView: NSView {
    var onHold: ((Bool) -> Void)?

    private let resultView = PictureView()
    /// Shows only what is left of the divider.
    private let originalClip = FlippedView()
    private let originalView = PictureView()
    private let line = NSView()
    private let knob = NSImageView()

    private var info: Layout?
    private var source = CGSize.zero
    private var zoom: CGFloat = 1
    /// Offset of the picture from the centre of the view.
    private var pan = CGPoint.zero
    /// Position of the divider as a fraction of the view's width. It stays in place while zooming.
    private var divider: CGFloat = 0.5
    private var isHolding = false { didSet { if isHolding != oldValue { onHold?(isHolding); place() } } }
    private var holdTimer: Timer?
    private enum Drag { case none, divider, pan }
    private var drag = Drag.none

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        for view in [resultView, originalClip, originalView, line, knob] as [NSView] { view.wantsLayer = true }
        originalClip.clipsToBounds = true
        originalClip.addSubview(originalView)
        for view in [resultView, originalClip, line, knob] as [NSView] { addSubview(view) }
        line.layer?.backgroundColor = .white
        knob.image = NSImage(systemSymbolName: "chevron.left.chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .bold))
        knob.contentTintColor = .black
        knob.layer?.backgroundColor = .white
        knob.layer?.cornerRadius = 14
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(String(localized: "Compare slider"))
        #if DEBUG
        if ProcessInfo.processInfo.environment["DEMO_SCREEN"] == "zoom" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self else { return }
                setZoom(5, at: CGPoint(x: bounds.midX + 60, y: bounds.midY + 40))
            }
        }
        #endif
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(original: CGImage?, result: CGImage?, layout: Layout, source: CGSize) {
        // New settings with the same shape keep the current zoom.
        if let info, abs(info.canvas.width / info.canvas.height - layout.canvas.width / layout.canvas.height) > 0.002 {
            zoom = 1
            pan = .zero
        }
        info = layout
        self.source = source
        originalView.image = original
        resultView.image = result
        place()
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        place()
    }

    /// Where the whole picture is, including parts outside the view.
    private var picture: CGRect {
        guard let info else { return .zero }
        let fit = min(bounds.width / info.canvas.width, bounds.height / info.canvas.height)
        // Not larger than the result's own pixels: enlarging it on a big screen would make it look worse than it is.
        let sharp = max(1 / (window?.backingScaleFactor ?? 2), 320 / info.canvas.width)
        let scale = min(fit, sharp) * zoom
        let size = CGSize(width: info.canvas.width * scale, height: info.canvas.height * scale)
        return CGRect(x: bounds.midX + pan.x - size.width / 2, y: bounds.midY + pan.y - size.height / 2,
                      width: size.width, height: size.height)
    }

    private var dividerX: CGFloat {
        let visible = picture.intersection(bounds)
        return min(max(divider * bounds.width, visible.minX), visible.maxX)
    }

    private func place() {
        guard let info, bounds.width > 0, bounds.height > 0 else { return }
        let size = picture.size
        let slack = CGSize(width: max(0, (size.width - bounds.width) / 2), height: max(0, (size.height - bounds.height) / 2))
        pan = CGPoint(x: min(max(pan.x, -slack.width), slack.width), y: min(max(pan.y, -slack.height), slack.height))
        let picture = picture, visible = picture.intersection(bounds), x = dividerX
        let isReady = originalView.image != nil && resultView.image != nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        resultView.frame = picture
        resultView.isHidden = resultView.image == nil
        let edge = isHolding || resultView.image == nil ? picture.maxX : x
        originalClip.frame = CGRect(x: picture.minX, y: picture.minY, width: max(0, edge - picture.minX), height: picture.height)
        // Place the whole original so that its used part covers exactly the same area as in the result.
        let scale = picture.width / info.canvas.width
        let factor = info.content.width * scale / info.crop.width
        originalView.frame = CGRect(x: info.content.minX * scale - info.crop.minX * factor,
                                    y: info.content.minY * scale - info.crop.minY * factor,
                                    width: source.width * factor, height: source.height * factor)
        line.frame = CGRect(x: x - 1, y: visible.minY, width: 2, height: visible.height)
        knob.frame = CGRect(x: x - 14, y: visible.midY - 14, width: 28, height: 28)
        line.isHidden = !isReady || isHolding
        knob.isHidden = line.isHidden
        CATransaction.commit()
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        if !line.isHidden { addCursorRect(line.frame.insetBy(dx: -13, dy: 0), cursor: .resizeLeftRight) }
        else { super.resetCursorRects() }
    }

    // MARK: Zoom

    private func setZoom(_ value: CGFloat, at point: CGPoint) {
        let before = picture
        zoom = min(12, max(1, value))
        let ratio = picture.width / max(1, before.width)
        // The spot under the pointer stays where it is.
        pan.x = point.x - (point.x - before.midX) * ratio - bounds.midX
        pan.y = point.y - (point.y - before.midY) * ratio - bounds.midY
        place()
    }

    private func toggleZoom(_ event: NSEvent) { setZoom(zoom > 1 ? 1 : 4, at: location(event)) }
    private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func magnify(with event: NSEvent) { setZoom(zoom * (1 + event.magnification), at: location(event)) }
    override func smartMagnify(with event: NSEvent) { toggleZoom(event) }

    override func scrollWheel(with event: NSEvent) {
        // A mouse wheel zooms, two fingers on the trackpad move the picture.
        if !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.command) {
            setZoom(zoom * exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)), at: location(event))
        } else {
            pan.x += event.scrollingDeltaX
            pan.y += event.scrollingDeltaY
            place()
        }
    }

    // MARK: Mouse

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { return toggleZoom(event) }
        let point = location(event)
        if !line.isHidden, abs(point.x - dividerX) < 14 {
            drag = .divider
            return
        }
        // Without zoom there is nothing to pan, so dragging anywhere moves the divider.
        drag = zoom > 1 ? .pan : .divider
        guard !line.isHidden else { return }
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.isHolding = true }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isHolding else { return }
        holdTimer?.invalidate()
        switch drag {
        case .divider: setDivider(location(event).x / max(1, bounds.width))
        case .pan:
            pan.x += event.deltaX
            pan.y += event.deltaY
            place()
        case .none: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        holdTimer?.invalidate()
        drag = .none
        isHolding = false
    }

    private func setDivider(_ value: CGFloat) {
        divider = value.clamped01
        place()
    }

    override func accessibilityValue() -> Any? { Double(divider).formatted(.percent.precision(.fractionLength(0))) }
    override func accessibilityPerformIncrement() -> Bool { setDivider(divider + 0.1); return true }
    override func accessibilityPerformDecrement() -> Bool { setDivider(divider - 0.1); return true }
}
