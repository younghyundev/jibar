import AppKit
import JiraCore
import SwiftUI

/// AppKit's own field: it gets a key as a command only when the input method has no use for it, such as in its list of Hanja.
struct QuickField: NSViewRepresentable {
    @Binding var text: String
    let size: CGFloat
    let label: String
    let command: (Selector) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = Field()
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: size); field.placeholderString = localized("티켓 검색")
        field.usesSingleLineMode = true; field.cell?.isScrollable = true; field.cell?.wraps = false
        field.setAccessibilityLabel(label)
        field.delegate = context.coordinator
        context.coordinator.watch(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.font?.pointSize != size { field.font = .systemFont(ofSize: size) }
        // Not while they are the same: setting it would end a syllable being composed.
        if (field.currentEditor()?.string ?? field.stringValue) != text { field.stringValue = text }
    }

    /// The first time, the panel has the keyboard before the field is in it.
    private final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window?.isKeyWindow == true { window?.makeFirstResponder(self) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QuickField
        private weak var field: NSTextField?

        init(_ parent: QuickField) { self.parent = parent }

        func watch(_ field: NSTextField) {
            self.field = field
            NotificationCenter.default.addObserver(self, selector: #selector(becameKey), name: NSWindow.didBecomeKeyNotification, object: nil)
        }

        @objc private func becameKey(_ notification: Notification) {
            if let field, let window = field.window, notification.object as? NSWindow === window { window.makeFirstResponder(field) }
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field { parent.text = field.currentEditor()?.string ?? field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool { parent.command(selector) }
    }
}
