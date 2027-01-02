import AppKit
import JiraCore
import Observation
@preconcurrency import UserNotifications

/// Joins the model to this Mac: Keychain, notifications and the window.
@MainActor @Observable
final class Session {
    let model = AppModel(defaults: CommandLine.arguments.contains("--demo") ? nil : .standard)
    /// Set by the main window, which is there at every launch. They work after it is closed too.
    @ObservationIgnored private var openWindow: (() -> Void)?
    @ObservationIgnored private var comingForward: Task<Void, Never>?
    /// This app is opening itself to come forward, which is no wish for the main window.
    @ObservationIgnored private var reopening = Date.distantPast
    /// The word of it may come after it is done.
    var isReopening: Bool { abs(reopening.timeIntervalSinceNow) < 1 }
    @ObservationIgnored private var openSettings: (() -> Void)?
    @ObservationIgnored private var updateWindow: UpdateWindow?
    @ObservationIgnored private var hidesFirstWindow = false
    @ObservationIgnored private let transport: Transport = CommandLine.arguments.contains("--demo") ? DemoTransport() : NetworkTransport()
    /// Goes up when the search field should take the keyboard.
    var findRequests = 0
    /// Goes up when the lists, and when the details, are asked for from the menu.
    private(set) var listRequests = 0
    private(set) var detailsRequests = 0
    let finder = PageFinder()
    let versionText = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let reportPage = URL(string: "https://github.com/younghyundev/jibar/issues/new")!
    static let helpPage = URL(string: "https://github.com/younghyundev/jibar" + (AppLanguage.running == .english ? "/blob/main/README.en.md" : "#readme"))!
    static let updatesKey = "updatesAutomatically"
    static var updatesItself: Bool { UserDefaults.standard.object(forKey: updatesKey) as? Bool ?? true }
    private static let updateInterval = Duration.seconds(6 * 60 * 60)
    /// Only what package.sh made says that it is a release.
    @ObservationIgnored private(set) lazy var updater = Updater(
        version: Bundle.main.object(forInfoDictionaryKey: "JibarRelease") as? Bool == true ? AppVersion(versionText) : nil,
        app: Bundle.main.bundleURL, bundleID: Bundle.main.bundleIdentifier ?? "",
        transport: NetworkTransport { $0.host() == "github.com" || $0.host()?.hasSuffix(".githubusercontent.com") == true })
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

    static let refreshKey = "refreshMinutes"
    static let refreshChoices = [1, 5, 10]

    /// As chosen in the settings.
    func setInterval() {
        let minutes = UserDefaults.standard.integer(forKey: Self.refreshKey)
        model.interval = TimeInterval(Self.refreshChoices.contains(minutes) ? minutes : 1) * 60
    }

