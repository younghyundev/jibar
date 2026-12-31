import AppKit
import JiraCore
import SwiftUI

/// The text field of a comment. The draft is the truth: the view draws it and tells what is typed.
struct DraftEditor: NSViewRepresentable {
    let draft: Draft
    let state: EditorState
    let fontSize: CGFloat
    let isEditable: Bool
    let label: String

    func makeCoordinator() -> Coordinator { Coordinator(state) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        // Not the newer text system: it has no place to draw a list's signs at.
        let view = DraftView(usingTextLayoutManager: false)
        view.autoresizingMask = .width; view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        // Its own undo knows letters only. See `EditorState.keep`.
        view.isRichText = false; view.allowsUndo = false; view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false; view.isAutomaticTextReplacementEnabled = false
        view.textContainerInset = NSSize(width: 8, height: 10)
        view.setAccessibilityLabel(label)
        view.textStorage?.delegate = context.coordinator
        view.state = state
        scroll.documentView = view
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.didScroll), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        state.view = view; state.fontSize = fontSize
        state.show(draft)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.isEditable != isEditable { view.isEditable = isEditable }
        if view.accessibilityLabel() != label { view.setAccessibilityLabel(label) }
        // While Hangul is put together the view is ahead.
        guard !view.hasMarkedText() else { return }
        let isResized = state.fontSize != fontSize
        state.fontSize = fontSize
        if state.shown != draft { state.show(draft) } else if isResized { state.paint() }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        let state: EditorState
        init(_ state: EditorState) { self.state = state }

        @objc func didScroll() { state.placeBar() }

        func textDidBeginEditing(_ notification: Notification) { state.isFocused = true }
        func textDidEndEditing(_ notification: Notification) { state.isFocused = false }

        nonisolated func textStorage(_ storage: NSTextStorage, willProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
            guard mask.contains(.editedCharacters) else { return }
            let new = storage.mutableString.substring(with: range)
            MainActor.assumeIsolated { state.changed(NSRange(location: range.location, length: range.length - delta), to: new) }
        }

        func textDidChange(_ notification: Notification) { state.typed() }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            // A click gives the focus without a change of the text.
            if view.window?.firstResponder === view, !state.isFocused { state.isFocused = true }
            state.moved()
        }

        func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool { state.handle(command) }
    }
}

/// Draws what a line is beside its letters, and knows the keys of the formats.
final class DraftView: NSTextView {
    weak var state: EditorState?
    /// Each step is a group of its own: a sign's turning can be undone without the letters before it.
    let steps = { let steps = UndoManager(); steps.groupsByEvent = false; return steps }()
    /// The view would put steps of its own in between.
    override var undoManager: UndoManager? { nil }

