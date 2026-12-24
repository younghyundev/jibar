import AppKit
import Carbon.HIToolbox
import JiraCore

/// The key that opens the search bar from any app. Carbon's hot keys need no permission to watch the keyboard.
@MainActor
final class HotKey {
    static let shared = HotKey()
    private static let key = "searchBarShortcut"

    /// Nil when none is wanted.
    static var saved: Shortcut? {
        get {
            guard let text = UserDefaults.standard.string(forKey: key) else { return .standard }
            return text.isEmpty ? nil : Shortcut(saved: text) ?? .standard
        }
        set { UserDefaults.standard.set(newValue?.saved ?? "", forKey: key) }
    }

    var action: () -> Void = {}
    private var registered: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// Returns false when the system refuses the key.
    @discardableResult
    func use(_ shortcut: Shortcut?) -> Bool {
        if let registered { UnregisterEventHotKey(registered) }
        registered = nil
        guard let shortcut else { return true }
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
        return RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(shortcut.carbonModifiers), id, GetApplicationEventTarget(), 0, &registered) == noErr
    }
}

extension Shortcut {
    init(_ event: NSEvent) {
        let pairs: [(NSEvent.ModifierFlags, Modifiers)] = [(.control, .control), (.option, .option), (.shift, .shift), (.command, .command)]
        self.init(keyCode: Int(event.keyCode), modifiers: Modifiers(pairs.filter { event.modifierFlags.contains($0.0) }.map(\.1)))
    }

    fileprivate var carbonModifiers: Int {
        [(Modifiers.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)].filter { modifiers.contains($0.0) }.reduce(0) { $0 | $1.1 }
    }

    /// macOS itself has it, for Spotlight or for screenshots, say.
    @MainActor var isTakenBySystem: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true && $0[kHISymbolicHotKeyCode] as? Int == keyCode
                && ($0[kHISymbolicHotKeyModifiers] as? Int).map { $0 & (controlKey | optionKey | shiftKey | cmdKey) } == carbonModifiers
        }
    }

    /// With the letter on the keyboard, also while Korean is being typed.
    @MainActor var text: String { text(letter: letter) }

    @MainActor private var letter: String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters)
        }
        let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return status == noErr && !text.isEmpty ? text : nil
    }
}
