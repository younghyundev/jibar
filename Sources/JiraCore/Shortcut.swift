import Foundation

/// A key with the ones held down with it, for the whole system.
public struct Shortcut: Equatable, Sendable {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1), option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4), command = Modifiers(rawValue: 8)
    }

    public static let standard = Shortcut(keyCode: 38, modifiers: [.control, .command])

    public let keyCode: Int
    public let modifiers: Modifiers

    public init(keyCode: Int, modifiers: Modifiers) { self.keyCode = keyCode; self.modifiers = modifiers }

    // MARK: Saving

    /// `nil` when it isn't one of ours; the empty text means that none is wanted.
    public init?(saved: String) {
        let parts = saved.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 2, let key = parts[0], let held = parts[1], 0..<128 ~= key, 0..<16 ~= held else { return nil }
        self.init(keyCode: key, modifiers: Modifiers(rawValue: held))
        guard problem == nil else { return nil }
    }

    public var saved: String { "\(keyCode)-\(modifiers.rawValue)" }

    // MARK: Which will do

    private static let functionKeys: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    private static let space = 49
    /// The arrows, tab, return, delete and those that turn pages: with ⇧ they select or go back everywhere.
    private static let movingKeys: Set<Int> = [123, 124, 125, 126, 48, 36, 76, 51, 117, 115, 119, 116, 121]

    /// The same in most Mac apps. What a single app's menus have can't be known here.
    private static let common: [(Modifiers, Set<Int>)] = [
        // Full screen, lock, look up, emoji.
        ([.control, .command], [3, 12, 2, 49]),
        // Hide others, inspector, close all, minimize all, force quit, the Dock, move or paste the style.
        ([.option, .command], [4, 34, 13, 46, 53, 2, 9]),
    ]

    /// Why it can't be used, or nil. It is taken from every app, so it must not be one that is typed or that apps share.
    public var problem: String? {
        if Self.functionKeys.contains(keyCode) || (keyCode == Self.space && modifiers == .option) { return nil }
        let strong = modifiers.subtracting(.shift)
        if strong.isEmpty { return localized("⌃, ⌥, ⌘ 가운데 하나 이상과 함께 누르세요.") }
        // Such as redo, ⇧⌘Z.
        let isShared = strong == .command && keyCode != Self.space || Self.movingKeys.contains(keyCode)
        if Self.common.contains(where: { $0.0 == modifiers && $0.1.contains(keyCode) }) {
            return localized("여러 Mac 앱이 함께 쓰는 단축키입니다. 다른 것을 누르세요.")
        }
        if strong.rawValue.nonzeroBitCount < 2, !modifiers.contains(.shift) || isShared {
            return localized("다른 앱에서 쓰는 키와 겹치기 쉽습니다. ⌃, ⌥, ⌘ 가운데 둘 이상과 함께 누르세요.")
        }
        return nil
    }

    // MARK: Showing

    private static let names: [Int: String] = [
        49: "Space", 36: "↩", 76: "⌅", 48: "⇥", 51: "⌫", 117: "⌦", 53: "esc", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    /// `letter` is what the key types on the user's keyboard.
    public func text(letter: String?) -> String {
        let held = [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].filter { modifiers.contains($0.0) }.map(\.1).joined()
        return held + (Self.names[keyCode] ?? letter?.uppercased() ?? "#\(keyCode)")
    }
}
