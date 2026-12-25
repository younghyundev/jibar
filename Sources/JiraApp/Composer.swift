import JiraCore
import SwiftUI

/// Writes a comment or a reply. Grows, with its buttons below, only while something is being written.
struct Composer: View {
    let model: AppModel
    let key: String
    @AppStorage(Zoom.key) private var zoom = 1.0
    @State private var editor = EditorState()

    private var draft: Binding<String> { Binding(get: { model.draft(key) }, set: { model.setDraft($0, for: key) }) }
    private var reply: AppModel.Reply? { model.reply(key) }
    private var isEditing: Bool { model.editedComment(key) != nil }
    private var isWriting: Bool { isEditing || editor.isFocused || !model.draft(key).isEmpty || reply != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            UnsentReplies(model: model, key: key, isFree: !editor.isComposing) { if model.takeFocusRequest() { editor.focus() } }
            if let error = model.sendError(key) {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).scaledFont(12).fixedSize(horizontal: false, vertical: true)
            }
            if let reply {
                HStack(spacing: 4) {
                    Image(systemName: "arrowshape.turn.up.left").accessibilityHidden(true)
                    Avatar(name: reply.author, url: reply.avatar)
                    Text("\(reply.author)에게 답글")
                    Button("답글 취소", systemImage: "xmark.circle.fill") { model.cancelReply(key) }.labelStyle(.iconOnly).buttonStyle(.plain).help("답글 취소")
                }
                .scaledFont(12).foregroundStyle(.secondary)
            }
            if isEditing {
                HStack(spacing: 4) {
                    Image(systemName: "pencil").accessibilityHidden(true)
                    Text("내 댓글 수정")
                    Button("수정 취소", systemImage: "xmark.circle.fill") { model.cancelEdit(key) }.labelStyle(.iconOnly).buttonStyle(.plain).help("수정 취소")
                }
                .scaledFont(12).foregroundStyle(.secondary)
            }
            CommentEditor(text: draft, state: editor, fontSize: 13 * zoom, isEditable: !model.isSending(key)) { model.edited($0, length: $1, in: key) }
                .frame(height: (isWriting ? 96 : 36) * max(1, zoom))
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if model.draft(key).isEmpty, !editor.isComposing {
                        Text(reply == nil ? "댓글 쓰기" : "답글 쓰기").scaledFont(13).foregroundStyle(.secondary)
                            .padding(.leading, 13).padding(.top, 10).allowsHitTesting(false)
                    }
                }
                .popover(isPresented: Binding(get: { editor.query != nil }, set: { if !$0 { editor.dismiss() } }), arrowEdge: .top) { MentionList(editor: editor) }
            if isWriting {
                HStack(spacing: 8) {
                    Button("이모지 넣기", systemImage: "face.smiling") { editor.focus(); NSApp.orderFrontCharacterPalette(nil) }
                        .labelStyle(.iconOnly).buttonStyle(.plain).scaledFont(15).help("이모지 넣기")
                    Text("@로 멘션").scaledFont(12).foregroundStyle(.secondary)
                    Spacer()
                    Button { editor.commit(); Task { await model.sendComment(to: key) } } label: {
                        Text(model.isSending(key) ? (isEditing ? "저장하는 중…" : "보내는 중…") : isEditing ? "저장" : "보내기").scaledFont(13, .medium).padding(.horizontal, 8)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command).disabled(!model.canSend(key) && (model.isSending(key) || !editor.isComposing)).help(isEditing ? "저장 (⌘↩)" : "보내기 (⌘↩)")
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .onChange(of: reply) { if model.takeFocusRequest() { editor.focus() } }
        .task(id: editor.query) {
            guard let query = editor.query else { return }
            if !query.name.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            let result: Result<[Choice], Error>
            do { result = .success(try await model.mentionable(query.name, in: key)) } catch { result = .failure(error) }
            if !Task.isCancelled { editor.show(result, for: query) }
        }
        .onAppear {
            editor.mention = { model.mention($0, at: $1, in: key) }
            editor.mentionRanges = { model.mentionRanges(key) }
            editor.remember = { model.rememberMentions(key) }
            editor.recall = { model.recallMentions(key) }
            editor.remember()
            editor.paint()
            // The view isn't in its window yet.
            if model.takeFocusRequest() { Task { editor.focus() } }
        }
    }
}

private struct MentionList: View {
    let editor: EditorState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = editor.error {
                Text(error).foregroundStyle(.secondary).padding(8)
            } else if !editor.isCurrent, editor.people.isEmpty {
                ProgressView().controlSize(.small).padding(8)
            } else if editor.people.isEmpty {
                Text("찾은 사람이 없습니다").foregroundStyle(.secondary).padding(8)
            }
            ForEach(Array(editor.people.enumerated()), id: \.element.id) { index, person in
                Button { editor.choose(index) } label: {
                    HStack(spacing: 8) {
                        Avatar(name: person.name, url: person.avatar, size: 20)
                        Text(person.name).lineLimit(1)
                        if let note = person.note(among: editor.people) { Text(note).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 6)
                        .background(index == editor.place ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 4)).contentShape(.rect)
                }
                .buttonStyle(.plain).onHover { if $0 { editor.place = index } }
            }
        }
        // Until the answer for the present name is here, the old one can't be chosen.
        .disabled(!editor.isCurrent).scaledFont(13).padding(4).frame(width: 260)
    }
}

