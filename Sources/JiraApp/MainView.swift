import JiraCore
import SwiftUI

struct MainView: View {
    let session: Session
    @State private var columns = NavigationSplitViewVisibility.automatic
    @AppStorage(Zoom.key) private var zoom = 1.0
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    private var model: AppModel { session.model }

    var body: some View {
        content.frame(minWidth: 560, minHeight: 360 * max(1, zoom))
            .onAppear {
                session.setOpeners(window: { openWindow(id: "main") }, settings: { openSettings() })
            }
            // ⌘+ is ⇧⌘= on most keyboards; ⌘= should do too.
            .background { Button("") { zoom = Zoom.larger(zoom) }.keyboardShortcut("=").opacity(0).accessibilityHidden(true) }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .starting:
            ProgressView("키체인에서 로그인 정보를 읽는 중…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .needsLogin:
            LoginScreen(session: session)
        case .ready:
            NavigationSplitView(columnVisibility: $columns) {
                Sidebar(session: session).navigationSplitViewColumnWidth(min: 220, ideal: 330, max: 560)
            } detail: {
                DetailView(session: session)
            }
            .onChange(of: session.findRequests + session.listRequests) { if columns == .detailOnly { columns = .all } }
        }
    }
}

/// The notifications, or what the search field finds.
struct Sidebar: View {
    let session: Session
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let model = session.model
        // Not `searchable`: in a sidebar its field belongs to the list below it, so typing would end when the lists swap.
        VStack(spacing: 0) {
            SearchField(model: model, isFocused: $isSearchFocused).padding(.horizontal, 10).padding(.vertical, 8)
            if model.query.allSatisfy(\.isWhitespace) {
                HStack(spacing: 4) {
                    MenuTabs(tab: Binding(get: { model.tab }, set: { model.tab = $0 }), unread: model.unreadText)
                    if model.isRefreshing || model.isLoadingWork {
                        ProgressView().controlSize(.small).frame(width: 32, height: 28).accessibilityLabel("새로고침하는 중")
                    } else {
                        IconButton(name: localized("새로고침 (⌘R)"), icon: "arrow.clockwise", action: session.reload)
                    }
                }
                .padding(.leading, 10).padding(.trailing, 6).padding(.bottom, 8)
                UpdateNote(session: session)
                AlertsNote(session: session)
                if model.tab == .notices { MarkAllBar(model: model).padding(.horizontal, 14).padding(.bottom, 6) }
                VStack(spacing: 0) {
                    switch model.tab {
                    case .notices: NoticeList(model: model)
                    case .work: WorkList(model: model)
                    }
                }
                .arrives(at: model.tab == .notices ? 0 : 1)
            } else {
                HitList(model: model)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Failed after the issue was left.
            ForEach(model.failedElsewhere, id: \.self) { key in
                Button { model.openIssue(IssueLink(key: key)) } label: { NoteBar(text: localized("\(key): 변경이 저장되지 않았을 수 있습니다. 눌러서 확인하세요.")) }.buttonStyle(.plain)
            }
        }
        .onChange(of: session.findRequests) { isSearchFocused = true }
        .task(id: model.query) {
            // Wait for a pause in the typing.
            if !model.query.isEmpty { try? await Task.sleep(for: .milliseconds(400)) }
            if !Task.isCancelled, model.isAwaitingHits { await model.search() }
        }
    }
}

struct SearchField: View {
    @Bindable var model: AppModel
    @FocusState.Binding var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("티켓 찾기", text: $model.query, prompt: Text("검색"))
                .textFieldStyle(.plain).labelsHidden().focused($isFocused)
                .onSubmit { Task { await model.goToQuery() } }
                .onExitCommand { model.query = "" }
            if !model.query.isEmpty {
                Button("지우기", systemImage: "xmark.circle.fill") { model.query = ""; isFocused = true }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("지우기 (esc)")
            } else if !isFocused {
                Text(verbatim: "⇧⌘F").scaledFont(11).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .scaledFont(13).padding(.horizontal, 8).padding(.vertical, 6)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: isFocused ? 2 : 0) }
        .contentShape(.rect).onTapGesture { isFocused = true }
    }
}

struct HitList: View {
    let model: AppModel

