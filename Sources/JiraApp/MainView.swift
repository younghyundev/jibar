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
            VStack(spacing: 24) {
                Dinosaur.picture(width: 96)
                LoginView(session: session).frame(width: 400)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            SearchField(model: model, isFocused: $isSearchFocused).padding(.horizontal, 12).padding(.vertical, 8)
            if model.query.allSatisfy(\.isWhitespace) {
                HStack(spacing: 4) {
                    TabPicker(tab: Binding(get: { model.tab }, set: { model.tab = $0 }), unread: model.unreadText)
                    if model.isRefreshing || model.isLoadingWork {
                        ProgressView().controlSize(.small).frame(width: 32, height: 28).accessibilityLabel("새로고침하는 중")
                    } else {
                        IconButton(name: "새로고침 (⌘R)", icon: "arrow.clockwise", action: session.reload)
                    }
                }
                .padding(.leading, 12).padding(.trailing, 8).padding(.bottom, 8)
                UpdateNote(session: session)
                AlertsNote(session: session)
                if model.tab == .notices { MarkAllBar(model: model).padding(.horizontal, 12).padding(.bottom, 4) }
                switch model.tab {
                case .notices: NoticeList(model: model)
                case .work: WorkList(model: model)
                }
            } else {
                HitList(model: model)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Failed after the issue was left.
            ForEach(model.failedElsewhere, id: \.self) { key in
                Button { model.openIssue(IssueLink(key: key)) } label: { NoteBar(text: "\(key): 변경이 저장되지 않았을 수 있습니다. 눌러서 확인하세요.") }.buttonStyle(.plain)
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
            TextField("이슈 찾기", text: $model.query, prompt: Text("티켓 번호나 제목"))
                .textFieldStyle(.plain).labelsHidden().focused($isFocused)
                .onSubmit { Task { await model.goToQuery() } }
                .onExitCommand { model.query = "" }
            if !model.query.isEmpty {
                Button("지우기", systemImage: "xmark.circle.fill") { model.query = ""; isFocused = true }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("지우기 (esc)")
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
                ContentUnavailableView("검색하지 못했습니다", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if model.hits?.isEmpty == true {
                ContentUnavailableView("찾은 이슈가 없습니다", systemImage: "magnifyingglass", description: Text("번호 전체나 제목에 있는 단어의 앞부분으로 찾습니다."))
            }
        }
    }
}

struct HitRow: View {
    let hit: Hit
    var showsStatus = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(hit.key).monospacedDigit()
                if showsStatus { StatusLabel(name: hit.status, category: hit.statusCategory) }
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

struct NoticeList: View {
    let model: AppModel

    var body: some View {
        List(selection: Binding(get: { model.selectedID }, set: { model.select($0) })) {
            ForEach(model.notices) { notice in
                NoticeRow(notice: notice).tag(notice.id).contextMenu {
                    if !notice.isRead { Button("읽음으로 표시") { Task { await model.markRead(notice.id) } } }
                    if let url = notice.url { LinkButtons(url: url) }
                }
            }
        }
        .overlay {
            if model.notices.isEmpty, model.listError == nil { Text(model.hasLooked ? "알림이 없습니다" : "알림을 불러오는 중…").foregroundStyle(.secondary) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let text = model.listError ?? (model.usesFallback ? "알림함을 읽지 못해 최근에 바뀐 내 이슈를 보여 줍니다. 일부 알림은 빠질 수 있습니다." : nil) {
                NoteBar(text: text)
            }
        }
    }
}

struct NoticeRow: View {
    let notice: Notice

    @AppStorage(Zoom.key) private var zoom = 1.0
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.colorSchemeContrast) private var contrast
    /// What was read steps back, but not on the color of the row that is open, nor where more contrast is asked for.
    private var isDimmed: Bool { notice.isRead && prominence == .standard && contrast == .standard }
    /// A longer name could push the title out of its two lines, the sooner the larger the text.
    private var nameLimit: Int { Int(12 / max(1, zoom)) }

    /// What was written stands out; where nothing was, the title does.
    private var hasExcerpt: Bool { notice.excerpt != nil }
    private var weight: Font.Weight { notice.isRead ? .regular : .semibold }

    /// One text, so a long title goes on below the name.
    private var headline: Text {
        let title = Text(notice.title).foregroundStyle(hasExcerpt ? .secondary : .primary)
        guard let actor = notice.actor else { return title }
        let name = actor.count > nameLimit ? actor.prefix(nameLimit) + "…" : actor[...]
        return Text(name).foregroundStyle(.secondary) + Text("  ") + title
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(notice.isRead ? .clear : .accentColor).frame(width: 8, height: 8).padding(.top, 4)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let actor = notice.actor { Avatar(name: actor, url: notice.avatar) }
                    headline.scaledFont(hasExcerpt ? 12 : 13, hasExcerpt ? .regular : weight).lineLimit(2)
                        .accessibilityLabel([notice.actor, notice.title].compactMap { $0 }.joined(separator: ", "))
                }
                if let excerpt = notice.excerpt { Text(excerpt).scaledFont(13, weight).foregroundStyle(.primary).lineLimit(2) }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(notice.message).scaledFont(11).lineLimit(1)
                    Spacer(minLength: 4)
                    if let date = notice.date { Text(shortTime(date)).scaledFont(10).monospacedDigit() }
                }
                .foregroundStyle(.secondary)
            }
        }
        .opacity(isDimmed ? 0.7 : 1)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityValue(notice.isRead ? "" : "안 읽음")
    }
}

