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
                    LoginView(session: session, isBoxed: true).padding(.horizontal, 20).padding(.top, 24)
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
    /// Draws a box around each field. In the settings the section is the box.
    var isBoxed = false
    var done: () -> Void = {}
    /// Only the company's name: the domain is the same for all.
    @State private var company = ""
    @State private var email = ""
    @State private var token = ""
    @State private var message: String?
    @State private var isBusy = false
    @State private var showsSteps = false
    @State private var attempt: Task<Void, Never>?
    @FocusState private var focus: Field?

    private enum Field { case company, email, token }
    private static let tokenPage = URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isBoxed { boxes } else { rows }
            if let message = message ?? session.model.listError?.text {
                Label(message, systemImage: "exclamationmark.circle").foregroundStyle(Color.late).fixedSize(horizontal: false, vertical: true)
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
            .disabled(isBusy || Site(company: company) == nil || email.isEmpty || token.isEmpty)
            Label("토큰은 이 맥의 키체인에만 저장합니다", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        .onAppear {
            if company.isEmpty { company = Site(session.savedSite)?.company ?? "" }
            if email.isEmpty { email = session.savedEmail }
            focus = company.isEmpty ? .company : email.isEmpty ? .email : .token
        }
        // Pasted. What is typed letter by letter may go on, to another domain too, so it stays until the field is left.
        .onChange(of: company) { old, new in if Site.isPasted(new, over: old) { shorten() } }
        .onChange(of: focus) { if focus != .company { shorten() } }
        .onDisappear {
            attempt?.cancel()
            // What is typed may still be here when it comes back.
            isBusy = false
        }
    }

    private var boxes: some View {
        VStack(alignment: .leading, spacing: 14) {
            box(localized("회사 주소"), .company) {
                companyField.padding(.leading, 12)
                Divider()
                domain.padding(.horizontal, 12).frame(maxHeight: .infinity).background(.primary.opacity(0.045))
            } note: {
                if let companyNote { Text(companyNote).font(.callout).foregroundStyle(Color.late) }
            }
            box(localized("이메일"), .email) { emailField.padding(.horizontal, 12) }
            box(localized("API 토큰"), .token) { tokenField.padding(.horizontal, 12) } action: {
                Button { showsSteps.toggle() } label: {
                    HStack(spacing: 3) { Text("토큰 만들기"); Image(systemName: showsSteps ? "chevron.up" : "chevron.down").imageScale(.small).accessibilityHidden(true) }
                }
                .buttonStyle(.link).help("API 토큰 만드는 방법").accessibilityValue(showsSteps ? "펼쳐짐" : "접힘")
            } note: {
                if showsSteps { steps.padding(.top, 4) }
            }
        }
        .padding(.bottom, 2)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            row(localized("회사 주소"), .company) { HStack(spacing: 0) { companyField; domain } }
            if let companyNote { Text(companyNote).font(.callout).foregroundStyle(Color.late).frame(maxWidth: .infinity, alignment: .trailing).padding(.bottom, 8) }
            Divider()
            row(localized("이메일"), .email) { emailField }
            Divider()
            row(localized("API 토큰"), .token) {
                tokenField
                Button("만들기") { showsSteps.toggle() }.controlSize(.small).help("API 토큰 만드는 방법")
                    // The settings window can't scroll, so it must not grow.
                    .popover(isPresented: $showsSteps) { steps.frame(width: 320).padding(16) }
            }
        }
    }

    private var companyField: some View { TextField("회사 주소", text: $company, prompt: Text("회사이름")).focused($focus, equals: .company).accessibilityHint("뒤에 \(Site.domain)이 붙습니다") }
    private var emailField: some View { TextField("이메일", text: $email, prompt: Text("Atlassian 계정 이메일")).focused($focus, equals: .email) }
    private var tokenField: some View { SecureField("API 토큰", text: $token, prompt: Text("붙여 넣기")).focused($focus, equals: .token) }
    /// The field says it too.
    private var domain: some View { Text(verbatim: Site.domain).foregroundStyle(.secondary).fixedSize().accessibilityHidden(true) }

    /// Why the company can't be right, however it goes on.
    private var companyNote: String? {
        guard !Site.canBegin(with: company) else { return nil }
        return company.contains(".") && !Site.hasDomain(company) ? localized("atlassian.net으로 끝나는 주소만 쓸 수 있습니다.") : localized("회사 이름은 영문이나 숫자로 시작하고 영문, 숫자, 하이픈(-)만 씁니다.")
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

    private func box(_ name: String, _ field: Field, @ViewBuilder content: () -> some View, @ViewBuilder action: () -> some View = { EmptyView() },
                     @ViewBuilder note: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                // The field says its name itself.
                Text(name).font(.callout.weight(.medium)).accessibilityHidden(true)
                Spacer(minLength: 0)
                action().font(.callout)
            }
            HStack(spacing: 0, content: content)
                .font(.system(size: 14)).textFieldStyle(.plain).labelsHidden()
                .frame(height: 36).background(Color(nsColor: .controlBackgroundColor)).clipShape(.rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
                .overlay { RoundedRectangle(cornerRadius: 9.5).inset(by: -1.5).stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: focus == field ? 3 : 0) }
                .contentShape(.rect).onTapGesture { focus = field }
            note()
        }
    }

    private func row(_ name: String, _ field: Field, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(name).accessibilityHidden(true)
            content().textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 40)
        .contentShape(.rect).onTapGesture { focus = field }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "\(number).").monospacedDigit().foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout).accessibilityElement(children: .combine)
    }

    /// Leaves the name of a whole address or a link: the domain stands behind the field already.
    private func shorten() { if let site = Site(company), site.company != company { company = site.company } }

    private func logIn() {
        shorten()
        isBusy = true
        attempt = Task {
            let answer = await session.logIn(company: company, email: email, token: token)
            guard !Task.isCancelled else { return }
            message = answer
            if message == nil { token = ""; done() }
            isBusy = false
        }
    }
}
