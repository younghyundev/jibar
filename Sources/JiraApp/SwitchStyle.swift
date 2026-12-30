import SwiftUI

/// The switch of the settings. The system's own can't be told how to move, so it is there out of sight, for the pointer, the keyboard and VoiceOver, and over it is drawn one whose knob swings a little.
struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            Switch(isOn: configuration.$isOn)
        } label: { configuration.label }
            // As one, like the system's own.
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }

    private struct Switch: View {
        @Binding var isOn: Bool
        @FocusState private var isFocused: Bool

        var body: some View {
            Drawing(isOn: isOn, isFocused: isFocused)
                // Not `opacity`: what can hardly be seen isn't clicked.
                .overlay { Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden().controlSize(.mini).focused($isFocused).colorMultiply(.clear) }
        }
    }

    private struct Drawing: View {
        let isOn: Bool
        let isFocused: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.appearsActive) private var isActive
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            Capsule().fill(.primary.opacity(isOn ? 0.3 : 0.14))
                .overlay { Capsule().fill(.tint).opacity(isOn && isActive ? 1 : 0) }
                .overlay { if contrast == .increased { Capsule().strokeBorder(.primary.opacity(0.6)) } }
                .animation(Motion.fade(0.15), value: isOn)
                .overlay {
                    Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5).padding(1)
                        .frame(width: 15, height: 15).offset(x: isOn ? 5.5 : -5.5)
                        .animation(Motion.isReduced ? nil : .timingCurve(0.34, 1.35, 0.64, 1, duration: 0.35), value: isOn)
                }
                .frame(width: 26, height: 15).opacity(isEnabled ? 1 : 0.5)
                .overlay { if isFocused { Capsule().stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).padding(-2.5) } }
        }
    }
}
