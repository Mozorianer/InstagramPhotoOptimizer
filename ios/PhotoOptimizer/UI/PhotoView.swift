import AVKit
import SwiftUI

/// One photo or video: compare with the original, rotate, move the crop.
struct PhotoView: View {
    let id: Photo.ID
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    private enum Tab: Hashable { case compare, crop, play }
    @State private var tab = Tab.compare
    @State private var original: UIImage?
    @State private var result: UIImage?
    /// Compared moment of a video, in seconds.
    @State private var time = 0.0
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            if let photo = library.photos.first(where: { $0.id == id }) {
                content(photo)
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
    }

    private struct FrameRequest: Equatable {
        let url: URL?
        let time: Double
    }

    private func content(_ photo: Photo) -> some View {
        let layout = photo.layout(library.settings)
        let isVideo = photo.kind == .video
        // The crop tab disappears when the photo already has the right shape.
        let shown = tab == .crop && !layout.isCropped ? Tab.compare : tab
        return VStack(spacing: 12) {
            if layout.isCropped || isVideo {
                Picker("View", selection: Binding(get: { shown }, set: { tab = $0 })) {
                    Text("Compare").tag(Tab.compare)
                    if isVideo { Text("Play").tag(Tab.play) }
                    if layout.isCropped { Text("Move crop").tag(Tab.crop) }
                }
                .pickerStyle(.segmented)
            }

            ZStack {
                switch shown {
                case .compare:
                    CompareView(original: original?.turned(photo.edit.turns), result: result, layout: layout, source: photo.turnedSize)
                    if let error = photo.error {
                        ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
                    } else if photo.result == nil {
                        working(photo)
                    }
                case .crop:
                    if let original {
                        CropView(image: original.turned(photo.edit.turns), layout: layout, source: photo.turnedSize) { focus in
                            library.update(id) { $0.focus = focus }
                        }
                    } else { ProgressView().controlSize(.large) }
                case .play:
                    if photo.result != nil, let player { VideoPlayer(player: player) } else { working(photo) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            if isVideo, shown == .compare, photo.duration > 0.2 {
                Slider(value: $time, in: 0...max(0.1, photo.duration - 0.1)) { Text("Position in the video") }
            }
            details(photo, shown)
            actions(photo)
        }
        .padding(16)
        .navigationTitle(isVideo ? Text("Video") : Text("Photo"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(role: .destructive) { library.remove(id); dismiss() } label: { Label("Remove", systemImage: "trash") }
            }
            ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) }
        }
        .task(id: FrameRequest(url: photo.source, time: time)) { await load(photo.source, isVideo) { original = $0 } }
        .task(id: FrameRequest(url: photo.result?.url, time: time)) {
            // The old picture stays until the new one is ready, so the zoom is kept.
            if let url = photo.result?.url { await load(url, isVideo) { result = $0 } }
        }
        .onChange(of: photo.result?.url, initial: true) { _, url in
            player?.pause()
            player = isVideo ? url.map { AVPlayer(url: $0) } : nil
        }
        .onChange(of: tab) { player?.pause() }
        .onDisappear { player?.pause() }
    }

    private func load(_ url: URL, _ isVideo: Bool, _ show: (UIImage) -> Void) async {
        let seconds = time
        if isVideo {
            // Wait until the slider rests for a moment.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
        }
        let image = isVideo
            ? await VideoInfo.frame(of: url, at: seconds, maxPixel: 4096)
            : await Task.detached { Thumbnail.make(url, maxPixel: 4096) }.value
        guard !Task.isCancelled, let image else { return }
        show(UIImage(cgImage: image))
    }

    @ViewBuilder private func working(_ photo: Photo) -> some View {
        Group {
            if photo.kind == .video, photo.progress > 0 {
                ProgressView(value: photo.progress) { Text("Optimizing …") }.frame(width: 180)
            } else { ProgressView().controlSize(.large) }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private func details(_ photo: Photo, _ tab: Tab) -> some View {
        VStack(spacing: 4) {
            if tab == .crop {
                Text("Drag the photo to choose the visible part.")
            } else {
                Text(verbatim: summary(photo)).foregroundStyle(.primary)
                if let r = photo.result, tab == .compare {
                    if r.isCopy {
                        Text("Already ideal, taken over without quality loss.")
                    } else {
                        Text("Hold to see the original. Pinch to zoom.")
                    }
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .multilineTextAlignment(.center)
    }

    private func summary(_ photo: Photo) -> String {
        func line(_ w: Int, _ h: Int, _ bytes: Int) -> String { "\(w) × \(h) · \(bytes.formatted(.byteCount(style: .file)))" }
        let before = line(Int(photo.sourceSize.width), Int(photo.sourceSize.height), photo.sourceBytes)
        guard let r = photo.result else { return before }
        return "\(before)  →  \(line(r.width, r.height, r.bytes))\(r.isHDR ? " · HDR" : "")"
    }

    private func actions(_ photo: Photo) -> some View {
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

    private func rotate(_ turns: Int) {
        // The old result no longer matches the rotated original.
        result = nil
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

private extension UIImage {
    func turned(_ turns: Int) -> UIImage {
        guard turns % 4 != 0, let cgImage else { return self }
        return UIImage(cgImage: cgImage, scale: 1, orientation: [.up, .right, .down, .left][turns % 4])
    }
}
