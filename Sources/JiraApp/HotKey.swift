import AppKit
import Carbon.HIToolbox

/// A key that opens the search from any app. Carbon's hot keys need no permission to watch the keyboard.
@MainActor
final class HotKey {
    /// Those Rectangle, browsers and the input menu leave free.
    enum Choice: String, CaseIterable {
        case controlCommand, optionShift, controlOptionCommand, none

        static let key = "hotKey"
        static var saved: Choice { UserDefaults.standard.string(forKey: key).flatMap(Choice.init) ?? .controlCommand }

        var name: String {
            switch self {
            case .controlCommand: "⌃⌘J"
            case .optionShift: "⌥⇧J"
            case .controlOptionCommand: "⌃⌥⌘J"
            case .none: "쓰지 않음"
            }
        }

        fileprivate var modifiers: Int? {
            switch self {
            case .controlCommand: controlKey | cmdKey
            case .optionShift: optionKey | shiftKey
            case .controlOptionCommand: controlKey | optionKey | cmdKey
            case .none: nil
            }
        }
    }

    static let shared = HotKey()
    var action: () -> Void = {}
    private var registered: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// Returns false when the system refuses the key.
    @discardableResult
    func use(_ choice: Choice) -> Bool {
        if let registered { UnregisterEventHotKey(registered) }
        registered = nil
        guard let modifiers = choice.modifiers else { return true }
        if handler == nil {
            var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            // Comes on the main thread, where the application's events are handled.
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { HotKey.shared.action() }
                return noErr
            }, 1, &pressed, nil, &handler)
            guard status == noErr else { return false }
        }
        let id = EventHotKeyID(signature: 0x4A46_4E44, id: 1)
        return RegisterEventHotKey(UInt32(kVK_ANSI_J), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &registered) == noErr
    }
}
