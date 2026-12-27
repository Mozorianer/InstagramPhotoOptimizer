import SwiftUI
import UIKit

/// Original and result exactly on top of each other. Both share one zoom, so every detail can be compared:
/// move the divider, or hold a finger on the picture to see only the original.
struct CompareView: UIViewRepresentable {
    let original: UIImage?
    let result: UIImage?
    let layout: Layout
    /// Size of the rotated original in the units of `layout.crop`.
    let source: CGSize

    func makeUIView(context: Context) -> CompareUIView { CompareUIView() }

    func updateUIView(_ view: CompareUIView, context: Context) {
        view.show(original: original, result: result, layout: layout, source: source)
    }
}

/// VoiceOver moves the divider by swiping up and down.
private final class DividerHandle: UIView {
    var step: ((CGFloat) -> Void)?
    override func accessibilityIncrement() { step?(0.1) }
    override func accessibilityDecrement() { step?(-0.1) }
}

final class CompareUIView: UIView, UIScrollViewDelegate {
    private let scroll = UIScrollView()
    private let content = UIView()
    private let resultView = UIImageView()
    private let originalClip = UIView()
    private let originalView = UIImageView()
    private let originalMask = CALayer()
    private let handle = DividerHandle()
    private let originalLabel = CompareUIView.badge(String(localized: "Original"))
    private let resultLabel = CompareUIView.badge(String(localized: "Optimized"))

    private var layoutInfo: Layout?
    private var source = CGSize.zero
    private var laidOutSize = CGSize.zero
    private var laidOutRatio: CGFloat = 0
    /// Position of the divider as a fraction of the view's width. It stays in place while zooming.
    private var divider: CGFloat = 0.5
    private var isHolding = false

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        scroll.delegate = self
        scroll.maximumZoomScale = 10
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        addSubview(scroll)
        scroll.addSubview(content)
        content.clipsToBounds = true
        content.addSubview(resultView)
        content.addSubview(originalClip)
        originalClip.addSubview(originalView)
        originalMask.backgroundColor = UIColor.black.cgColor
        originalClip.layer.mask = originalMask
        for view in [resultView, originalView] { view.layer.minificationFilter = .trilinear }

        addSubview(originalLabel)
        addSubview(resultLabel)
        buildHandle()

