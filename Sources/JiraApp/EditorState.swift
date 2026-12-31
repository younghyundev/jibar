import AppKit
import JiraCore

/// What the text view shares with the list of people and the bar of formats.
@MainActor @Observable
final class EditorState {
    static let limit = 8
    var isFocused = false
    /// Hangul is being put together.
    private(set) var isComposing = false
    private(set) var query: MentionQuery?
    private(set) var people: [Choice] = []
    private(set) var error: String?
    private var answered: MentionQuery?
    var place = 0
    /// Where the selected letters are in the field, and what they all have; nil when none are selected.
    private(set) var selected: CGRect?
    private(set) var style: Draft.Style = []
    private(set) var isLinked = false
    /// The address being asked for.
    var address: String?
    private(set) var height: CGFloat = 0

    @ObservationIgnored weak var view: DraftView?
    @ObservationIgnored var fontSize: CGFloat = 13
    @ObservationIgnored var write: (Draft) -> Void = { _ in }
    /// Images that are pasted or dropped here.
    @ObservationIgnored var take: ([ImageImport.Source]) -> Void = { _ in }
    /// Images are held over the field.
    var isTarget = false
    /// The draft as the view has it.
    @ObservationIgnored private(set) var shown = Draft()
    /// Closed with esc; stays so until another "@".
    @ObservationIgnored private var dismissed: Int?
    /// The view gets what the draft already says; nobody typed.
    @ObservationIgnored private var isFilling = false
    /// What was put in as a whole: signs in it are left alone.
    @ObservationIgnored private var isWhole = false
    /// How the next letters look, when that was asked for or a sign has just ended.
    @ObservationIgnored private var typing: Draft.Look? { didSet { if typing == nil { typingStart = 0 } } }
    /// Deleting back over this place ends it.
    @ObservationIgnored private var typingStart = 0
    @ObservationIgnored private var expected: Int?
    @ObservationIgnored private var selection = NSRange()
    @ObservationIgnored private var linked = NSRange()

    // MARK: Undo

    /// The text view's own undo would bring letters back without what they were. This one brings the draft back.
    private struct Step { let draft: Draft; let selection: NSRange; let look: Draft.Look? }
    private var now: Step { Step(draft: shown, selection: selection, look: typing) }
    /// Where typing or deleting would go on; that is one step.
    @ObservationIgnored private var run: (end: Int, isDeleting: Bool)?

    private func keep(_ step: Step) {
        guard let undos = view?.steps else { return }
        undos.beginUndoGrouping()
        undos.registerUndo(withTarget: self) { state in MainActor.assumeIsolated { state.restore(step) } }
        undos.endUndoGrouping()
    }

    private func restore(_ step: Step) {
        guard let view, view.isEditable else { return }
        endComposition()
        keep(now)
        run = nil; typing = nil
        write(step.draft); fill(step.draft, selection: step.selection)
        if let look = step.look { go(on: look, at: step.selection.location) }
    }

    // MARK: From the draft to the view

    /// Another draft: a sent one is empty, a change begins with what the comment says.
    func show(_ draft: Draft) {
        view?.steps.removeAllActions()
        run = nil; typing = nil; address = nil
        fill(draft, selection: NSRange(location: (draft.text as NSString).length, length: 0))
    }

    private func fill(_ draft: Draft, selection: NSRange) {
        guard let view else { return }
        isFilling = true
        shown = draft
        // Not `!=`: Hangul in one piece equals Hangul in parts, and the places would be off.
        if !(view.string as NSString).isEqual(to: draft.text) { view.string = draft.text }
        view.setSelectedRange(selection)
        isFilling = false
        self.selection = selection; expected = nil
        paint()
        if view.window != nil { view.scrollRangeToVisible(selection) }
        look()
    }

    static func indent(_ level: Int, _ size: CGFloat) -> CGFloat { size * 1.5 * CGFloat(level + 1) }