    var body: some View {
        List(selection: Binding(get: { model.open?.link.key }, set: { key in
            if let key, key != model.open?.link.key { model.openIssue(IssueLink(key: key)) }
        })) {
            ForEach(model.hits ?? []) { hit in
                HitRow(hit: hit).tag(hit.key).contextMenu {
                    if let url = model.client?.site.issueURL(hit.key) { LinkButtons(url: url) }
                }
            }
        }
        .disabled(model.isAwaitingHits).opacity(model.isAwaitingHits ? 0.4 : 1)
        .overlay {
            if model.isAwaitingHits {
                ProgressView()
            } else if let error = model.searchError {
                TroubleNote(title: localized("검색하지 못했습니다"), advice: error.advice, reason: error.text) { TroubleButton(name: localized("다시 시도")) { Task { await model.searchAgain() } } }
            } else if model.hits?.isEmpty == true {
                ContentUnavailableView("찾은 티켓이 없습니다", systemImage: "magnifyingglass", description: Text("번호 전체나 제목에 있는 단어의 앞부분으로 찾습니다."))
            }
        }
    }
}

struct HitRow: View {
    let hit: Hit

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(hit.key).monospacedDigit()
                StatusLabel(name: hit.status, category: hit.statusCategory)
                Spacer(minLength: 4)
                if let updated = hit.updated { Text(shortTime(updated)).scaledFont(10).monospacedDigit() }
            }
            .scaledFont(12).foregroundStyle(.secondary).lineLimit(1)
            Text(hit.summary).scaledFont(13).foregroundStyle(.primary).lineLimit(2)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct StatusLabel: View {
    let name: String
    let category: String?

    static func color(_ category: String?) -> Color {
        switch category { case "done": .green; case "indeterminate": .blue; default: .gray }
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Self.color(category)).frame(width: 8, height: 8)
            Text(name).fontWeight(.medium).foregroundStyle(.primary)
        }
    }
}

struct DetailView: View {
    let session: Session
    /// The comment asked about before it is deleted.
    @State private var doomed: String?
    /// For the words beside the days.
    @State private var today = Date.now
    private var model: AppModel { session.model }
    @AppStorage(Zoom.key) private var zoom = 1.0
    @AppStorage(DetailsPanel.shownKey) private var showsDetails = true
    @State private var width = CGFloat.infinity
    /// Of the comment field, which stands over the text.
    @State private var room = FieldRoom()
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    private var isNarrow: Bool { width < panelWidth + 320 }
    @State private var showsInstead = false
    private var panelWidth: CGFloat { 280 * max(1, zoom) }

