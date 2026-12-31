import JiraCore
import SwiftUI

/// The images that go with a comment, under its text.
struct ImageShelf: View {
    let images: [DraftImage]
    /// How much of each has gone, while the comment is sent; else nil.
    let uploaded: [DraftImage.ID: Double]?
    let remove: (DraftImage.ID) -> Void
    @AppStorage(Zoom.key) private var zoom = 1.0

    var body: some View {
        Flow(spacing: 10) {
            ForEach(images) { image in
                Thumbnail(image: image, uploaded: uploaded.map { $0[image.id] ?? 0 }) { remove(image.id) }
                    .transition(Motion.isReduced ? .opacity : .asymmetric(insertion: .identity, removal: .scale(scale: 0.5).combined(with: .opacity).animation(.easeOut(duration: 0.15))))
            }
        }
        // The others close the gap, or make room.
        .animation(Motion.move(0.24), value: images.map(\.id))
        .padding(.horizontal, 13).padding(.top, 8).padding(.bottom, 12)
        // Of one row also while it is empty, so that the room for the first image is known.
        .frame(maxWidth: .infinity, minHeight: 56 * zoom + 20, alignment: .topLeading)
        .accessibilityElement(children: .contain).accessibilityLabel("첨부할 이미지")
    }
}

private struct Thumbnail: View {
    let image: DraftImage
    let uploaded: Double?
    let remove: () -> Void
    @AppStorage(Zoom.key) private var zoom = 1.0
    @Environment(\.displayScale) private var scale
    @State private var picture: CGImage?
    @State private var isShown = false
    /// It has just been put in. Those that were there when the field came back stay still.
    @State private var isNew: Bool

    init(image: DraftImage, uploaded: Double?, remove: @escaping () -> Void) {
        self.image = image; self.uploaded = uploaded; self.remove = remove
        _isNew = State(initialValue: Date.now.timeIntervalSince(image.added) < 1)
    }

    private struct Pose { var opacity = 1.0, y = 0.0, scale = 1.0 }
    private var moves: Bool { isNew && !Motion.isReduced }

    var body: some View {
        let moves = moves
        return Color(nsColor: .quaternarySystemFill)
            .overlay { if let picture { Image(decorative: picture, scale: scale).resizable().scaledToFill().transition(.opacity) } }
            .frame(width: 84 * zoom, height: 56 * zoom)
            .opacity(uploaded == nil ? 1 : 0.45).animation(Motion.fade(), value: uploaded == nil)
            .clipShape(.rect(cornerRadius: 7)).overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.separator) }
            .overlay { if let uploaded { Ring(share: uploaded).transition(.opacity) } }
            .accessibilityElement().accessibilityLabel(image.name).accessibilityAddTraits(.isImage)
            .accessibilityValue(uploaded.map { localized("\(Int($0 * 100))% 올라감") } ?? "").help(image.name)
            .overlay(alignment: .topTrailing) { if uploaded == nil { cross } }
            .keyframeAnimator(initialValue: Pose(), trigger: isShown) { view, pose in
                view.scaleEffect(moves ? pose.scale : 1).offset(y: moves ? pose.y : 0).opacity(moves ? pose.opacity : 1)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) { MoveKeyframe(0); LinearKeyframe(1, duration: 0.23, timingCurve: .easeOut) }
                KeyframeTrack(\.y) { MoveKeyframe(22); LinearKeyframe(-3, duration: 0.23, timingCurve: .easeOut); LinearKeyframe(0, duration: 0.15, timingCurve: .easeOut) }
                KeyframeTrack(\.scale) { MoveKeyframe(0.72); LinearKeyframe(1.06, duration: 0.23, timingCurve: .easeOut); LinearKeyframe(1, duration: 0.15, timingCurve: .easeOut) }
            }
            // Until the movement has begun.
            .opacity(isShown || !moves ? 1 : 0)
            .onAppear { isShown = true }
            .task {
                let image = image, side = 84 * zoom * scale * 1.5
                picture = await Task.detached { ImageImport.thumbnail(image, side: side) }.value
            }
    }

    private var cross: some View {
        Button("\(image.name) 빼기", systemImage: "xmark", action: remove).labelStyle(.iconOnly).buttonStyle(CrossStyle())
            .help("이미지 빼기").offset(x: 7, y: -7).modifier(Late(isNew: moves))
    }

    /// Comes when the image is in its place.
    private struct Late: ViewModifier {
        let isNew: Bool
        @State private var isHere = false

        func body(content: Content) -> some View {
            content.scaleEffect(isHere || !isNew ? 1 : 0.5).opacity(isHere || !isNew ? 1 : 0)
                .onAppear { withAnimation(Motion.move(0.2)?.delay(0.26)) { isHere = true } }
        }
    }

    private struct CrossStyle: ButtonStyle {
        @State private var isOver = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.system(size: 9, weight: .bold)).foregroundStyle(.white).frame(width: 20, height: 20)
                .background(Color(white: isOver ? 0.15 : 0.3), in: .circle).overlay { Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5) }
                .contentShape(.circle.inset(by: -4)).presses(configuration.isPressed, isOver: isOver, scale: 0.9).onHover { isOver = $0 }.pointerStyle(.link)
        }
    }
}

private struct Ring: View {
    let share: Double

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.65))
            Circle().stroke(.white.opacity(0.3), lineWidth: 2.4).padding(5)
            Circle().trim(from: 0, to: max(share, 0.06)).stroke(.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round)).rotationEffect(.degrees(-90)).padding(5)
                .animation(Motion.isReduced ? nil : .linear(duration: 0.2), value: share)
        }
        .frame(width: 26, height: 26).accessibilityHidden(true)
    }
}
