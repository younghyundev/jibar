import JiraCore
import SwiftUI

/// The login as the whole window. It scrolls when the window is too low for it.
struct LoginScreen: View {
    let session: Session

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: 0) {
                    Dinosaur.picture(width: 84)
                    Text("Jira 로그인").font(.title.weight(.semibold)).padding(.top, 16).accessibilityAddTraits(.isHeader)
                    Text("알림과 내 작업을 브라우저 없이 봅니다").foregroundStyle(.secondary).padding(.top, 4)
                    LoginView(session: session, isBoxed: true).padding(.top, 24)
                }
                .frame(width: 400)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

struct LoginView: View {
    let session: Session
    /// Draws its own box. In the settings the section is the box.
    var isBoxed = false
    var done: () -> Void = {}
    @State private var site = ""
    @State private var email = ""
    @State private var token = ""
    @State private var message: String?
    @State private var isBusy = false
    @State private var showsSteps = false
    @State private var attempt: Task<Void, Never>?
    @FocusState private var focus: Field?

    private enum Field { case site, email, token }
    private static let tokenPage = URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isBoxed {
                fields.background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
            } else {
                fields
            }
            if let message = message ?? session.model.listError {
                Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Button(action: logIn) {
                HStack(spacing: 6) {
                    if isBusy { ProgressView().controlSize(.small) }
                    Text(isBusy ? "확인하는 중…" : "로그인")
                }
                .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(isBusy || site.isEmpty || email.isEmpty || token.isEmpty)
            Label("토큰은 이 맥의 키체인에만 저장합니다", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        .onAppear {
            if site.isEmpty { site = session.savedSite }
            if email.isEmpty { email = session.savedEmail }
            focus = site.isEmpty ? .site : email.isEmpty ? .email : .token
        }
        .onDisappear {
            attempt?.cancel()
            // What is typed may still be here when it comes back.
            isBusy = false
        }
    }

    private var fields: some View {
        VStack(spacing: 0) {
            row(localized("사이트"), .site) { TextField("사이트", text: $site, prompt: Text(verbatim: localized("회사이름.atlassian.net"))).focused($focus, equals: .site) }
            line
            row(localized("이메일"), .email) { TextField("이메일", text: $email, prompt: Text("Atlassian 계정 이메일")).focused($focus, equals: .email) }
            line
            row(localized("API 토큰"), .token) {
                SecureField("API 토큰", text: $token, prompt: Text("붙여 넣기")).focused($focus, equals: .token)
                Button("만들기") { showsSteps.toggle() }.controlSize(.small).help("API 토큰 만드는 방법")
                    // The settings window can't scroll, so it must not grow.
                    .popover(isPresented: Binding { showsSteps && !isBoxed } set: { showsSteps = $0 }) { steps.frame(width: 320).padding(16) }
            }
            if showsSteps, isBoxed {
                line
                steps.padding(.horizontal, inset).padding(.vertical, 12)
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 8) {
            step(1, localized("Atlassian에서 「API 토큰 만들기」를 누릅니다. 범위를 지정하는 토큰은 쓸 수 없습니다."))
            step(2, localized("이름을 적고 만료일을 골라 만듭니다."))
            step(3, localized("토큰을 복사해 위에 붙여 넣습니다."))
            Link(destination: Self.tokenPage) { Label("Atlassian 열기", systemImage: "arrow.up.right") }
                .buttonStyle(.bordered).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inset: CGFloat { isBoxed ? 14 : 0 }
    private var line: some View { Divider().padding(.leading, inset) }

    private func row(_ name: String, _ field: Field, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 10) {
            // The field says its name itself.
            Text(name).accessibilityHidden(true)
            content().textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, inset).frame(minHeight: 40)
        .contentShape(.rect).onTapGesture { focus = field }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "\(number).").monospacedDigit().foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout).accessibilityElement(children: .combine)
    }

    private func logIn() {
        isBusy = true
        attempt = Task {
            let answer = await session.logIn(site: site, email: email, token: token)
            guard !Task.isCancelled else { return }
            message = answer
            if message == nil { token = ""; done() }
            isBusy = false
        }
    }
}
