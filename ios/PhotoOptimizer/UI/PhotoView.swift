import SwiftUI

/// One photo: compare with the original, rotate, move the crop.
struct PhotoView: View {
    let id: Photo.ID
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    private enum Tab: Hashable { case result, original, crop }
    @State private var tab = Tab.result
    @State private var original: UIImage?
    @State private var result: UIImage?

    var body: some View {
        NavigationStack {
            if let photo = library.photos.first(where: { $0.id == id }) {
                content(photo)
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
    }

    private func content(_ photo: Photo) -> some View {
        let layout = photo.layout(library.settings)
        // The crop tab disappears when the photo already has the right shape.
        let shown = tab == .crop && !layout.isCropped ? Tab.result : tab
        return VStack(spacing: 12) {
            Picker("View", selection: Binding(get: { shown }, set: { tab = $0 })) {
                Text("Result").tag(Tab.result)
                Text("Original").tag(Tab.original)
                if layout.isCropped { Text("Move crop").tag(Tab.crop) }
            }
            .pickerStyle(.segmented)

            ZStack {
                switch shown {
                case .result:
                    if let result { ZoomView(image: result) }
                    if photo.error != nil { ContentUnavailableView(photo.error ?? "", systemImage: "exclamationmark.triangle") }
                    else if photo.result == nil { ProgressView().controlSize(.large) }
                case .original:
                    if let original { ZoomView(image: original) } else { ProgressView().controlSize(.large) }
                case .crop:
                    if let original {
                        CropView(image: original.turned(photo.edit.turns), layout: layout, source: photo.turnedSize) { focus in
                            library.update(id) { $0.focus = focus }
                        }
                    } else { ProgressView().controlSize(.large) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            details(photo, shown)
            HStack {
                Button { rotate(3) } label: { Label("Rotate left", systemImage: "rotate.left").frame(maxWidth: .infinity, minHeight: 28) }
                Button { rotate(1) } label: { Label("Rotate right", systemImage: "rotate.right").frame(maxWidth: .infinity, minHeight: 28) }
                ShareLink(items: [photo.result?.url].compactMap { $0 }) {
                    Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 28)
                }
                .disabled(photo.result == nil)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
        }
        .padding(16)
        .navigationTitle("Photo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(role: .destructive) { library.remove(id); dismiss() } label: { Label("Remove", systemImage: "trash") }
            }
            ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) }
        }
        .task(id: photo.source) {
            let url = photo.source
            original = await Task.detached { Thumbnail.make(url, maxPixel: 2400).map { UIImage(cgImage: $0) } }.value
        }
        .task(id: photo.result?.url) {
            guard let url = photo.result?.url else { return }
            result = await Task.detached { Thumbnail.make(url, maxPixel: 4096).map { UIImage(cgImage: $0) } }.value
        }
    }

    @ViewBuilder private func details(_ photo: Photo, _ tab: Tab) -> some View {
        Group {
            switch tab {
            case .crop: Text("Drag the photo to choose the visible part.")
            case .original:
                Text(verbatim: "\(Int(photo.sourceSize.width)) × \(Int(photo.sourceSize.height)) · \(photo.sourceBytes.formatted(.byteCount(style: .file)))")
            case .result:
                if let r = photo.result {
                    let size = "\(r.width) × \(r.height) · \(r.bytes.formatted(.byteCount(style: .file)))\(r.isHDR ? " · HDR" : "")"
                    Text("\(size) · JPEG quality \(Int((r.quality * 100).rounded())) %")
                } else { Text("Optimizing …") }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .multilineTextAlignment(.center)
    }

    private func rotate(_ turns: Int) {
        library.update(id) {
            $0.turns = ($0.turns + turns) % 4
            $0.focus = CGPoint(x: 0.5, y: 0.5)
        }
    }
}

private struct CropView: View {
    let image: UIImage
    let layout: Layout
    let source: CGSize
    let onChange: (CGPoint) -> Void
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / layout.crop.width, geo.size.height / layout.crop.height)
            let window = CGSize(width: layout.crop.width * scale, height: layout.crop.height * scale)
            let full = CGSize(width: source.width * scale, height: source.height * scale)
            let origin = position(scale: scale, full: full, window: window, drag: drag)
            Image(uiImage: image)
                .resizable()
                .frame(width: full.width, height: full.height)
                .offset(x: -origin.x, y: -origin.y)
                .frame(width: window.width, height: window.height, alignment: .topLeading)
                .clipped()
                .contentShape(Rectangle())
                .overlay { RoundedRectangle(cornerRadius: 2).stroke(.white.opacity(0.9), lineWidth: 1) }
                .gesture(DragGesture(minimumDistance: 1)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        let end = position(scale: scale, full: full, window: window, drag: value.translation)
                        let slackX = full.width - window.width, slackY = full.height - window.height
                        onChange(CGPoint(x: slackX > 0.5 ? end.x / slackX : 0.5, y: slackY > 0.5 ? end.y / slackY : 0.5))
                    })
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityLabel("Crop")
    }

    private func position(scale: CGFloat, full: CGSize, window: CGSize, drag: CGSize) -> CGPoint {
        CGPoint(x: min(max(0, layout.crop.minX * scale - drag.width), max(0, full.width - window.width)),
                y: min(max(0, layout.crop.minY * scale - drag.height), max(0, full.height - window.height)))
    }
}

/// Pinch or double-tap to check details.
private struct ZoomView: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.maximumZoomScale = 6
        scroll.delegate = context.coordinator
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        let view = context.coordinator.view
        view.contentMode = .scaleAspectFit
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.addSubview(view)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.toggle(_:)))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        guard context.coordinator.view.image !== image else { return }
        context.coordinator.view.image = image
        scroll.setZoomScale(1, animated: false)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let view = UIImageView()

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { view }

        @objc func toggle(_ tap: UITapGestureRecognizer) {
            guard let scroll = tap.view as? UIScrollView else { return }
            if scroll.zoomScale > 1 { return scroll.setZoomScale(1, animated: true) }
            let p = tap.location(in: view), w = scroll.bounds.width / 3, h = scroll.bounds.height / 3
            scroll.zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
        }
    }
}

private extension UIImage {
    func turned(_ turns: Int) -> UIImage {
        guard turns % 4 != 0, let cgImage else { return self }
        return UIImage(cgImage: cgImage, scale: 1, orientation: [.up, .right, .down, .left][turns % 4])
    }
}
