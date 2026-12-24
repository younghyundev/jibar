import SwiftUI

/// The size of everything in the window, changed with ⌘+, ⌘− and ⌘0 and kept between launches.
enum Zoom {
    static let key = "zoom"
    private static let steps = [0.8, 0.9, 1, 1.1, 1.25, 1.4, 1.6, 1.8, 2]

    static func larger(_ zoom: Double) -> Double { steps.first { $0 > zoom + 0.01 } ?? zoom }
    static func smaller(_ zoom: Double) -> Double { steps.last { $0 < zoom - 0.01 } ?? zoom }
}

struct ZoomCommands: Commands {
    @AppStorage(Zoom.key) private var zoom = 1.0

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button("확대") { zoom = Zoom.larger(zoom) }.keyboardShortcut("+")
            Button("축소") { zoom = Zoom.smaller(zoom) }.keyboardShortcut("-")
            Button("실제 크기") { zoom = 1 }.keyboardShortcut("0")
            Divider()
        }
    }
}

private struct ScaledFont: ViewModifier {
    @AppStorage(Zoom.key) private var zoom = 1.0
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View { content.font(.system(size: size * zoom, weight: weight)) }
}

extension View {
    func scaledFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View { modifier(ScaledFont(size: size, weight: weight)) }
}
