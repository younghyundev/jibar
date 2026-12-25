import JiraCore
import SwiftUI

struct MenuPanel: View {
    let session: Session
    /// How high it may be.
    let room: CGFloat
    let close: () -> Void
    let resized: (CGFloat) -> Void
    @State private var tab = AppModel.Tab.notices
    @AppStorage(Zoom.key) private var zoom = 1.0
    private var model: AppModel { session.model }
    /// Leaves room for what stands above and below the list, so that its buttons are always within reach.
    private var listLimit: CGFloat { min(440, max(88, room - 220 * max(1, zoom))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.phase == .needsLogin {
                Text("로그인이 필요합니다").padding(16)
            } else {
                TabPicker(tab: $tab, unread: model.unreadText).padding(12)
                UpdateNote(session: session)
                Divider()
                switch tab {
                case .notices: notices
                case .work: work
                }
            }
            Divider()
            HStack {
                IconButton(name: "창 열기", icon: "macwindow", action: show)
                IconButton(name: "새로고침", icon: "arrow.clockwise", action: session.refreshList)
                Spacer()
                IconButton(name: "설정", icon: "gearshape") { close(); session.showSettings() }
                IconButton(name: "종료", icon: "power") { NSApp.terminate(nil) }
            }
            .padding(8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resized($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Backdrop(radius: 12))
    }

    @ViewBuilder private var notices: some View {
        let unread = model.notices.filter { !$0.isRead }
        if unread.isEmpty {
            // Only once all is known to be read.
            if model.hasLooked, !model.isMarkingAll, model.listError == nil, !model.usesFallback, !model.hasMoreUnread {
                Dinosaur.picture(width: 56).frame(maxWidth: .infinity).padding(.top, 20)
            }
            Text(model.isMarkingAll ? "읽음으로 바꾸는 중…" : model.listError ?? (!model.hasLooked ? "알림을 불러오는 중…" : model.usesFallback ? "알림함을 읽지 못해 안 읽은 알림을 알 수 없습니다" : model.hasMoreUnread ? "안 읽은 알림을 더 불러오는 중…" : "안 읽은 알림이 없습니다"))
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(16)
        } else {
            MarkAllBar(model: model).padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            MenuList(guess: CGFloat(unread.count) * 88, limit: listLimit) {
                ForEach(unread) { notice in
                    MenuRow { model.tab = .notices; model.select(notice.id); show() } label: { NoticeRow(notice: notice) }
                    Divider()
                }
            }
        }
    }

    @ViewBuilder private var work: some View {
        VStack(spacing: 0) {
            if model.work != nil, let error = model.workError { NoteBar(text: error) }
            if let work = model.work, !work.isEmpty {
                MenuList(guess: CGFloat(work.count) * 64 + CGFloat(model.workGroups.count) * 32, limit: listLimit) {
                    ForEach(model.workGroups) { group in
                        WorkHeader(group: group).padding(.horizontal, 12).padding(.top, 8)
                        ForEach(group.issues) { hit in
                            MenuRow { model.tab = .work; model.openIssue(IssueLink(key: hit.key)); show() } label: { HitRow(hit: hit, showsStatus: false) }
                        }
                    }
                }
            } else {
                WorkNote(model: model).frame(maxWidth: .infinity, minHeight: 64)
            }
        }
        .task { await model.refreshWork() }
    }

    private func show() {
        close()
        session.showWindow()
    }
}

/// As high as its rows, up to a limit.
private struct MenuList<Content: View>: View {
    /// Until they are drawn.
    let guess: CGFloat
    let limit: CGFloat
    @ViewBuilder let content: Content
    @State private var height: CGFloat?

    var body: some View {
        ScrollView {
            // Not lazy: what is guessed for rows not drawn depends on the height, which would never settle.
            VStack(alignment: .leading, spacing: 0) { content }.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .frame(height: min(height ?? guess, limit))
    }
}

/// Asks once more in its own place: a dialog would close the menu bar's window.
struct MarkAllBar: View {
    let model: AppModel
    @State private var isAsking = false

    var body: some View {
        HStack(spacing: 8) {
            if model.isMarkingAll {
                ProgressView().controlSize(.small)
                Text("읽음으로 바꾸는 중…").foregroundStyle(.secondary)
            } else if isAsking, model.canMarkAll {
                Text("\(model.unreadText ?? "")개를 모두 읽음으로 바꿀까요?").fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("취소") { isAsking = false }
                Button("바꾸기") { isAsking = false; Task { await model.markAllRead() } }.buttonStyle(.borderedProminent)
            } else if model.canMarkAll {
                Spacer(minLength: 0)
                Button("모두 읽음", systemImage: "checkmark.circle") { isAsking = true }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .scaledFont(12)
    }
}

struct IconButton: View {
    let name: String
    let icon: String
    let action: () -> Void
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            Label(name, systemImage: icon).labelStyle(.iconOnly).font(.system(size: 15)).frame(width: 32, height: 28)
                .background(.quaternary.opacity(isOver ? 1 : 0), in: .rect(cornerRadius: 6)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isOver = $0 }.help(name)
    }
}

/// Opens what it shows in the window.
private struct MenuRow<Label: View>: View {
    let open: () -> Void
    @ViewBuilder let label: Label
    @State private var isOver = false

    var body: some View {
        Button(action: open) {
            label.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 4)
                .background(.quaternary.opacity(isOver ? 1 : 0)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isOver = $0 }
    }
}

struct LoginView: View {
    let session: Session
    var done: () -> Void = {}
    @State private var site = ""
    @State private var email = ""
    @State private var token = ""
    @State private var message: String?
    @State private var isBusy = false
    @State private var attempt: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Jira 로그인").font(.title2.bold())
            Form {
                TextField("사이트", text: $site, prompt: Text("회사이름.atlassian.net"))
                TextField("이메일", text: $email)
                SecureField("API 토큰", text: $token)
            }
            Link("API 토큰 만들기", destination: URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!)
            Text("토큰은 이 맥의 키체인에만 저장합니다.").font(.callout).foregroundStyle(.secondary)
            if let message = message ?? session.model.listError { Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button(isBusy ? "확인하는 중…" : "로그인") {
                    isBusy = true
                    attempt = Task {
                        let answer = await session.logIn(site: site, email: email, token: token)
                        guard !Task.isCancelled else { return }
                        message = answer
                        if message == nil { token = ""; done() }
                        isBusy = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isBusy || site.isEmpty || email.isEmpty || token.isEmpty)
            }
        }
        .onAppear { if site.isEmpty { site = session.savedSite } }
        .onDisappear { attempt?.cancel() }
    }
}