    func start() {
        setInterval()
        HotKey.shared.action = { [weak self] in self?.quickPanel.toggle() }
        model.onNew = { [weak self] in self?.announce($0) }
        model.isIssueInSight = { NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible && $0.occlusionState.contains(.visible) } }
        if transport is DemoTransport {
            model.connect(JiraClient(site: DemoTransport.site, credentials: Credentials(email: "demo", token: "demo"), transport: transport))
            return
        }
        Task {
            await askForAlerts()
        }
        resumeHotKey()
        Task {
            while updater.version != nil {
                if Self.updatesItself { await updater.check() }
                try? await Task.sleep(for: Self.updateInterval, clock: .continuous)
            }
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
    func logIn(company text: String, email: String, token: String) async -> String? {
        guard !(transport is DemoTransport) else { return localized("데모에서는 로그인할 수 없습니다.") }
        guard let site = Site(company: text) else { return localized("atlassian.net으로 끝나는 주소만 쓸 수 있습니다.") }
        let credentials = Credentials(email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                                      token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        let client = JiraClient(site: site, credentials: credentials, transport: transport)
        do { try await client.checkLogin() } catch { return error.localizedDescription }
        // Given up while Jira was asked.
        guard !Task.isCancelled else { return nil }
        guard await Task.detached(operation: { Keychain.save(credentials) }).value else { return localized("키체인에 저장하지 못했습니다.") }
        UserDefaults.standard.set(site.host, forKey: Self.siteKey)
        UserDefaults.standard.set(credentials.email, forKey: Self.emailKey)
        finder.reset()
        model.connect(client)
        return nil
    }

    /// From any app.
    @ObservationIgnored private(set) lazy var quickPanel = QuickPanel(model: model, folder: { [weak self] in self?.repoFolder }) { [weak self] link in
        self?.model.openIssue(link)
        self?.showWindow()
    } logIn: { [weak self] in self?.showWindow() }

    func setOpeners(window: @escaping () -> Void, settings: @escaping () -> Void) {
        openWindow = window; openSettings = settings
        if hidesFirstWindow { hideFirstWindow() }
    }

    /// Not before it has said how to open it again.
    func hideFirstWindow() {
        hidesFirstWindow = openWindow == nil
        guard !hidesFirstWindow else { return }
        // Once it is done appearing.
        DispatchQueue.main.async { NSApp.windows.filter { $0.identifier?.rawValue.hasPrefix("main") == true }.forEach { $0.close() } }
    }

    func showWindow() {
        openWindow?()
        comeForward("main")
    }

    func showSettings() {
        openSettings?()
        comeForward("com_apple_SwiftUI_Settings")
    }

    /// Over the app being used. `activate` alone only asks, and macOS may leave the window behind that app.
    private func comeForward(_ id: String) {
        var wasUp = false
        func window() -> NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(id) == true } }
        func wasClosed() -> Bool { wasUp && window().map { !$0.isVisible && !$0.isMiniaturized } ?? false }
        func raise() {
            guard let window = window(), !wasClosed() else { return }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            wasUp = true
        }
        func front() -> pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        let before = front()
        NSApp.unhide(nil)
        NSApp.activate()
        raise()
        comingForward?.cancel()
        comingForward = Task {
            // Once it has been active, or another app has come to the front, what is in front is the user's choice.
            for _ in 0..<10 {
                do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
                // Becoming active gives the keyboard to the window that had it last.
                if NSApp.isActive { return raise() }
                let now = front()
                if now != before, now != ProcessInfo.processInfo.processIdentifier { return }
            }
            if wasClosed() { return }
            raise()
            // As a click in the Dock does it.
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            reopening = .now
            _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
            for _ in 0..<10 where !NSApp.isActive { try? await Task.sleep(for: .milliseconds(30)) }
            if !Task.isCancelled { raise() }
        }
    }

    /// From the menu.
    func checkForUpdate() {
        if updateWindow == nil { updateWindow = UpdateWindow(session: self) }
        updateWindow?.show()
        comeForward(UpdateWindow.id)
        Task { await updater.check() }
    }

    private func tellOfFailure(_ title: String, _ text: String) {
        updateWindow?.close()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }

    func restartToUpdate() {
        restart(after: updater.install) {
            tellOfFailure(localized("업데이트를 설치하지 못했습니다"), localized("설정의 일반 탭에서 업데이트 상태를 확인하세요."))
        }
    }

    /// The language is fixed when the app starts.
    func restartForLanguage() {
        restart(after: { true }) { tellOfFailure(localized("다시 시작하지 못했습니다"), localized("Jibar를 종료한 뒤 다시 여세요.")) }
    }

