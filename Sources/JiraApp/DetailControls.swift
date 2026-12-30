import JiraCore
import SwiftUI

/// The boxes and buttons of the details. A gray box around a value means that it can be changed.
struct DetailCard<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.isOverBackdrop) private var isOverBackdrop
    /// In the dark it lets through what is behind it anyway.
    private var fill: Color {
        let light = NSColor(white: 1, alpha: isOverBackdrop ? 0.5 : 1)
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.06) : light })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
    }
}

extension EnvironmentValues {
    /// In a window that shows a blur of what is behind it, a card does too.
    @Entry var isOverBackdrop = false
}

struct DetailName: View {
    let text: String
    init(_ text: String) { self.text = text }
    // The value next to it says it too.
    var body: some View { Text(text).scaledFont(11, .medium).foregroundStyle(.secondary).accessibilityHidden(true) }
}

extension View {
    /// Read out as one value with its name, where there is no button that says it.
    func spoken(_ name: String, _ value: String?) -> some View {
        accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(value ?? localized("없음"))
    }
}

/// The gray of what can be changed, darker under the pointer.
struct ControlStyle: ButtonStyle {
    var tint: Color = .primary
    var radius: CGFloat = 6
    var rest = 0.07
    @State private var isOver = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(tint.opacity(isEnabled && (isOver || configuration.isPressed) ? rest + 0.07 : rest), in: .rect(cornerRadius: radius))
            .contentShape(.rect(cornerRadius: radius)).presses(configuration.isPressed, isOver: isOver).onHover { isOver = $0 }
    }
}

/// A value, with the arrows of a pop-up button where a click opens a list.
struct DetailValue: View {
    let text: String?
    /// Stands for a value that is not there: what a click does, if it does anything.
    var missing = localized("없음")
    var person: Choice?
    var isPerson = false
    let canEdit: Bool
    var hasArrows = true
    @AppStorage(Zoom.key) private var zoom = 1.0

    var body: some View {
        HStack(spacing: 6) {
            if let person { Avatar(name: person.name, url: person.avatar) } else if isPerson {
                Image(systemName: "person.crop.circle.dashed").scaledFont(16).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Text(text ?? missing).lineLimit(1).truncationMode(.tail).foregroundStyle(text == nil ? .secondary : .primary)
            if canEdit, hasArrows { ChangeMark() }
        }
        .scaledFont(12).padding(.horizontal, canEdit ? 7 : 0).frame(minHeight: 24 * zoom)
    }
}

struct ChangeMark: View {
    var body: some View { Image(systemName: "chevron.up.chevron.down").scaledFont(9, .semibold).foregroundStyle(.secondary).accessibilityHidden(true) }
}

/// Not gray: a click does nothing.
struct Tag: View {
    let text: String

    var body: some View {
        Text(text).scaledFont(11).lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, 7).padding(.vertical, 3).overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.tertiary) }.help(text)
    }
}

/// Opens the list in which items are added and taken off.
struct PlusMark: View {
    @AppStorage(Zoom.key) private var zoom = 1.0
    var body: some View { Image(systemName: "plus").scaledFont(9, .semibold).foregroundStyle(.secondary).frame(width: 24 * zoom, height: 20 * zoom) }
}

/// A row that goes on in the next line when it is full.
struct Flow: Layout {
    var spacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, places(width: bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private func places(width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0
        return subviews.map { view in
            let wanted = view.sizeThatFits(.unspecified)
            let size = wanted.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : wanted
            if x > 0, x + size.width > width { x = 0; y += height + spacing; height = 0 }
            defer { x += size.width + spacing; height = max(height, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