    @objc func undo(_ sender: Any?) { if isEditable { steps.undo() } }
    @objc func redo(_ sender: Any?) { if isEditable { steps.redo() } }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): isEditable && steps.canUndo
        case #selector(redo(_:)): isEditable && steps.canRedo
        // The view itself knows of no images.
        case #selector(paste(_:)) where isEditable && ImageImport.isOffered(on: .general): true
        default: super.validateUserInterfaceItem(item)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, isEditable, let format = Format(event) { state?.apply(format); return true }
        return super.performKeyEquivalent(with: event)
    }

    /// Plain, and as it was written: signs in what is pasted stay signs.
    override func paste(_ sender: Any?) {
        if isEditable, ImageImport.isOffered(on: .general), let images = ImageImport.sources(on: .general) { state?.take(images) } else { pasteText() }
    }

    override func pasteAsPlainText(_ sender: Any?) { if NSPasteboard.general.string(forType: .string) != nil { pasteText() } else { paste(sender) } }

    private func pasteText() {
        guard isEditable, let text = NSPasteboard.general.string(forType: .string) else { return }
        state?.paste(text)
    }

    // MARK: Images

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + ImageImport.types.filter { !super.acceptableDragTypes.contains($0) } }

    override func draggingEntered(_ drag: NSDraggingInfo) -> NSDragOperation {
        guard isEditable, ImageImport.isOffered(on: drag.draggingPasteboard) else { return super.draggingEntered(drag) }
        state?.isTarget = true
        return .copy
    }

    override func draggingUpdated(_ drag: NSDraggingInfo) -> NSDragOperation { state?.isTarget == true ? .copy : super.draggingUpdated(drag) }

    override func draggingExited(_ drag: NSDraggingInfo?) { state?.isTarget = false; super.draggingExited(drag) }
    override func draggingEnded(_ drag: NSDraggingInfo) { state?.isTarget = false; super.draggingEnded(drag) }

    override func prepareForDragOperation(_ drag: NSDraggingInfo) -> Bool { state?.isTarget == true || super.prepareForDragOperation(drag) }

    override func performDragOperation(_ drag: NSDraggingInfo) -> Bool {
        guard state?.isTarget == true, isEditable, let images = ImageImport.sources(on: drag.draggingPasteboard) else { return super.performDragOperation(drag) }
        state?.isTarget = false; tookImages = true; state?.take(images)
        window?.makeFirstResponder(self)
        return true
    }

    override func concludeDragOperation(_ drag: NSDraggingInfo?) { if tookImages { tookImages = false } else { super.concludeDragOperation(drag) } }
    private var tookImages = false

    /// What is dropped, or comes from a service.
    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard let state else { return super.readSelection(from: board, type: type) }
        var isRead = false
        state.whole { isRead = super.readSelection(from: board, type: type) }
        return isRead
    }

    /// The signs are drawn, so VoiceOver has to be told of them.
    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        guard let all = super.accessibilityAttributedString(for: range).map(NSMutableAttributedString.init(attributedString:)), let draft = state?.shown else { return nil }
        for (index, line) in draft.lineRanges.enumerated() {
            let part = NSIntersectionRange(line, range), place = NSRange(location: part.location - range.location, length: part.length)
            guard part.length > 0, NSMaxRange(place) <= all.length else { continue }
            switch draft.lines[index] {
            case .plain: break
            case .bullet(let level): all.addAttributes([.accessibilityListItemPrefix: NSAttributedString(string: "•"), .accessibilityListItemLevel: level], range: place)
            case .number(let level): all.addAttributes([.accessibilityListItemPrefix: NSAttributedString(string: "\(draft.number(ofLine: index))."), .accessibilityListItemLevel: level], range: place)
            case .quote: all.addAttribute(.accessibilityCustomText, value: [localized("인용")], range: place)
            case .code: all.addAttribute(.accessibilityCustomText, value: [localized("코드")], range: place)
            }
        }
        return all
    }

    override func draw(_ rect: NSRect) {
        if let layoutManager, let state { drawLines(state.shown, layoutManager, size: state.fontSize) }
        super.draw(rect)
    }

    private func drawLines(_ draft: Draft, _ layout: NSLayoutManager, size: CGFloat) {
        let ranges = draft.lineRanges, origin = textContainerOrigin
        func box(_ index: Int) -> NSRect {
            let start = ranges[index].location
            guard start < (string as NSString).length else { return layout.extraLineFragmentRect.offsetBy(dx: origin.x, dy: origin.y) }
            let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: start, length: max(1, ranges[index].length)), actualCharacterRange: nil)
            guard glyphs.length > 0, layout.isValidGlyphIndex(glyphs.location) else { return .zero }
            var all = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            layout.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, _, _ in all = all.union(rect) }
            return all.offsetBy(dx: origin.x, dy: origin.y)
        }
        /// Stands on the line of the letters beside it and ends a little before them, so numbers of two digits have room too.
        func sign(_ sign: String, beside index: Int, _ level: Int, _ size: CGFloat) {
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular), start = ranges[index].location
            let text = NSAttributedString(string: sign, attributes: [.font: font, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.7)])
            var base = layout.extraLineFragmentRect.maxY + font.descender
            if start < (string as NSString).length {
                let glyph = layout.glyphIndexForCharacter(at: start)
                guard layout.isValidGlyphIndex(glyph) else { return }
                base = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + layout.location(forGlyphAt: glyph).y
            }
            let edge = origin.x + (textContainer?.lineFragmentPadding ?? 0) + EditorState.indent(level, size)
            text.draw(at: NSPoint(x: edge - text.size().width - size * 0.45, y: origin.y + base - font.ascender))
        }
        var index = 0
        while index < ranges.count {
            let line = draft.lines[index]
            var end = index + 1
            switch line {
            case .plain: break
            case .bullet(let level): sign(["•", "◦", "▪"][min(level, 2)], beside: index, level, size)
            case .number(let level): sign("\(draft.number(ofLine: index)).", beside: index, level, size)
            case .quote, .code:
                while end < ranges.count, draft.lines[end] == line { end += 1 }
                let all = box(index).union(box(end - 1)), left = origin.x + (textContainer?.lineFragmentPadding ?? 0)
                if line == .quote {
                    NSColor.tertiaryLabelColor.setFill(); NSRect(x: left, y: all.minY, width: 2, height: all.height).fill()
                } else {
                    NSColor.labelColor.withAlphaComponent(0.07).setFill()
                    NSBezierPath(roundedRect: NSRect(x: left, y: all.minY - 2, width: bounds.width - 2 * left, height: all.height + 4), xRadius: 5, yRadius: 5).fill()
                }
            }
            index = end
        }
    }

}

/// The formats one can ask for, with their keys.
enum Format: Equatable {
    case style(Draft.Style), link, line(Draft.Line)

    /// By the key's place where the letters aren't Latin: with a Korean keyboard ⌘B is "ㅠ".
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let places: [UInt16: String] = [11: "b", 34: "i", 40: "k", 1: "s", 46: "m", 26: "7", 28: "8", 25: "9"]
        let typed = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let isLatin = typed.count == 1 && typed.first.map { $0.isASCII && $0.isLetter } == true
        guard let key = isLatin ? typed : places[event.keyCode] else { return nil }
        switch (flags, key) {
        case (.command, "b"): self = .style(.bold)
        case (.command, "i"): self = .style(.italic)
        case (.command, "k"): self = .link
        case ([.command, .shift], "s"): self = .style(.strike)
        case ([.command, .shift], "m"): self = .style(.code)
        case ([.command, .shift], "7"): self = .line(.number(0))
        case ([.command, .shift], "8"): self = .line(.bullet(0))
        case ([.command, .shift], "9"): self = .line(.quote)
        default: return nil
        }
    }
}
