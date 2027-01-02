import AppKit
import JiraCore
import SwiftUI

/// Writes a comment or a reply. Grows, with its buttons below, only while something is being written.
struct Composer: View {
    let model: AppModel
    let key: String
    let room: FieldRoom
    @AppStorage(Zoom.key) private var zoom = 1.0
    @State private var editor = EditorState()
    /// Stays while its line folds.
    @State private var lastReply: AppModel.Reply?
    @State private var isOverSend = false
    /// As the page last heard; nil at first, when nothing moves.
    @State private var wasWriting: Bool?
    /// Whether there were images, likewise.
    @State private var hadImages = false
    /// The images that came last, while they are read.
    @State private var reading: Task<Void, Never>?

    private var reply: AppModel.Reply? { model.reply(key) }
    private var isEditing: Bool { model.editedComment(key) != nil }
    private var isWriting: Bool { isEditing || editor.isFocused || !model.draft(key).isEmpty || reply != nil || !images.isEmpty }
    private var images: [DraftImage] { model.images(key) }

    /// Closing is quicker than opening.
    private static func seconds(_ isWriting: Bool) -> Double { isWriting ? 0.32 : 0.2 }
    private static func shelfSeconds(_ isOpen: Bool) -> Double { isOpen ? 0.3 : 0.22 }

    /// While Hangul is put together the draft may not know of it yet.
    private var canSend: Bool { !model.isReading(key) && (model.canSend(key) || !model.isSending(key) && editor.isComposing) }

    private var isUploading: Bool { model.isSending(key) && images.contains { (model.uploaded[$0.id] ?? 0) < 1 } }

    private var sendTitle: String {
        if isUploading { return localized("올리는 중…") }
        return model.isSending(key) ? (isEditing ? localized("저장하는 중…") : localized("보내는 중…")) : isEditing ? localized("저장") : localized("보내기")
    }

    /// One after another, so they stand in the order they came in.
    private func take(_ sources: [ImageImport.Source]) {
        let time = Date.now
        guard let place = model.awaitImages(for: key) else { return }
        let last = reading
        reading = Task {
            await last?.value
            var found: [DraftImage] = [], refusal: String?
            for (number, source) in sources.prefix(DraftImage.countLimit + 1).enumerated() {
                do { found.append(try await Task.detached { try ImageImport.image(source, at: time, number: number) }.value) } catch { refusal = (error as? ImageImport.Refusal)?.reason ?? error.localizedDescription }
            }
            model.add(found, to: place, refusal: refusal)
        }
    }

