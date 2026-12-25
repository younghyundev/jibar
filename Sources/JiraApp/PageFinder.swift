import SwiftUI
import WebKit

/// Finds text in the open issue's description and comments.
@MainActor @Observable
final class PageFinder {
    @ObservationIgnored weak var view: WKWebView?
    private(set) var isShown = false
    /// Goes up when the field should take the keyboard.
    private(set) var requests = 0
    var text = ""
    private(set) var isMissing = false
    /// Goes up with every page: what was found in the one before says nothing about it.
    @ObservationIgnored private var pages = 0

    /// Not behind the details, nor without an issue.
    var isInSight: Bool { view?.window != nil }

    func show() { isShown = true; requests += 1 }
    func hide() {
        isShown = false; isMissing = false
        Task { await run("document.documentElement.classList.remove('finding'); getSelection().removeAllRanges()") }
    }

    /// Return or ⌘G looks through the new page. It isn't done unasked: that would scroll away from the comment it was opened for.
    func pageChanged() { pages += 1; isMissing = false }

    /// For another account.
    func reset() { text = ""; hide() }

    private func run(_ script: String) async { _ = try? await view?.callAsyncJavaScript(script, contentWorld: .defaultClient) }

    func find(backwards: Bool = false) async {
        guard let view, !text.isEmpty else { isMissing = false; return await run("getSelection().removeAllRanges()") }
        // What is found is selected: the page gives that a color which shows while the keyboard is in the field.
        await run("document.documentElement.classList.add('finding')")
        let asked = text, page = pages, options = WKFindConfiguration()
        options.backwards = backwards
        let isFound = try? await view.find(asked, configuration: options).matchFound
        // Closed meanwhile: what was found after that is let go too.
        guard isShown else { return hide() }
        guard asked == text, page == pages, let isFound else { return }
        isMissing = !isFound
        if !isFound { await run("getSelection().removeAllRanges()") }
    }

    /// While typing: what is marked may still fit, so the search starts there and not after it.
    func findTyped() async {
        await run("const s = getSelection(); if (s.rangeCount) s.collapseToStart()")
        if !Task.isCancelled { await find() }
    }
}

struct FindBar: View {
    @Bindable var finder: PageFinder
    @FocusState private var isFocused: Bool
    @State private var typing: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("본문과 댓글에서 찾기", text: $finder.text).textFieldStyle(.roundedBorder).focused($isFocused).frame(maxWidth: 280)
                    .onSubmit { isFocused = true; Task { await finder.find() } }
                if finder.isMissing { Text("찾은 글이 없습니다").foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
                ControlGroup {
                    Button("이전 찾기", systemImage: "chevron.up") { Task { await finder.find(backwards: true) } }.help("이전 찾기 (⇧⌘G)")
                    Button("다음 찾기", systemImage: "chevron.down") { Task { await finder.find() } }.help("다음 찾기 (⌘G)")
                }
                .labelStyle(.iconOnly).fixedSize().disabled(finder.text.isEmpty)
                Button("완료", action: finder.hide).help("닫기 (esc)")
            }
            .scaledFont(13).padding(.horizontal, 24).padding(.vertical, 8)
            Divider()
        }
        .onExitCommand(perform: finder.hide)
        .onAppear { isFocused = true }
        .onChange(of: finder.requests) { isFocused = true }
        // Not when it appears: with an earlier text that would scroll away unasked.
        .onChange(of: finder.text) { typing?.cancel(); typing = Task { await finder.findTyped() } }
    }
}