    private func attributes(_ look: Draft.Look, _ line: Draft.Line) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        // Korean letters come from another font: without this a line is lower or higher by what is in it.
        paragraph.minimumLineHeight = (fontSize * 1.45).rounded(); paragraph.maximumLineHeight = paragraph.minimumLineHeight
        switch line {
        case .plain: break
        case .bullet(let level), .number(let level): paragraph.firstLineHeadIndent = Self.indent(level, fontSize); paragraph.headIndent = paragraph.firstLineHeadIndent
        case .quote, .code: paragraph.firstLineHeadIndent = fontSize * 0.8; paragraph.headIndent = fontSize * 0.8
        }
        let isCode = line == .code || look.style.contains(.code)
        var all: [NSAttributedString.Key: Any] = [.paragraphStyle: paragraph, .foregroundColor: NSColor.textColor,
            .font: isCode ? NSFont.monospacedSystemFont(ofSize: fontSize * 0.94, weight: .regular) : NSFont.systemFont(ofSize: fontSize, weight: look.style.contains(.bold) ? .bold : .regular)]
        // Korean fonts have no italics.
        if look.style.contains(.italic) { all[.obliqueness] = 0.2 }
        if look.style.contains(.strike) { all[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if look.style.contains(.code) { all[.backgroundColor] = NSColor.tertiarySystemFill }
        if look.link != nil { all[.foregroundColor] = NSColor.linkColor; all[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return all
    }

    /// Mentions have the accent color, so one that became plain text can be told.
    func paint() {
        guard let view, let storage = view.textStorage, !view.hasMarkedText() else { return }
        storage.beginEditing()
        for (range, line) in zip(shown.lineRanges, shown.lines) {
            storage.setAttributes(attributes(.plain, line), range: NSRange(location: range.location, length: min(range.length + 1, storage.length - range.location)))
            for span in shown.spans {
                let part = NSIntersectionRange(span.range, range)
                if part.length > 0 { storage.setAttributes(attributes(span.look, line), range: part) }
            }
        }
        for range in shown.addressRanges { storage.addAttributes([.foregroundColor: NSColor.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue], range: range) }
        for range in shown.mentionRanges { storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: range) }
        storage.endEditing()
        prepareTyping()
        // The empty last line has no letter that could say what it is.
        view.layoutManager?.invalidateLayout(forCharacterRange: NSRange(location: max(0, storage.length - 1), length: min(1, storage.length)), actualCharacterRange: nil)
        if let layout = view.layoutManager, let container = view.textContainer {
            layout.ensureLayout(for: container)
            let next = layout.usedRect(for: container).height + 2 * view.textContainerInset.height
            if next != height { height = next }
        }
        view.needsDisplay = true
        placeBar()
    }

    private func prepareTyping() {
        let look = typing ?? shown.lookForTyping(at: selection.location)
        view?.typingAttributes = attributes(look, shown.lines[shown.line(at: selection.location)])
    }

    /// Tells the bar where the selection is and what it has.
    func placeBar() {
        guard let view, let layout = view.layoutManager, let container = view.textContainer, shown.canHaveLook(selection), !isComposing else {
            if selected != nil { selected = nil }
            return
        }
        let glyphs = layout.glyphRange(forCharacterRange: selection, actualCharacterRange: nil)
        var first = NSRect.null
        layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: container) { rect, stop in first = rect; stop.pointee = true }
        guard !first.isNull else { selected = nil; return }
        let seen = view.visibleRect
        let next = first.offsetBy(dx: view.textContainerOrigin.x - seen.minX, dy: view.textContainerOrigin.y - seen.minY)
        if selected != next { selected = next }
    }

    // MARK: From the view to the draft

    /// Letters were replaced, also while Hangul is being put together.
    func changed(_ old: NSRange, to new: String) {
        guard !isFilling else { return }
        if new.isEmpty, old.location < typingStart { typing = nil }
        let added = (new as NSString).length
        let goesOn = run.map { run in
            new.isEmpty ? run.isDeleting && NSMaxRange(old) == run.end : !run.isDeleting && NSMaxRange(old) == run.end
        } ?? false
        if !goesOn { keep(now) }
        // A line is a step.
        run = new.hasSuffix("\n") ? nil : (old.location + added, new.isEmpty)
        shown.replace(old, with: new, look: typing)
        expected = old.location + added
        write(shown)
    }

    /// A change is complete.
    func typed() {
        guard let view else { return }
        isComposing = view.hasMarkedText()
        selection = view.selectedRange()
        guard !isComposing else { return look() }
        if !isWhole, selection.length == 0, selection.location == expected, run?.isDeleting == false {
            var turned = shown
            if let caret = turned.turn(at: selection.location) {
                keep(now)
                run = nil
                write(turned); fill(turned, selection: NSRange(location: caret, length: 0))
                go(on: .plain, at: caret)
                return
            }
        }
        paint(); look()
    }

    func moved() {
        guard let view, !isFilling else { return }
        isComposing = view.hasMarkedText()
        // The text changes before the draft hears of it.
        guard (view.string as NSString).length == (shown.text as NSString).length else { return }
        let now = view.selectedRange()
        if !isComposing, now != NSRange(location: expected ?? -1, length: 0) { run = nil; typing = nil; expected = nil }
        selection = now
        if !isComposing { prepareTyping() }
        look()
    }

    private func look() {
        let caret = selection.length == 0 ? selection.location : nil
        let current = typing?.style ?? (caret.map { shown.lookForTyping(at: $0).style } ?? shown.style(in: selection))
        if style != current { style = current }
        let link = shown.isLinked(selection)
        if isLinked != link { isLinked = link }
        placeBar()
        // In code an "@" is an "@".
        let isCode = shown.lines[shown.line(at: selection.location)] == .code || current.contains(.code)
        lookForName(isCode ? nil : view?.selectedRange().length == 0 ? view?.selectedRange().location : nil)
    }

    func paste(_ text: String) {
        guard let view, view.isEditable else { return }
        endComposition()
        whole { view.insertText(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"), replacementRange: view.selectedRange()) }
    }

    /// Put in at once and a step of its own: signs in it stay signs.
    func whole(_ change: () -> Void) {
        run = nil; isWhole = true
        change()
        isWhole = false; run = nil
    }

    private func go(on look: Draft.Look, at place: Int) {
        typing = look; typingStart = place; expected = place
        prepareTyping(); self.look()
    }

    // MARK: Formats

    private func change(selection next: NSRange? = nil, _ change: (inout Draft) -> Void) {
        guard view?.isEditable == true else { return }
        endComposition()
        var draft = shown
        change(&draft)
        guard draft != shown else { return }
        keep(now)
        run = nil
        write(draft); fill(draft, selection: next ?? selection)
    }

    func apply(_ format: Format) {
        guard view?.isEditable == true else { return }
        endComposition()
        switch format {
        case .style(let style):
            guard selection.length == 0 else { return change { $0.toggle(style, in: selection) } }
            guard shown.lines[shown.line(at: selection.location)] != .code else { return }
            let now = typing ?? shown.lookForTyping(at: selection.location)
            run = nil
            go(on: Draft.Look(Draft.toggled(style, in: now.style, isOn: now.style.contains(style))), at: selection.location)
        case .line(let line):
            change { $0.toggle(line, lines: $0.lines(in: selection)) }
        case .link:
            guard selection.length > 0 ? shown.canHaveLook(selection) : shown.lines[shown.line(at: selection.location)] != .code else { return }
            let itself = shown.addressRanges.first { NSLocationInRange(selection.location, $0) || NSMaxRange($0) == selection.location && selection.length == 0 }
            linked = selection.length > 0 ? selection : shown.linkRange(at: selection.location) ?? itself ?? selection
            address = shown.look(at: linked.location).link ?? itself.map { (shown.text as NSString).substring(with: $0) } ?? ""
        }
    }

    /// An empty address takes the link away. False for one that is none.
    func setLink() -> Bool {
        guard let text = address?.trimmingCharacters(in: .whitespacesAndNewlines) else { return true }
        let link = Draft.address(text)
        guard text.isEmpty || link != nil else { return false }
        let range = linked
        address = nil
        if range.length > 0 { change(selection: NSRange(location: NSMaxRange(range), length: 0)) { $0.link(range, to: text.isEmpty ? nil : link) } } else if !text.isEmpty {
            change(selection: NSRange(location: range.location + (text as NSString).length, length: 0)) { $0.replace(range, with: text, look: Draft.Look(link: link)) }
        }
        go(on: .plain, at: selection.location)
        focus()
        return true
    }

    // MARK: Keys

    /// Arrows, return, tab and esc belong to the list of people while it is open.
    func handle(_ command: Selector) -> Bool {
        if query != nil, choose(with: command) { return true }
        guard let view, !view.hasMarkedText(), selection.length == 0 || command == #selector(NSResponder.insertTab(_:)) || command == #selector(NSResponder.insertBacktab(_:)) else { return false }
        let index = shown.line(at: selection.location), line = shown.lines[index], range = shown.lineRanges[index]
        let isLast = index + 1 == shown.lines.count || shown.lines[index + 1] != line, isFirst = index == 0 || shown.lines[index - 1] != line
        let isList = shown.lines(in: selection).contains { shown.lines[$0].isList }
        switch command {
        case #selector(NSResponder.insertNewline(_:)) where line != .plain && range.length == 0 && (line.isList || isLast),
             #selector(NSResponder.deleteBackward(_:)) where line != .plain && selection.location == range.location && (line.isList || isFirst):
            change { _ = $0.leave(line: index) }
        case #selector(NSResponder.insertTab(_:)) where isList: change { _ = $0.indent($0.lines(in: selection), by: 1) }
        case #selector(NSResponder.insertBacktab(_:)) where isList: change { _ = $0.indent($0.lines(in: selection), by: -1) }
        default: return false
        }
        return true
    }

    private func choose(with command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.cancelOperation(_:)): dismiss()
        case #selector(NSResponder.moveDown(_:)) where !people.isEmpty: place = (place + 1) % people.count
        case #selector(NSResponder.moveUp(_:)) where !people.isEmpty: place = (place + people.count - 1) % people.count
        case #selector(NSResponder.insertNewline(_:)) where isCurrent && !people.isEmpty,
             #selector(NSResponder.insertTab(_:)) where isCurrent && !people.isEmpty: choose(place)
        default: return false
        }
        return true
    }

    func focus() { view?.window?.makeFirstResponder(view) }

    /// Takes the syllable still being put together as it stands.
    private func endComposition() {
        guard let view, view.hasMarkedText() else { return }
        view.inputContext?.discardMarkedText()
        view.unmarkText()
        isComposing = false
    }

    /// Before sending: what the view shows is what goes out.
    func commit() {
        guard let view, view.hasMarkedText() else { return }
        endComposition()
        view.didChangeText()
    }

    // MARK: Mentions

    var isCurrent: Bool { query != nil && answered == query }

    private func lookForName(_ caret: Int?) {
        // A name already picked isn't looked for again: return would swap it for the first one found.
        let picked = shown.mentionRanges
        let found = caret.flatMap { MentionQuery(in: view?.string ?? "", caret: $0) }.flatMap { found in
            picked.contains { NSIntersectionRange($0, found.range).length > 0 } ? nil : found
        }
        if found?.range.location != dismissed { dismissed = nil }
        let next = dismissed == nil ? found : nil
        if next != query { query = next; error = nil }
        if next == nil, !people.isEmpty || answered != nil { people = []; answered = nil }
    }

    func dismiss() {
        dismissed = query?.range.location
        query = nil; people = []; answered = nil; error = nil
    }

    func show(_ result: Result<[Choice], Error>, for query: MentionQuery) {
        guard query == self.query else { return }
        answered = query; place = 0
        switch result {
        case .success(let found): people = Array(found.prefix(Self.limit)); error = nil
        case .failure(let failure): people = []; error = failure.localizedDescription
        }
    }

    func choose(_ index: Int) {
        guard isCurrent, let query, people.indices.contains(index), let view else { return }
        let person = people[index]
        dismiss()
        guard view.isEditable else { return }
        let token = Mentions.token(person) + " "
        change(selection: NSRange(location: query.range.location + (token as NSString).length, length: 0)) {
            $0.replace(query.range, with: token); $0.mention(person, at: query.range.location)
        }
        focus()
    }
}