    private var replied: some View {
        let shown = reply ?? lastReply
        return HStack(spacing: 4) {
            Image(systemName: "arrowshape.turn.up.left").accessibilityHidden(true)
            Avatar(name: shown?.author ?? "", url: shown?.avatar)
            Text("\(shown?.author ?? "")에게 답글").lineLimit(1).truncationMode(.middle)
            Button("답글 취소", systemImage: "xmark.circle.fill") { model.cancelReply(key) }.labelStyle(.iconOnly).buttonStyle(.plain).help("답글 취소")
        }
        .scaledFont(12).foregroundStyle(.secondary)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button("이모지 넣기", systemImage: "face.smiling") { editor.focus(); NSApp.orderFrontCharacterPalette(nil) }
                .labelStyle(.iconOnly).buttonStyle(.plain).scaledFont(15).pointerStyle(isWriting ? .link : nil).help("이모지 넣기")
            Text("@로 멘션").scaledFont(12).foregroundStyle(.secondary)
            Spacer()
            Button { editor.commit(); Task { await model.sendComment(to: key) } } label: {
                Text(sendTitle).scaledFont(13, .medium).padding(.horizontal, 8)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command).disabled(!canSend).pointerStyle(canSend && isWriting ? .link : nil)
            .brightness(isOverSend && canSend ? -0.06 : 0).animation(Motion.fade(0.12), value: isOverSend).onHover { isOverSend = $0 }.help(isEditing ? "저장 (⌘↩)" : "보내기 (⌘↩)")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            UnsentReplies(model: model, key: key, isFree: !editor.isComposing) { if model.takeFocusRequest() { editor.focus() } }
            if let error = model.sendError(key) {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.late).scaledFont(12).fixedSize(horizontal: false, vertical: true).announces(error)
            }
            if isEditing {
                HStack(spacing: 4) {
                    Image(systemName: "pencil").accessibilityHidden(true)
                    Text("내 댓글 수정")
                    Button("수정 취소", systemImage: "xmark.circle.fill") { model.cancelEdit(key) }.labelStyle(.iconOnly).buttonStyle(.plain).help("수정 취소")
                }
                .scaledFont(12).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                replied.padding(.bottom, 8).modifier(Fold(isOpen: reply != nil)).clipped()
                VStack(alignment: .leading, spacing: 0) {
                    DraftEditor(draft: model.draft(key), state: editor, fontSize: 13 * zoom, isEditable: !model.isSending(key),
                                label: isEditing ? localized("내 댓글 수정") : reply == nil ? localized("댓글 쓰기") : localized("답글 쓰기"))
                        .frame(height: isWriting ? min(max(editor.height, 96 * max(1, zoom)), 180 * max(1, zoom)) : 36 * max(1, zoom))
                        .overlay(alignment: .topLeading) {
                            if model.draft(key).isEmpty, !editor.isComposing {
                                Text(reply == nil ? "댓글 쓰기" : "답글 쓰기").scaledFont(13).foregroundStyle(.secondary)
                                    .padding(.leading, 13).padding(.top, 10).allowsHitTesting(false)
                            }
                        }
                        .overlay(alignment: .topLeading) { if !model.isSending(key) { FormatBar(editor: editor) } }
                        .popover(isPresented: Binding(get: { editor.address != nil }, set: { if !$0 { editor.address = nil } }), arrowEdge: .top) { LinkField(editor: editor) }
                        .popover(isPresented: Binding(get: { editor.query != nil }, set: { if !$0 { editor.dismiss() } }), arrowEdge: .top) { MentionList(editor: editor) }
                    ImageShelf(images: images, uploaded: model.isSending(key) ? model.uploaded : nil) { model.removeImage($0, from: key) }
                        .modifier(Fold(isOpen: !images.isEmpty))
                }
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 2).opacity(editor.isTarget ? 1 : 0).animation(Motion.fade(0.15), value: editor.isTarget).allowsHitTesting(false) }
                buttons.padding(.top, 8).modifier(Fold(isOpen: isWriting))
            }
            // Only for opening and closing: a line that comes while one writes has its room at once.
            .animation(Motion.move(Self.seconds(isWriting)), value: isWriting)
            .animation(Motion.move(Self.shelfSeconds(!images.isEmpty)), value: images.isEmpty)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        // Comes once, with the size at the end: the page moves by itself, along the same curve.
        .onGeometryChange(for: Double.self) { $0.size.height } action: { height in
            let isMoving = wasWriting.map { $0 != isWriting } ?? false
            // At first it only has what was there before.
            let isShelfMoving = wasWriting != nil && hadImages == images.isEmpty
            wasWriting = isWriting; hadImages = !images.isEmpty
            room.take(height, in: isMoving ? Self.seconds(isWriting) : isShelfMoving ? Self.shelfSeconds(!images.isEmpty) : 0)
        }
        .onChange(of: reply, initial: true) { if let reply { lastReply = reply } }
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
            editor.write = { model.setDraft($0, for: key) }
            editor.take = take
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

/// A line that takes its room only while it is open. It is always there, so that its height is known when it opens and every frame has a size.
private struct Fold: ViewModifier {
    let isOpen: Bool
    @State private var height: CGFloat = 28

    func body(content: Content) -> some View {
        content.fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            // Seen a little after the room for it, gone before it.
            .opacity(isOpen ? 1 : 0).offset(y: isOpen || Motion.isReduced ? 0 : 4)
            .animation(Motion.fade(isOpen ? 0.18 : 0.1)?.delay(isOpen ? 0.1 : 0), value: isOpen)
            .frame(height: isOpen ? height : 0, alignment: .top)
            .disabled(!isOpen).allowsHitTesting(isOpen).accessibilityHidden(!isOpen)
    }
}
