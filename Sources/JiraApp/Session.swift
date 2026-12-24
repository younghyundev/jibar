import AppKit
import JiraCore
import Observation
@preconcurrency import UserNotifications

/// Joins the model to this Mac: Keychain, notifications and the window.
@MainActor @Observable
final class Session {
    let model = AppModel(defaults: CommandLine.arguments.contains("--demo") ? nil : .standard)
    /// Set by the menu bar label, the one view that always exists.
    @ObservationIgnored var openWindow: () -> Void = {}
    @ObservationIgnored private let transport: Transport = CommandLine.arguments.contains("--demo") ? DemoTransport() : NetworkTransport()
    /// Goes up when the search field should take the keyboard.
    var findRequests = 0
    /// Goes up with every link copied.
    private(set) var linkCopies = 0
    private(set) var alerts = Alerts.unknown
    private(set) var hotKeyFailed = false
    private(set) var shortcut = HotKey.saved
    /// Where the search bar looks for branches.
    var repoFolder: URL? = UserDefaults.standard.string(forKey: repoFolderKey).map { URL(filePath: $0) } {
        didSet { UserDefaults.standard.set(repoFolder?.path, forKey: Self.repoFolderKey) }
    }
    private static let repoFolderKey = "repoFolder"
    private static let siteKey = "site"
    private static let emailKey = "email"
    private static let bannerLimit = 3

    var savedEmail: String { UserDefaults.standard.string(forKey: Self.emailKey) ?? "" }
    var savedSite: String { UserDefaults.standard.string(forKey: Self.siteKey) ?? "" }

    func start() {
        HotKey.shared.action = { [weak self] in self?.quickPanel.toggle() }
        model.onNew = { [weak self] in self?.announce($0) }
        if transport is DemoTransport {
            model.connect(JiraClient(site: DemoTransport.site, credentials: Credentials(email: "demo", token: "demo"), transport: transport))
            return
        }
        Task {
            await askForAlerts()
        }
        resumeHotKey()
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
        // Given up while Jira was asked.
        guard !Task.isCancelled else { return nil }
        guard await Task.detached(operation: { Keychain.save(credentials) }).value else { return "키체인에 저장하지 못했습니다." }
        UserDefaults.standard.set(site.host, forKey: Self.siteKey)
        UserDefaults.standard.set(credentials.email, forKey: Self.emailKey)
        model.connect(client)
        return nil
    }

    /// From any app.
    @ObservationIgnored private(set) lazy var quickPanel = QuickPanel(model: model, folder: { [weak self] in self?.repoFolder }) { [weak self] link in
        self?.model.openIssue(link)
        self?.showWindow()
    } logIn: { [weak self] in self?.showWindow() }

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

    /// Returns what went wrong, or nil. The one before stays when the new one is refused.
    func change(to new: Shortcut?) -> String? {
        if let new, new.isTakenBySystem { return "\(new.text)는 macOS가 쓰는 단축키입니다. 다른 것을 고르세요." }
        guard HotKey.shared.use(new) else {
            resumeHotKey()
            return "\(new?.text ?? "") 단축키를 쓸 수 없습니다. 다른 것을 누르세요."
        }
        hotKeyFailed = false; shortcut = new; HotKey.saved = new
        return nil
    }

    func pauseHotKey() { HotKey.shared.use(nil) }

    /// macOS may have been given the same one since it was chosen; then it is left alone.
    func resumeHotKey() {
        let isTaken = shortcut?.isTakenBySystem == true
        hotKeyFailed = !HotKey.shared.use(isTaken ? nil : shortcut) || isTaken
    }

    // MARK: Banners

    func checkAlerts() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        alerts = switch settings.authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .off
        default: settings.alertStyle == .none ? .off : .on
        }
        // Turned off again some day, it is worth telling again.
        if alerts == .on { UserDefaults.standard.removeObject(forKey: Alerts.hidesNoteKey) }
    }

    /// macOS asks only once; after that this changes nothing.
    func askForAlerts() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await checkAlerts()
    }

    func openAlertSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") { NSWorkspace.shared.open(url) }
    }

    /// Returns what went wrong, or nil.
    func sendTestAlert() async -> String? {
        let content = UNMutableNotificationContent()
        content.title = "Jibar 시험 알림"
        content.body = "새 알림이 오면 이렇게 보입니다."
        content.sound = Alerts.sound
        do { try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: content, trigger: nil)) } catch { return error.localizedDescription }
        return nil
    }

    private func announce(_ notices: [Notice]) {
        guard !(transport is DemoTransport), Alerts.isWanted else { return }
        let filter = Alerts.filter, notices = notices.filter { filter.wants($0, me: model.me) }
        for notice in notices.prefix(Self.bannerLimit) {
            let content = UNMutableNotificationContent()
            content.title = [notice.actor, notice.message].compactMap { $0 }.joined(separator: " ")
            content.subtitle = notice.title
            content.body = notice.excerpt ?? ""
            content.sound = Alerts.sound
            content.userInfo = ["notice": notice.id, "url": notice.url?.absoluteString ?? ""]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notice.id, content: content, trigger: nil))
        }
        guard notices.count > Self.bannerLimit else { return }
        let content = UNMutableNotificationContent()
        content.title = "새 알림이 \(notices.count - Self.bannerLimit)개 더 있습니다"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "more", content: content, trigger: nil))
    }
}
