import SwiftUI

/// Shows the used part of the photo; dragging moves the photo behind it.
struct CropView: View {
    let image: Image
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
            image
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