    var body: some View {
        // Not `inspector`: inside this split view its toolbar separator collides with the sidebar's and the app dies (macOS 15.5).
        VStack(spacing: 0) {
            // Above both, so it shows whichever of them does.
            if let open = model.open, let issue = open.issue {
                // Without the comments the error stands in their place, where that is in sight.
                if open.comments != nil || hidesText, let error = open.error { NoteBar(text: error.text) }
                if let error = model.editError(issue.key) { NoteBar(text: error) }
            }
            columns
        }
        .navigationTitle(model.open.map { $0.issue?.summary ?? $0.link.key } ?? "Jibar")
        .navigationSubtitle(model.open?.issue.map { "\($0.key) · \($0.status)" } ?? "")
        .onChange(of: model.open?.link) { showsInstead = false; doomed = nil; session.finder.hide() }
        .onChange(of: session.finder.requests) { showText() }
        .onChange(of: session.detailsRequests) { if model.open?.issue != nil { toggleDetails() } }
        .confirmationDialog("이 댓글을 지울까요?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { id in
            Button("댓글 지우기", role: .destructive) { Task { await model.deleteComment(id) } }
            Button("취소", role: .cancel) {}
        } message: { id in
            let replies = model.replyCount(id)
            Text((replies > 0 ? localized("답글 \(replies)개가 달려 있습니다. ") : "") + localized("Jira에서도 지워지며 되돌릴 수 없습니다."))
        }
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button("뒤로", systemImage: "chevron.left", action: model.goBack).help("뒤로 (⌘[)").disabled(!model.canGoBack)
                    Button("앞으로", systemImage: "chevron.right", action: model.goForward).help("앞으로 (⌘])").disabled(!model.canGoForward)
                }
                ToolbarItemGroup {
                    if let open = model.open, let url = session.openURL {
                        CopyLinkButton(session: session).id(url)
                        Button("브라우저에서 열기", systemImage: "safari") { openInBrowser(url) }.help("브라우저에서 열기 (⇧⌘O)")
                        Button("세부정보", systemImage: "sidebar.right", action: toggleDetails)
                            .help(!model.hasAside && (isNarrow ? showsInstead : showsDetails) ? "세부정보 숨기기 (⌥⌘I)" : "세부정보 보기 (⌥⌘I)").disabled(open.issue == nil)
                    }
                }
            }
    }

    private func toggleDetails() {
        // A person or a version stands where they belong.
        if model.hasAside { model.closeAside(); if isNarrow { showsInstead = true } else { showsDetails = true }; return }
        if isNarrow { showsInstead.toggle() } else { showsDetails.toggle() }
    }

    /// In a narrow window the text has given its place.
    private func showText() { if isNarrow { showsInstead = false; model.closeAside() } }

    private var showsPanel: Bool { model.hasAside || (isNarrow ? showsInstead : showsDetails) }
    private var hidesText: Bool { isNarrow && showsPanel && model.open?.issue != nil }

    private var columns: some View {
        HStack(spacing: 0) {
            // Without the room for both, the details take the place of the text while they are asked for.
            if !hidesText { content.frame(maxWidth: .infinity, maxHeight: .infinity) }
            if showsPanel, let issue = model.open?.issue, let account = model.client?.account {
                if !isNarrow { Divider() }
                ZStack {
                    if let profile = model.profile {
                        ProfilePanel(model: model, profile: profile, issue: issue, comments: model.open?.comments, read: { model.read($0); showText() }, close: model.closeAside, escape: { if session.finder.isShown, !isNarrow { session.finder.hide() } else { model.closeAside() } })
                            .id(profile.person.id).transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 8)), removal: .identity))
                    } else if let version = model.version {
                        VersionPanel(model: model, shown: version, issue: issue, close: model.closeAside, escape: { if session.finder.isShown, !isNarrow { session.finder.hide() } else { model.closeAside() } })
                            .id(version.id).transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 8)), removal: .identity))
                    } else if let log = model.log {
                        LogPanel(model: model, log: log, issue: issue, close: model.closeAside, escape: { if session.finder.isShown, !isNarrow { session.finder.hide() } else { model.closeAside() } })
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 8)), removal: .identity))
                    } else {
                        DetailsPanel(model: model, issue: issue, account: account).id(issue.key).transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: -8)), removal: .identity))
                    }
                }
                .animation(Motion.move(), value: model.profile?.person.id ?? model.version?.id ?? (model.log == nil ? nil : "log")).frame(maxWidth: isNarrow ? .infinity : panelWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onNewDay { today = .now }
    }

    private func titles(of key: String, in account: String) -> TitleDesk {
        TitleDesk(isWriting: { model.isWritingTitle = $0 }, draft: { model.titleDraft(of: key, account: account) }, keep: { model.keepTitle($0, of: key, account: account) }) { title, was in
            guard let issue = model.open?.issue, issue.key == key else { return false }
            return await model.edit(.title(title, was: was), of: issue, account: account)
        }
    }

    @ViewBuilder private var content: some View {
        if let open = model.open {
            VStack(spacing: 0) {
                if let issue = open.issue, let comments = open.comments, let client = model.client {
                    if session.finder.isShown { FindBar(finder: session.finder) }
                    // An epic's are looked for apart and come later.
                    let children = open.children ?? [], isLate = issue.details.hasChildrenElsewhere
                    ZStack(alignment: .bottom) {
                        IssueWebView(page: IssuePage.page(issue: issue, children: isLate ? [] : children, comments: comments, focus: open.focus, me: model.me, site: client.site, now: today),
                                     focus: open.focus, reactors: open.reactors,
                                     children: isLate ? IssuePage.childList(children, isCut: children.count >= JiraClient.childLimit, site: client.site) : "", assignees: open.assignees, people: model.people, room: room, visits: model.visits, client: client, zoom: zoom, key: issue.key, titles: titles(of: issue.key, in: client.account), openIssue: model.openIssue, finder: session.finder,
                                     menu: { id in comments.comments.first { $0.id == id }.map { IssuePage.menu(for: $0, me: model.me, hasChange: model.hasChange(of: id)) } ?? [] }) { action in
                            switch action {
                            case .reply(let id): model.startReply(to: id)
                            case .react(let id), .editOnWeb(let id): openInBrowser(client.site.issueURL(issue.key).appending(queryItems: [URLQueryItem(name: "focusedCommentId", value: id)]))
                            case .edit(let id): model.startEdit(of: id)
                            case .delete(let id): if model.canDelete(id) { doomed = id }
                            case .showOnWeb: openInBrowser(client.site.issueURL(issue.key))
                            case .person(let id): model.showProfile(of: id)
                            case .menu, .showAll, .title, .link, .unlink: break
                            }
                        } window: { action, close in
                            switch action {
                            case .link: AnyView(LinkAdder(model: model, key: issue.key, close: close))
                            case .unlink(let id): AnyView(LinkDropper(model: model, link: id, key: issue.key, close: close))
                            default: nil
                            }
                        } preview: { await model.preview(of: $0) }
                        .id(issue.key)
                        Composer(model: model, key: open.link.key, room: room).id("\(open.link.key) \(model.editedComment(open.link.key) ?? "")")
                            .overlay(alignment: .top) { Divider() }
                        // The page blurs what passes behind it. Denser while a comment is written, and opaque with less transparency in the system's settings.
                        .background(FieldGround(room: room, isOpaque: isOpaque, limit: 90 * max(1, zoom)))
                        .background { ClickStop() }
                    }
                } else if let error = open.error {
                    TroubleNote(title: localized("티켓을 열지 못했습니다"), advice: error.advice, reason: error.text) {
                        TroubleButton(name: localized("다시 시도"), action: { model.reloadIssue() })
                        if let url = model.client?.site.issueURL(open.link.key) { TroubleButton(name: localized("브라우저에서 열기")) { openInBrowser(url) } }
                    }
                    .frame(maxHeight: .infinity)
                    // The comment field isn't there to hold them.
                    VStack(alignment: .leading, spacing: 8) { UnsentReplies(model: model, key: open.link.key, isFree: nil) }.padding(.horizontal, 24).padding(.bottom, 12)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else if let notice = model.selected {
            ContentUnavailableView {
                Label(notice.title, systemImage: "bell")
            } description: { Text(notice.excerpt ?? notice.sentence) } actions: {
                if let url = notice.url { Button("브라우저에서 열기") { openInBrowser(url) } }
            }
        } else {
            ContentUnavailableView {
                Label { Text("알림이나 작업을 선택하세요") } icon: { Dinosaur.picture(width: 96) }
            }
        }
    }
}

/// Takes the clicks beside the controls over it, of either button, which the web page below would get.
private struct ClickStop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct NoteBar: View {
    let text: String
    /// Not of what stays as it is for long.
    var isNews = true
    /// Over a list whose background shows what is behind the window.
    var isOnGlass = false

    var body: some View {
        VStack(spacing: 0) {
            Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                .font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            Divider()
        }
        .background(isOnGlass ? AnyShapeStyle(.clear) : AnyShapeStyle(.background))
        .announces(isNews ? text : "")
    }
}

private struct CopyLinkButton: View {
    let session: Session
    @State private var isDone = false
    /// The copy the mark was last shown for.
    @State private var shown: Int

    init(session: Session) { self.session = session; _shown = State(initialValue: session.linkCopies) }

    var body: some View {
        Button(action: session.copyLink) {
            Label { Text(isDone ? "링크를 복사했습니다" : "링크 복사") } icon: { Image(systemName: isDone ? "checkmark" : "link").contentTransition(.symbolEffect(.replace)) }
        }
            .animation(Motion.move(), value: isDone)
            .help("티켓 링크 복사 (⇧⌘C)")
            // Also after the menu's command; a second copy shows the mark for its full time.
            .task(id: session.linkCopies) {
                guard session.linkCopies != shown else { return }
                shown = session.linkCopies
                isDone = true
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { isDone = false }
            }
    }
}

/// In the menu of a row.
struct LinkButtons: View {
    let url: URL

    var body: some View {
        Button("링크 복사") { putOnPasteboard(url) }
        Button("브라우저에서 열기") { openInBrowser(url) }
    }
}

@discardableResult @MainActor func putOnPasteboard(_ url: URL) -> Bool {
    NSPasteboard.general.clearContents()
    return NSPasteboard.general.setString(url.absoluteString, forType: .string)
}

func openInBrowser(_ url: URL) {
    guard ["https", "http", "mailto"].contains(url.scheme?.lowercased()) else { return }
    NSWorkspace.shared.open(url)
}

func shortTime(_ date: Date) -> String {
    Calendar.current.isDateInToday(date)
        ? date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: AppLanguage.locale))
        : date.formatted(Date.FormatStyle(locale: AppLanguage.locale).month().day())
}

/// How much the comment field takes from the page. Apart from the view's state: the page isn't built anew for that.
@MainActor @Observable
final class FieldRoom {
    private(set) var height = 0.0
    /// How long the field takes to get there.
    @ObservationIgnored private(set) var seconds = 0.0
    /// It went there with a movement, not at once as with another issue.
    @ObservationIgnored private(set) var isMoving = false
    @ObservationIgnored var changed: () -> Void = {}

    func take(_ height: Double, in seconds: Double) {
        guard height != self.height else { return }
        isMoving = seconds > 0
        self.height = height; self.seconds = seconds
        changed()
        self.seconds = 0
    }
}

private struct FieldGround: View {
    let room: FieldRoom
    let isOpaque: Bool
    let limit: Double

    var body: some View {
        let isWriting = room.height > limit
        Color(nsColor: .textBackgroundColor).opacity(isOpaque ? 1 : isWriting ? 0.5 : 0).animation(room.isMoving ? Motion.fade() : nil, value: isWriting)
    }
}