        let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdOriginal(_:)))
        hold.minimumPressDuration = 0.18
        scroll.addGestureRecognizer(hold)
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(original: UIImage?, result: UIImage?, layout: Layout, source: CGSize) {
        originalView.image = original
        resultView.image = result
        layoutInfo = layout
        self.source = source
        let isReady = original != nil && result != nil
        [handle, originalLabel, resultLabel].forEach { $0.isHidden = !isReady }
        originalClip.isHidden = original == nil
        setNeedsLayout()
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let info = layoutInfo, bounds.width > 0, bounds.height > 0 else { return }
        let ratio = info.canvas.width / info.canvas.height
        // New settings with the same shape keep the current zoom.
        if laidOutSize != bounds.size || abs(laidOutRatio - ratio) > 0.002 {
            laidOutSize = bounds.size
            laidOutRatio = ratio
            scroll.zoomScale = 1
            scroll.frame = bounds
            let width = min(bounds.width, bounds.height * ratio)
            content.frame = CGRect(x: 0, y: 0, width: width, height: width / ratio)
            scroll.contentSize = content.frame.size
            center()
        }
        let scale = content.bounds.width / info.canvas.width
        resultView.frame = content.bounds
        // Place the whole original so that its used part covers exactly the same area as in the result.
        originalClip.frame = content.bounds
        let zoom = info.content.width * scale / info.crop.width
        originalView.frame = CGRect(x: info.content.minX * scale - info.crop.minX * zoom,
                                    y: info.content.minY * scale - info.crop.minY * zoom,
                                    width: source.width * zoom, height: source.height * zoom)
        originalLabel.frame.origin = CGPoint(x: 10, y: 10)
        resultLabel.frame.origin = CGPoint(x: bounds.width - resultLabel.bounds.width - 10, y: 10)
        updateDivider()
    }

    private func center() {
        let x = max(0, (scroll.bounds.width - content.frame.width) / 2)
        let y = max(0, (scroll.bounds.height - content.frame.height) / 2)
        scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    private func updateDivider() {
        let visible = content.convert(content.bounds, to: self).intersection(bounds)
        guard !visible.isNull else { return }
        let x = min(max(divider * bounds.width, visible.minX), visible.maxX)
        handle.frame = CGRect(x: x - 22, y: visible.minY, width: 44, height: visible.height)
        handle.alpha = isHolding ? 0 : 1
        resultLabel.alpha = isHolding ? 0 : 1
        let edge = isHolding || resultView.image == nil ? content.bounds.width : convert(CGPoint(x: x, y: 0), to: content).x
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        originalMask.frame = CGRect(x: 0, y: 0, width: max(0, edge), height: content.bounds.height)
        CATransaction.commit()
    }

    // MARK: Gestures

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { updateDivider() }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        center()
        updateDivider()
    }

    @objc private func dragDivider(_ pan: UIPanGestureRecognizer) {
        setDivider(pan.location(in: self).x / max(1, bounds.width))
    }

    private func setDivider(_ value: CGFloat) {
        divider = value.clamped01
        handle.accessibilityValue = Double(divider).formatted(.percent.precision(.fractionLength(0)))
        updateDivider()
    }

    @objc private func holdOriginal(_ press: UILongPressGestureRecognizer) {
        guard !handle.isHidden else { return }
        switch press.state {
        case .began: isHolding = true
        case .ended, .cancelled, .failed: isHolding = false
        default: return
        }
        updateDivider()
    }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        if scroll.zoomScale > 1 { return scroll.setZoomScale(1, animated: true) }
        let p = tap.location(in: content), w = scroll.bounds.width / 4, h = scroll.bounds.height / 4
        scroll.zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
    }

    // MARK: Parts

    private func buildHandle() {
        let line = UIView()
        line.backgroundColor = .white
        line.layer.shadowOpacity = 0.4
        line.layer.shadowRadius = 2
        line.layer.shadowOffset = .zero
        let knob = UIImageView(image: UIImage(systemName: "chevron.left.chevron.right",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)))
        knob.contentMode = .center
        knob.tintColor = .black
        knob.backgroundColor = .white
        knob.layer.cornerRadius = 17
        knob.layer.shadowOpacity = 0.3
        knob.layer.shadowRadius = 3
        knob.layer.shadowOffset = .zero
        for view in [line, knob] {
            view.translatesAutoresizingMaskIntoConstraints = false
            handle.addSubview(view)
        }
        NSLayoutConstraint.activate([
            line.widthAnchor.constraint(equalToConstant: 2),
            line.centerXAnchor.constraint(equalTo: handle.centerXAnchor),
            line.topAnchor.constraint(equalTo: handle.topAnchor),
            line.bottomAnchor.constraint(equalTo: handle.bottomAnchor),
            knob.widthAnchor.constraint(equalToConstant: 34),
            knob.heightAnchor.constraint(equalToConstant: 34),
            knob.centerXAnchor.constraint(equalTo: handle.centerXAnchor),
            knob.centerYAnchor.constraint(equalTo: handle.centerYAnchor),
        ])
        handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragDivider(_:))))
        handle.isAccessibilityElement = true
        handle.accessibilityLabel = String(localized: "Compare slider")
        handle.accessibilityTraits = .adjustable
        handle.step = { [weak self] in guard let self else { return }; setDivider(divider + $0) }
        addSubview(handle)
    }

    private static func badge(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = "  \(text)  "
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        label.layer.cornerRadius = 6
        label.clipsToBounds = true
        label.sizeToFit()
        label.frame.size.height += 8
        return label
    }
}
