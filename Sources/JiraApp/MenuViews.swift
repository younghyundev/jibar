import JiraCore
import SwiftUI

struct MenuLabel: View {
    let session: Session
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let count = session.model.unreadText
        HStack {
            Image(systemName: "bell")
            if let count { Text(count) }
        }
        .accessibilityLabel(count.map { "Jira 안 읽은 알림 \($0)개" } ?? "Jira")
        .task { session.openWindow = { openWindow(id: "main") } }
    }
}

struct MenuPanel: View {
    let session: Session
    @Environment(\.dismiss) private var dismiss
    private var model: AppModel { session.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let unread = model.notices.filter { !$0.isRead }
            if model.phase == .needsLogin {
                Text("로그인이 필요합니다").padding(16)
            } else if unread.isEmpty {
                Text(model.listError ?? (model.usesFallback ? "알림함을 읽지 못해 안 읽은 알림을 알 수 없습니다" : model.hasMoreUnread ? "안 읽은 알림을 더 불러오는 중…" : "안 읽은 알림이 없습니다")).foregroundStyle(.secondary).padding(16)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(unread) { notice in
                            Button { model.select(notice.id); show() } label: {
                                NoticeRow(notice: notice).padding(.horizontal, 12).padding(.vertical, 4).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
                .frame(height: min(CGFloat(unread.count) * 88, 440))
            }
            Divider()
            HStack {
                Button("창 열기", action: show)
                Button("새로고침", action: session.refreshList)
                Spacer()
                Button("종료") { NSApp.terminate(nil) }
            }
            .padding(12)
        }
        .frame(width: 360)
    }

    private func show() {
        dismiss()
        session.showWindow()
    }
}

struct LoginView: View {
    let session: Session
    @State private var site = ""
    @State private var email = ""
    @State private var token = ""
    @State private var message: String?
    @State private var isBusy = false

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
                    Task {
                        message = await session.logIn(site: site, email: email, token: token)
                        if message == nil { token = "" }
                        isBusy = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isBusy || site.isEmpty || email.isEmpty || token.isEmpty)
            }
        }
        .onAppear { if site.isEmpty { site = session.savedSite } }
    }
}
