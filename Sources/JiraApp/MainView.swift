import JiraCore
import SwiftUI

struct MainView: View {
    let session: Session
    private var model: AppModel { session.model }

    var body: some View {
        switch model.phase {
        case .starting:
            ProgressView("키체인에서 로그인 정보를 읽는 중…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .needsLogin:
            LoginView(session: session).frame(width: 400).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            NavigationSplitView {
                NoticeList(model: model).navigationSplitViewColumnWidth(min: 260, ideal: 330, max: 460)
            } detail: {
                DetailView(model: model)
            }
            .toolbar {
                Button("새로고침", systemImage: "arrow.clockwise", action: session.reload).help("새로고침 (⌘R)")
            }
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
                    if let url = notice.url { Button("브라우저에서 열기") { openInBrowser(url) } }
                }
            }
        }
        .overlay {
            if model.notices.isEmpty, model.listError == nil { Text("알림이 없습니다").foregroundStyle(.secondary) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let text = model.listError ?? (model.usesFallback ? "알림함을 읽지 못해 최근에 바뀐 내 이슈를 보여 줍니다. 일부 알림은 빠질 수 있습니다." : nil) {
                NoteBar(text: text)
            }
        }
        .navigationTitle("알림")
        .navigationSubtitle(model.unreadText.map { "안 읽음 \($0)" } ?? "")
    }
}

struct NoticeRow: View {
    let notice: Notice

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(notice.isRead ? .clear : .accentColor).frame(width: 8, height: 8).padding(.top, 4)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text([notice.actor, notice.message].compactMap { $0 }.joined(separator: " "))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    if let date = notice.date { Text(shortTime(date)).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                }
                Text(notice.title).fontWeight(notice.isRead ? .regular : .semibold).foregroundStyle(.primary).lineLimit(2)
                if let excerpt = notice.excerpt { Text(excerpt).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityValue(notice.isRead ? "" : "안 읽음")
    }
}

struct DetailView: View {
    let model: AppModel

    var body: some View {
        if let open = model.open {
            VStack(spacing: 0) {
                if let issue = open.issue, let comments = open.comments, let client = model.client {
                    IssueHeader(issue: issue, url: client.site.issueURL(issue.key))
                    Divider()
                    if let error = open.error { NoteBar(text: error) }
                    IssueWebView(page: IssuePage.page(issue: issue, comments: comments, focus: open.focus, site: client.site),
                                 focus: open.focus, client: client, openIssue: model.openIssue)
                    Divider()
                    Composer(model: model, key: open.link.key).id(open.link.key)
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
            .navigationTitle(open.link.key)
            .navigationSubtitle(open.isLoading && open.issue != nil ? "불러오는 중…" : "")
        } else if let notice = model.selected {
            ContentUnavailableView {
                Label(notice.title, systemImage: "bell")
            } description: { Text(notice.excerpt ?? notice.message) } actions: {
                if let url = notice.url { Button("브라우저에서 열기") { openInBrowser(url) } }
            }
        } else {
            ContentUnavailableView("알림을 선택하세요", systemImage: "bell")
        }
    }
}

struct IssueHeader: View {
    let issue: Issue
    let url: URL

    private var statusColor: Color {
        switch issue.statusCategory { case "done": .green; case "indeterminate": .blue; default: .gray }
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Text(issue.summary).font(.title2.weight(.semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    HStack(spacing: 8) {
                        Circle().fill(statusColor).frame(width: 8, height: 8)
                        Text(issue.status).fontWeight(.medium).foregroundStyle(.primary)
                    }
                    Text([issue.type, issue.priority].compactMap { $0 }.joined(separator: " · "))
                    Text("담당 \(issue.assignee ?? "없음")")
                    if let reporter = issue.reporter { Text("보고 \(reporter)") }
                    if let updated = issue.updated { Text("수정 \(shortTime(updated))") }
                }
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("브라우저에서 열기", systemImage: "safari") { openInBrowser(url) }.labelStyle(.iconOnly).help("브라우저에서 열기")
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
    }
}

struct Composer: View {
    let model: AppModel
    let key: String

    private var draft: Binding<String> { Binding(get: { model.draft(key) }, set: { model.setDraft($0, for: key) }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = model.sendError(key) { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout) }
            HStack(alignment: .bottom) {
                TextEditor(text: draft)
                    .font(.body).scrollContentBackground(.hidden).padding(8).frame(height: 80)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                    .overlay(alignment: .topLeading) {
                        if draft.wrappedValue.isEmpty {
                            Text("댓글 쓰기").foregroundStyle(.secondary).padding(.leading, 13).padding(.top, 8).allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel("댓글")
                Button(model.isSending(key) ? "보내는 중…" : "보내기") { Task { await model.sendComment(to: key) } }
                    .keyboardShortcut(.return, modifiers: .command).disabled(!model.canSend(key)).help("보내기 (⌘↩)")
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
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