struct DetailView: View {
    let session: Session
    /// The comment asked about before it is deleted.
    @State private var doomed: String?
    private var model: AppModel { session.model }
    @AppStorage(Zoom.key) private var zoom = 1.0
    @AppStorage(DetailsPanel.shownKey) private var showsDetails = true
    @State private var width = CGFloat.infinity
    private var isNarrow: Bool { width < panelWidth + 320 }
    @State private var showsInstead = false
    private var panelWidth: CGFloat { 280 * max(1, zoom) }

    var body: some View {
        // Not `inspector`: inside this split view its toolbar separator collides with the sidebar's and the app dies (macOS 15.5).
        VStack(spacing: 0) {
            // Above both, so it shows whichever of them does.
            if let open = model.open, let issue = open.issue {
                if let error = open.error { NoteBar(text: error) }
                if let error = model.editError(issue.key) { NoteBar(text: error) }
            }
            columns
        }
        .navigationTitle(model.open.map { $0.issue?.summary ?? $0.link.key } ?? "Jibar")
        .navigationSubtitle(model.open?.issue.map { "\($0.key) · \($0.status)" } ?? "")
        .onChange(of: model.open?.link) { showsInstead = false; doomed = nil; session.finder.hide() }
        .onChange(of: session.finder.requests) { showsInstead = false }
        .onChange(of: session.detailsRequests) { if model.open?.issue != nil { toggleDetails() } }
        .confirmationDialog("이 댓글을 지울까요?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { id in
            Button("지우기", role: .destructive) { Task { await model.deleteComment(id) } }
            Button("취소", role: .cancel) {}
        } message: { id in
            let replies = model.replyCount(id)
            Text((replies > 0 ? "답글 \(replies)개가 달려 있습니다. " : "") + "Jira에서도 지워지며 되돌릴 수 없습니다.")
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
                            .help((isNarrow ? showsInstead : showsDetails) ? "세부정보 숨기기 (⌥⌘I)" : "세부정보 보기 (⌥⌘I)").disabled(open.issue == nil)
                    }
                }
            }
    }

    private func toggleDetails() { if isNarrow { showsInstead.toggle() } else { showsDetails.toggle() } }

    private var columns: some View {
        HStack(spacing: 0) {
            // Without the room for both, the details take the place of the text while they are asked for.
            if !(isNarrow && showsInstead && model.open?.issue != nil) { content.frame(maxWidth: .infinity, maxHeight: .infinity) }
            if isNarrow ? showsInstead : showsDetails, let issue = model.open?.issue, let account = model.client?.account {
                if !isNarrow { Divider() }
                DetailsPanel(model: model, issue: issue, account: account).id(issue.key).frame(maxWidth: isNarrow ? .infinity : panelWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    @ViewBuilder private var content: some View {
        if let open = model.open {
            VStack(spacing: 0) {
                if let issue = open.issue, let comments = open.comments, let client = model.client {
                    if session.finder.isShown { FindBar(finder: session.finder) }
                    IssueWebView(page: IssuePage.page(issue: issue, comments: comments, focus: open.focus, me: model.me, site: client.site),
                                 focus: open.focus, client: client, zoom: zoom, openIssue: model.openIssue, finder: session.finder,
                                 menu: { id in comments.comments.first { $0.id == id }.map { IssuePage.menu(for: $0, me: model.me, hasChange: model.hasChange(of: id)) } ?? [] }) { action in
                        switch action {
                        case .reply(let id): model.startReply(to: id)
                        case .react(let id), .editOnWeb(let id): openInBrowser(client.site.issueURL(issue.key).appending(queryItems: [URLQueryItem(name: "focusedCommentId", value: id)]))
                        case .edit(let id): model.startEdit(of: id)
                        case .delete(let id): if model.canDelete(id) { doomed = id }
                        case .showOnWeb: openInBrowser(client.site.issueURL(issue.key))
                        case .menu: break
                        }
                    }
                    Divider()
                    Composer(model: model, key: open.link.key).id("\(open.link.key) \(model.editedComment(open.link.key) ?? "")")
                } else if let error = open.error {
                    ContentUnavailableView {
                        Label("이슈를 열 수 없습니다", systemImage: "exclamationmark.triangle")
                    } description: { Text(error) } actions: {
                        Button("다시 시도") { model.reloadIssue() }
                        if let url = model.client?.site.issueURL(open.link.key) { Button("브라우저에서 열기") { openInBrowser(url) } }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else if let notice = model.selected {
            ContentUnavailableView {
                Label(notice.title, systemImage: "bell")
            } description: { Text(notice.excerpt ?? notice.message) } actions: {
                if let url = notice.url { Button("브라우저에서 열기") { openInBrowser(url) } }
            }
        } else {
            ContentUnavailableView {
                Label { Text("알림이나 작업을 선택하세요") } icon: { Dinosaur.picture(width: 96) }
            }
        }
    }
}

struct NoteBar: View {
    let text: String

    var body: some View {
        VStack(spacing: 0) {
            Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                .font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            Divider()
        }
        .background(.background)
    }
}

private struct CopyLinkButton: View {
    let session: Session
    @State private var isDone = false
    /// The copy the mark was last shown for.
    @State private var shown: Int

    init(session: Session) { self.session = session; _shown = State(initialValue: session.linkCopies) }

    var body: some View {
        Button(isDone ? "링크를 복사했습니다" : "링크 복사", systemImage: isDone ? "checkmark" : "link", action: session.copyLink)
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
    let korean = Locale(identifier: "ko_KR")
    return Calendar.current.isDateInToday(date)
        ? date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: korean))
        : date.formatted(Date.FormatStyle(locale: korean).month().day())
}
