import AppKit
import JiraCore
import SwiftUI

/// The small signs before the names in the menus for status and priority, and on the buttons that open them.
@MainActor enum MenuMark {
    /// A menu shows an icon in its own colors only when it is a picture that brings them.
    static func dot(_ category: String?) -> NSImage {
        let color = NSColor(StatusLabel.color(category))
        return NSImage(size: NSSize(width: 10, height: 10), flipped: false) { area in
            color.setFill(); NSBezierPath(ovalIn: area.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    static func picture(_ level: PriorityLevel?) -> NSImage { picture(symbol(level), color(level), size: level == nil ? 6 : 10) }

    static func picture(_ name: String, _ color: NSColor, size: CGFloat = 10) -> NSImage {
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: .bold).applying(.init(paletteColors: [color]))
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look)
        // All as wide as each other, so that the names stand in one line.
        return NSImage(size: NSSize(width: 14, height: 14), flipped: false) { area in
            guard let symbol else { return false }
            let size = symbol.size
            symbol.draw(in: NSRect(x: (area.width - size.width) / 2, y: (area.height - size.height) / 2, width: size.width, height: size.height))
            return true
        }
    }

    static func symbol(_ level: PriorityLevel?) -> String {
        switch level {
        case .urgent: "exclamationmark"
        case .highest: "chevron.up.2"
        case .high: "chevron.up"
        case .medium: "equal"
        case .low: "chevron.down"
        case .lowest: "chevron.down.2"
        case .some(.none): "minus"
        case nil: "circle.fill"
        }
    }

    /// Only what presses has a color.
    static func color(_ level: PriorityLevel?) -> NSColor {
        switch level {
        case .urgent, .highest: shade(light: (0.85, 0.18, 0.13), dark: (1, 0.35, 0.31))
        case .high: shade(light: (0.94, 0.42, 0.36), dark: (1, 0.54, 0.49))
        default: .secondaryLabelColor
        }
    }

    private static func shade(light: (Double, Double, Double), dark: (Double, Double, Double)) -> NSColor {
        NSColor(name: nil) {
            let (red, green, blue) = $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        }
    }
}

struct PriorityMark: View {
    let level: PriorityLevel?
    var body: some View {
        Image(systemName: MenuMark.symbol(level)).scaledFont(level == nil ? 6 : 10, .bold).foregroundStyle(Color(nsColor: MenuMark.color(level))).accessibilityHidden(true)
    }
}

/// The steps to other statuses, under what they lead to.
struct MoveItems: View {
    let moves: [Move]
    let choose: (Move) -> Void

    var body: some View {
        ForEach(moves.byCategory) { group in
            if let name = Self.name(group.category) { Section(name) { items(group) } } else { Section { items(group) } }
        }
        .labelStyle(.titleAndIcon)
        if moves.contains(where: \.needsMore) { Text("흐린 항목은 추가 입력이 필요해 브라우저에서만 바꿀 수 있습니다.") }
    }

    private func items(_ group: MoveGroup) -> some View {
        ForEach(group.moves) { move in
            Button { choose(move) } label: {
                Label { Text(move.name == move.status ? move.name : "\(move.name) (\(move.status))") } icon: { Image(nsImage: MenuMark.dot(group.category)) }
            }
            .disabled(move.needsMore)
        }
    }

    private static func name(_ category: String?) -> String? {
        switch category {
        case "new": localized("할 일")
        case "indeterminate": localized("진행 중")
        case "done": localized("완료")
        default: nil
        }
    }
}

struct ChoiceItems: View {
    let choices: [Choice]
    let chosen: [Choice]
    var keepsLast = false
    var hasLevels = false
    let change: (Choice, Bool) -> Void

    var body: some View {
        ForEach(choices) { item in
            let isOn = chosen.contains { $0.id == item.id }
            Toggle(isOn: Binding(get: { isOn }, set: { change(item, $0) })) {
                if hasLevels { Label { Text(item.name) } icon: { Image(nsImage: MenuMark.picture(item.level)) } } else { Text(item.name) }
            }
            .disabled(keepsLast && isOn && chosen.count == 1)
        }
        .labelStyle(.titleAndIcon)
    }
}
