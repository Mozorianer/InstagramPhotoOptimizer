import AVKit
import CoreImage
import SwiftUI

/// The selected photo or video: compare with the original, rotate, move the crop.
struct DetailView: View {
    let photo: Photo
    @Environment(Library.self) private var library

    private enum Tab: Hashable { case compare, crop, play }
    @State private var tab = Tab.compare
    /// Already rotated.
    @State private var original: CGImage?
    @State private var result: CGImage?
    @State private var isHolding = false
    /// Compared moment of a video, in seconds.
    @State private var time = 0.0
    @State private var player: AVPlayer?

    private struct Request: Equatable {
        let url: URL?
        let time: Double
        var turns = 0
    }

    var body: some View {
        let layout = photo.layout(library.settings)
        let isVideo = photo.kind == .video
        let shown = tab == .crop && !layout.isCropped ? Tab.compare : tab
        VStack(spacing: 12) {
            HStack {
                if layout.isCropped || isVideo {
                    Picker("View", selection: Binding(get: { shown }, set: { tab = $0 })) {
                        Text("Compare").tag(Tab.compare)
                        if isVideo { Text("Play").tag(Tab.play) }
                        if layout.isCropped { Text("Move crop").tag(Tab.crop) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Spacer()
                Button { rotate(3) } label: { Label("Rotate left", systemImage: "rotate.left") }.help("Rotate left")
                Button { rotate(1) } label: { Label("Rotate right", systemImage: "rotate.right") }.help("Rotate right")
            }
            .labelStyle(.iconOnly)

            ZStack {
                switch shown {
                case .compare: compare(layout)
                case .crop:
                    if let original {
                        CropView(image: Image(decorative: original, scale: 1), layout: layout, source: photo.turnedSize) { focus in
                            library.update(photo.id) { $0.focus = focus }
                        }
                    } else { ProgressView() }
                case .play:
                    if photo.result != nil, let player { PlayerView(player: player) } else { working }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isVideo, shown == .compare, photo.duration > 0.2 {
                Slider(value: $time, in: 0...max(0.1, photo.duration - 0.1)) { Text("Position in the video") }.labelsHidden()
            }
            details(shown)
        }
        .padding(16)
        .task(id: Request(url: photo.source, time: time, turns: photo.edit.turns)) {
            let turns = photo.edit.turns
            if let image = await load(photo.source) {
                let turned = await Task.detached { image.turned(turns) }.value
                if !Task.isCancelled { original = turned }
            }
        }
        .task(id: Request(url: photo.result?.url, time: time)) {
            // The old picture stays until the new one is ready, so the zoom is kept.
            if let url = photo.result?.url, let image = await load(url) { result = image }
        }
        .onChange(of: photo.result?.url, initial: true) { _, url in
            player?.pause()
            player = isVideo ? url.map { AVPlayer(url: $0) } : nil
        }
        .onChange(of: tab) { player?.pause() }
        .onDisappear { player?.pause() }
    }

    @ViewBuilder private func compare(_ layout: Layout) -> some View {
        // Right after a change of format the old result still has the old shape.
        let current = result.flatMap { layout.fits(width: $0.width, height: $0.height) ? $0 : nil }
        CompareView(original: original, result: current, layout: layout, source: photo.turnedSize) { isHolding = $0 }
            .overlay(alignment: .topLeading) { badge("Original") }
            .overlay(alignment: .topTrailing) { if !isHolding { badge("Optimized") } }
        if let error = photo.error {
            ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
        } else if photo.result == nil {
            working
        }
    }

    private func badge(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
            .padding(8)
            .allowsHitTesting(false)
            .opacity(original != nil && result != nil ? 1 : 0)
    }

    private var working: some View {
        Group {
            if photo.progress > 0 {
                ProgressView(value: photo.progress) { Text("Optimizing …") }.frame(width: 180)
            } else { ProgressView() }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func details(_ tab: Tab) -> some View {
        VStack(spacing: 4) {
            if tab == .crop {
                Text("Drag the photo to choose the visible part.")
            } else {
                Text(verbatim: summary).foregroundStyle(.primary).textSelection(.enabled)
                if let r = photo.result, tab == .compare {
                    if r.isCopy {
                        Text("Already ideal, taken over without quality loss.")
                    } else {
                        Text("Hold to see the original. Pinch or double-click to zoom.")
                    }
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }

    private var summary: String {
        func line(_ w: Int, _ h: Int, _ bytes: Int) -> String { "\(w) × \(h) · \(bytes.formatted(.byteCount(style: .file)))" }
        let before = line(Int(photo.sourceSize.width), Int(photo.sourceSize.height), photo.sourceBytes)
        guard let r = photo.result else { return before }
        return "\(before)  →  \(line(r.width, r.height, r.bytes))\(r.isHDR ? " · HDR" : "")"
    }

    private func rotate(_ turns: Int) {
        // The old pictures no longer match the rotated layout.
        original = nil
        result = nil
        library.update(photo.id) {
            $0.turns = ($0.turns + turns) % 4
            $0.focus = CGPoint(x: 0.5, y: 0.5)
        }
    }

    private func load(_ url: URL) async -> CGImage? {
        guard photo.kind == .video else { return await Task.detached { Thumbnail.make(url, maxPixel: 4096) }.value }
        let seconds = time
        // Wait until the slider rests for a moment.
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return nil }
        let image = await VideoInfo.frame(of: url, at: seconds, maxPixel: 4096)
        return Task.isCancelled ? nil : image
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView { AVPlayerView() }
    func updateNSView(_ view: AVPlayerView, context: Context) { if view.player !== player { view.player = player } }
}

private extension CGImage {
    /// Clockwise quarter turns.
    func turned(_ turns: Int) -> CGImage {
        guard turns % 4 != 0 else { return self }
        let image = CIImage(cgImage: self).oriented([.up, .right, .down, .left][turns % 4])
        return CIContext().createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: colorSpace) ?? self
    }
}
