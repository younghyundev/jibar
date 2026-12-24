import AppKit
import JiraCore
import Observation
import UserNotifications

/// Joins the model to this Mac: Keychain, notifications and the window.
@MainActor @Observable
final class Session {
    let model = AppModel()
    /// Set by the menu bar label, the one view that always exists.
    @ObservationIgnored var openWindow: () -> Void = {}
    @ObservationIgnored private let transport: Transport = CommandLine.arguments.contains("--demo") ? DemoTransport() : NetworkTransport()
    /// Goes up when the search field should take the keyboard.
    var findRequests = 0
    /// Goes up with every link copied.
    private(set) var linkCopies = 0
    private static let siteKey = "site"
    private static let emailKey = "email"
    private static let bannerLimit = 3

    var savedSite: String { UserDefaults.standard.string(forKey: Self.siteKey) ?? "" }

    func start() {
        model.onNew = { [weak self] in self?.announce($0) }
        if transport is DemoTransport {
            model.connect(JiraClient(site: DemoTransport.site, credentials: Credentials(email: "demo", token: "demo"), transport: transport))
            return
        }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
        Task {
            let site = Site(savedSite), credentials = await Self.loadCredentials()
            // A login made meanwhile in Settings wins.
            guard model.phase == .starting else { return }
            guard let site, let credentials else {
                model.requireLogin()
                return
            }
            model.connect(JiraClient(site: site, credentials: credentials, transport: transport))
        }
    }

    private static func loadCredentials() async -> Credentials? {
        let email = UserDefaults.standard.string(forKey: emailKey)
        return await Task.detached { Keychain.load(email: email) }.value
    }

    /// Checks the login with Jira before saving it. Returns what went wrong, or nil.
    func logIn(site text: String, email: String, token: String) async -> String? {
        guard !(transport is DemoTransport) else { return "데모에서는 로그인할 수 없습니다." }
        guard let site = Site(text) else { return "사이트는 회사이름.atlassian.net 형식으로 입력하세요." }
        let credentials = Credentials(email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                                      token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        let client = JiraClient(site: site, credentials: credentials, transport: transport)
        do { try await client.checkLogin() } catch { return error.localizedDescription }
        guard await Task.detached(operation: { Keychain.save(credentials) }).value else { return "키체인에 저장하지 못했습니다." }
        UserDefaults.standard.set(site.host, forKey: Self.siteKey)
        UserDefaults.standard.set(credentials.email, forKey: Self.emailKey)
        model.connect(client)
        return nil
    }

    func showWindow() {
        openWindow()
        NSApp.activate()
    }

    func refreshList() {
        Task {
            await model.refresh()
            if model.work != nil || model.tab == .work { await model.refreshWork() }
        }
    }

    /// The open issue's address on the web.
    var openURL: URL? { model.open.flatMap { model.client?.site.issueURL($0.link.key) } }

    func copyLink() {
        guard let openURL else { return }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(openURL.absoluteString, forType: .string) { linkCopies += 1 }
    }

    func reload() {
        refreshList()
        model.reloadIssue()
    }

    private func announce(_ notices: [Notice]) {
        guard !(transport is DemoTransport) else { return }
        for notice in notices.prefix(Self.bannerLimit) {
            let content = UNMutableNotificationContent()
            content.title = [notice.actor, notice.message].compactMap { $0 }.joined(separator: " ")
            content.subtitle = notice.title
            content.body = notice.excerpt ?? ""
            content.sound = .default
            content.userInfo = ["notice": notice.id, "url": notice.url?.absoluteString ?? ""]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notice.id, content: content, trigger: nil))
        }
        guard notices.count > Self.bannerLimit else { return }
        let content = UNMutableNotificationContent()
        content.title = "새 알림이 \(notices.count - Self.bannerLimit)개 더 있습니다"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "more", content: content, trigger: nil))
    }
}
