import AppKit
import SwiftUI

/// How things move here: quick, and at rest without a bounce. The curve and times follow transitions.dev.
/// Nothing moves that is used all day from the keyboard: the search bar, the arrow keys, going to another issue.
@MainActor
enum Motion {
    /// "동작 줄이기" in the system's settings.
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// To another place or size.
    static func move(_ seconds: Double = 0.25) -> Animation? { isReduced ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: seconds) }
    /// In or out of sight, or to another color.
    static func fade(_ seconds: Double = 0.2) -> Animation? { isReduced ? nil : .easeOut(duration: seconds) }

    /// For what joins or leaves a list: it goes first and the gap closes after it, or the gap opens first.
    static var row: AnyTransition {
        isReduced ? .identity : .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.15)), removal: .opacity.animation(.easeOut(duration: 0.15)))
    }
    static var rows: Animation? { move(0.22)?.delay(0.1) }
}

/// The new content comes from the side its tab is on. The old one is gone at once, so the two never share the room.
private struct Arrival: ViewModifier {
    let place: Int

    private struct Shift { var opacity = 1.0, x = 0.0 }

    func body(content: Content) -> some View {
        let isStill = Motion.isReduced
        return content.keyframeAnimator(initialValue: Shift(), trigger: place) { view, shift in
            view.opacity(isStill ? 1 : shift.opacity).offset(x: isStill ? 0 : shift.x)
        } keyframes: { _ in
            KeyframeTrack(\.opacity) { MoveKeyframe(0); LinearKeyframe(1, duration: 0.2, timingCurve: .easeOut) }
            KeyframeTrack(\.x) { MoveKeyframe(place == 0 ? -8 : 8); LinearKeyframe(0, duration: 0.25, timingCurve: .bezier(startControlPoint: UnitPoint(x: 0.22, y: 1), endControlPoint: UnitPoint(x: 0.36, y: 1))) }
        }
    }
}

extension View {
    /// `place` is that of the shown tab, from 0.
    func arrives(at place: Int) -> some View { modifier(Arrival(place: place)) }
}

/// Gray under the pointer, and a little smaller while it is pressed.
struct PressStyle: ButtonStyle {
    var fill = AnyShapeStyle(.quaternary)
    var scale = 0.95
    @State private var isOver = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(fill.opacity(isEnabled && (isOver || configuration.isPressed) ? 1 : 0), in: .rect(cornerRadius: 6)).contentShape(.rect)
            .presses(configuration.isPressed, isOver: isOver, scale: scale).onHover { isOver = $0 }
    }
}

extension View {
    /// Down at once, back a little slower; the color comes faster than it goes.
    func presses(_ isPressed: Bool, isOver: Bool, scale: Double = 0.97) -> some View {
        self.animation(Motion.fade(isOver ? 0.12 : 0.2), value: isOver)
            .scaleEffect(isPressed && !Motion.isReduced ? scale : 1).animation(Motion.move(isPressed ? 0.08 : 0.15), value: isPressed)
    }
}