/// What the text view and the list of people share.
@MainActor @Observable
final class EditorState {
    static let limit = 8
    var isFocused = false
    /// Hangul is being put together and isn't in the draft yet.
    var isComposing = false
    private(set) var query: MentionQuery?
    private(set) var people: [Choice] = []
    private(set) var error: String?
    private var answered: MentionQuery?
    var place = 0
    /// Closed with esc; stays so until another "@".
    @ObservationIgnored private var dismissed: Int?
    @ObservationIgnored weak var view: NSTextView?
    @ObservationIgnored var mention: (Choice, _ location: Int) -> Void = { _, _ in }
    @ObservationIgnored var mentionRanges: () -> [NSRange] = { [] }
    @ObservationIgnored var remember: () -> Void = {}
    @ObservationIgnored var recall: () -> Void = {}
    /// The name is in the text but not yet a mention.
    @ObservationIgnored private var isChoosing = false

    var isCurrent: Bool { query != nil && answered == query }

    func focus() { view?.window?.makeFirstResponder(view) }

    func look(at text: String, caret: Int?) {
        // A name already picked isn't looked for again: return would swap it for the first one found.
        let picked = mentionRanges()
        let found = caret.flatMap { MentionQuery(in: text, caret: $0) }.flatMap { found in
            picked.contains { NSIntersectionRange($0, found.range).length > 0 } ? nil : found
        }
        if found?.range.location != dismissed { dismissed = nil }
        let next = dismissed == nil ? found : nil
        if next != query { query = next; error = nil }
        if next == nil { people = []; answered = nil }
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
        endComposition()
        isChoosing = true
        view.insertText(Mentions.token(person) + " ", replacementRange: query.range)
        isChoosing = false
        mention(person, query.range.location)
        remember()
        paint()
        focus()
    }

    var isUndoing: Bool { view?.undoManager.map { $0.isUndoing || $0.isRedoing } ?? false }

    func textChanged() {
        if let view, !view.hasMarkedText(), !isChoosing, !isUndoing { remember() }
    }

    /// Takes the syllable still being put together as it stands.
    private func endComposition() {
        guard let view, view.hasMarkedText() else { return }
        view.inputContext?.discardMarkedText()
        view.unmarkText()
    }

    /// Before sending: what the view shows is what goes out.
    func commit() {
        guard let view, view.hasMarkedText() else { return }
        endComposition()
        view.didChangeText()
    }

    /// Mentions have the accent color, so one that became plain text can be told.
    func paint() {
        guard let view, let storage = view.textStorage, !view.hasMarkedText() else { return }
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: NSRange(location: 0, length: storage.length))
        for range in mentionRanges() where NSMaxRange(range) <= storage.length { storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: range) }
        storage.endEditing()
        view.typingAttributes[.foregroundColor] = NSColor.textColor
    }

    /// Arrows, return, tab and esc belong to the list while it is open.
    func handle(_ command: Selector) -> Bool {
        guard query != nil else { return false }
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
}

/// `TextEditor` tells neither the caret nor whether an input method is at work.
private struct CommentEditor: NSViewRepresentable {
    @Binding var text: String
    let state: EditorState
    let fontSize: CGFloat
    let isEditable: Bool
    let edited: (_ old: NSRange, _ length: Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.isRichText = false; view.allowsUndo = true; view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 8, height: 10)
        view.setAccessibilityLabel(localized("댓글 쓰기"))
        view.string = text
        view.textColor = .textColor
        view.textStorage?.delegate = context.coordinator
        state.view = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.font?.pointSize != fontSize { view.font = .systemFont(ofSize: fontSize) }
        if view.isEditable != isEditable { view.isEditable = isEditable }
        // While Hangul is put together the view is ahead of the draft.
        guard view.string != text, !view.hasMarkedText() else { return }
        context.coordinator.isFilling = true
        view.string = text
        context.coordinator.isFilling = false
        state.paint()
        view.undoManager?.removeAllActions(withTarget: view.textStorage as Any)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var parent: CommentEditor
        /// The whole text comes from the draft; nobody typed.
        var isFilling = false
        private var wasUndone = false

        init(_ parent: CommentEditor) {
            self.parent = parent
            super.init()
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(didUndo), name: name, object: nil)
            }
        }

        /// The text view changes its text on undo and redo without telling its delegate. The window's other fields share
        /// the undo manager, so this is only for changes here.
        @objc private func didUndo(_ notification: Notification) {
            guard wasUndone, let view = parent.state.view else { return }
            wasUndone = false
            parent.text = view.string
            parent.state.recall()
            parent.state.paint()
            look(view)
        }

        func textDidBeginEditing(_ notification: Notification) { parent.state.isFocused = true }
        func textDidEndEditing(_ notification: Notification) { parent.state.isFocused = false }

        nonisolated func textStorage(_ storage: NSTextStorage, willProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
            guard mask.contains(.editedCharacters) else { return }
            MainActor.assumeIsolated {
                if parent.state.isUndoing { wasUndone = true }
                if !isFilling { parent.edited(NSRange(location: range.location, length: range.length - delta), range.length) }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.state.isComposing = view.hasMarkedText()
            parent.text = view.string
            parent.state.textChanged()
            parent.state.paint()
            look(view)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            // A click gives the focus without a change of the text.
            if view.window?.firstResponder === view, !parent.state.isFocused { parent.state.isFocused = true }
            // Composing moves the caret but isn't a change of the text yet.
            if parent.state.isComposing != view.hasMarkedText() { parent.state.isComposing = view.hasMarkedText() }
            look(view)
        }

        private func look(_ view: NSTextView) {
            let selection = view.selectedRange()
            parent.state.look(at: view.string, caret: selection.length == 0 ? selection.location : nil)
        }

        func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool { parent.state.handle(command) }
    }
}