    private func restart(after prepare: () -> Bool, failed: () -> Void) {
        if model.hasDrafts {
            let alert = NSAlert()
            alert.messageText = localized("쓰던 글이 있습니다")
            alert.informativeText = localized("지금 다시 시작하면 보내지 않은 댓글과 저장하지 않은 제목이 사라집니다.")
            alert.addButton(withTitle: localized("취소")); alert.addButton(withTitle: localized("다시 시작")).hasDestructiveAction = true
            NSApp.activate()
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        // Waits until this one is gone.
        let opener = Process()
        opener.executableURL = URL(filePath: "/bin/sh")
        opener.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        guard (try? opener.run()) != nil else { return failed() }
        guard prepare() else {
            opener.terminate()
            return failed()
        }
        NSApp.terminate(nil)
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
        if let openURL, putOnPasteboard(openURL) { linkCopies += 1 }
    }

    func openOnWeb() { if let openURL { openInBrowser(openURL) } }
    func toggleDetails() { detailsRequests += 1 }

    /// In the open issue, or for one while there is none.
    func find() { if model.open?.issue != nil, model.open?.comments != nil { finder.show() } else { findRequests += 1 } }

    func findAgain(backwards: Bool = false) {
        if !finder.isShown || !finder.isInSight { find() }
        Task { await finder.find(backwards: backwards) }
    }

    func show(_ tab: AppModel.Tab) { model.query = ""; model.tab = tab; listRequests += 1 }

    func reload() {
        refreshList()
        model.reloadIssue()
        if !model.query.isEmpty { Task { await model.searchAgain() } }
    }

    /// Returns what went wrong, or nil. The one before stays when the new one is refused.
    func change(to new: Shortcut?) -> String? {
        if let new, new.isTakenBySystem { return localized("\(new.text)는 macOS가 쓰는 단축키입니다. 다른 것을 고르세요.") }
        guard HotKey.shared.use(new) else {
            resumeHotKey()
            return localized("\(new?.text ?? "") 단축키를 쓸 수 없습니다. 다른 것을 누르세요.")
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
        content.show(BannerStyle.sample(actor: nil, message: localized("시험 알림입니다"), title: localized("여기에 티켓 제목이 나옵니다"), excerpt: localized("여기에 댓글 내용이 나옵니다")), as: Alerts.style)
        content.sound = Alerts.sound
        do { try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: content, trigger: nil)) } catch { return error.localizedDescription }
        return nil
    }

    /// Tells only what went wrong; a click on that opens the issue, where the text waits above the comment field.
    func reply(_ text: String, to banner: Banner, title: String) async {
        let content = UNMutableNotificationContent()
        switch await model.reply(text, to: banner) {
        case .sent: return
        case .sentAsNew:
            content.title = localized("답글이 새 댓글로 올라갔습니다")
            content.body = localized("Jira가 답글로 저장하지 않았습니다. 눌러서 확인하세요.")
        case .unconfirmed(let error):
            content.title = localized("답글이 올라갔는지 확인하지 못했습니다")
            content.body = localized("\(error) 쓴 글은 티켓의 댓글 칸 위에 있습니다.")
        case .failed(let error):
            content.title = localized("답글을 보내지 못했습니다")
            content.body = localized("\(error) 쓴 글은 티켓의 댓글 칸 위에 있습니다.")
        }
        content.subtitle = title
        content.sound = Alerts.sound
        content.userInfo = ["notice": banner.notice, "url": banner.url.absoluteString, "account": banner.account]
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "reply-\(UUID().uuidString)", content: content, trigger: nil))
    }

    private func announce(_ notices: [Notice]) {
        guard !(transport is DemoTransport), Alerts.isWanted else { return }
        let filter = Alerts.filter, notices = notices.filter { filter.wants($0, me: model.me) }
        for notice in notices.prefix(Self.bannerLimit) {
            let content = UNMutableNotificationContent()
            content.show(notice, as: Alerts.style)
            content.sound = Alerts.sound
            content.userInfo = ["notice": notice.id, "url": notice.url?.absoluteString ?? "", "account": model.client?.account ?? ""]
            content.categoryIdentifier = BannerActions(for: notice, style: Alerts.style, isOn: Alerts.hasActions)?.rawValue ?? ""
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notice.id, content: content, trigger: nil))
        }
        guard notices.count > Self.bannerLimit else { return }
        let content = UNMutableNotificationContent()
        content.title = localized("새 알림이 \(notices.count - Self.bannerLimit)개 더 있습니다")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "more", content: content, trigger: nil))
    }
}

extension BannerActions {
    static let readID = "read", replyID = "reply"

    /// Not from a locked Mac: anyone could answer there.
    static var categories: Set<UNNotificationCategory> {
        let read = UNNotificationAction(identifier: readID, title: localized("읽음으로 표시"), options: .authenticationRequired)
        let reply = UNTextInputNotificationAction(identifier: replyID, title: localized("답글"), options: .authenticationRequired,
                                                  textInputButtonTitle: localized("보내기"), textInputPlaceholder: localized("답글 쓰기"))
        return Set(allCases.map { UNNotificationCategory(identifier: $0.rawValue, actions: $0 == .read ? [read] : [reply, read], intentIdentifiers: []) })
    }
}

private extension UNMutableNotificationContent {
    func show(_ notice: Notice, as style: BannerStyle) {
        let text = style.text(for: notice)
        title = text.title; subtitle = text.subtitle; body = text.body
    }
}
