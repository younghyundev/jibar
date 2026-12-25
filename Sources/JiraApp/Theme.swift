import JiraCore
import AppKit

/// The look of every window. The dinosaur keeps the menu bar's own.
enum Theme: String, CaseIterable {
    case system, light, dark

    static let key = "theme"
    static var chosen: Theme { UserDefaults.standard.string(forKey: key).flatMap(Theme.init) ?? .system }

    var name: String {
        switch self {
        case .system: localized("시스템 설정")
        case .light: localized("라이트")
        case .dark: localized("다크")
        }
    }

    @MainActor func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
