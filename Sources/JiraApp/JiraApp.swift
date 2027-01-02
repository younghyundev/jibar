import JiraCore
import SwiftUI
import UserNotifications

@main
struct JiraApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    init() { ScrollBars.hideWhenIdle() }

    var body: some Scene {
        Window("Jibar", id: "main") {
            MainView(session: delegate.session)
        }
        .defaultSize(width: 1080, height: 720)
        .windowResizability(.contentMinSize)
        // Also when it was closed before the app quit: it is what opens the windows later on.
        .defaultLaunchBehavior(.presented)
        .commands {
            CommandGroup(after: .appInfo) {
                if delegate.session.updater.version != nil { Button("업데이트 확인…") { delegate.session.checkForUpdate() } }
            }
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button("새로고침") { delegate.session.reload() }.keyboardShortcut("r")
                Button("세부정보 보기 또는 숨기기") { delegate.session.toggleDetails() }.keyboardShortcut("i", modifiers: [.command, .option])
            }
            CommandGroup(replacing: .textEditing) {
                Button("본문에서 찾기") { delegate.session.find() }.keyboardShortcut("f")
                Button("다음 찾기") { delegate.session.findAgain() }.keyboardShortcut("g")
                Button("이전 찾기") { delegate.session.findAgain(backwards: true) }.keyboardShortcut("g", modifiers: [.command, .shift])
                Button("티켓 찾기") { delegate.session.findRequests += 1 }.keyboardShortcut("f", modifiers: [.command, .shift])
                Divider()
                Button("티켓 링크 복사") { delegate.session.copyLink() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
            }
            ZoomCommands()
            CommandMenu("이동") {
                Button("알림") { delegate.session.show(.notices) }.keyboardShortcut("1")
                Button("내 작업") { delegate.session.show(.work) }.keyboardShortcut("2")
                Divider()
                Button("뒤로") { delegate.session.model.goBack() }.keyboardShortcut("[")
                Button("앞으로") { delegate.session.model.goForward() }.keyboardShortcut("]")
                Divider()
                Button("브라우저에서 열기") { delegate.session.openOnWeb() }.keyboardShortcut("o", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .help) {
                Button("Jibar 도움말") { openInBrowser(Session.helpPage) }
            }
        }

        Settings {
            SettingsView(session: delegate.session)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let session = Session()
    private var menuBar: MenuBar?

    /// Before the first window shows.
    func applicationWillFinishLaunching(_ notification: Notification) { Theme.chosen.apply() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().setNotificationCategories(BannerActions.categories)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [session] _ in
                MainActor.assumeIsolated { session.refreshList() }
            }
        menuBar = MenuBar(session: session)
        session.start()
        // With the Mac, only the menu bar item: the window comes when it is wanted.
        if LoginItem.isLaunching { session.hideFirstWindow() }
    }

    /// Back from the system's settings, perhaps, or to look at the list.
    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await session.checkAlerts() }
        Task { await session.model.refreshIfOld(); await session.model.catchUp() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // One that was asked for by hand waits for its button.
        if Session.updatesItself { session.updater.install() } else { session.updater.discard() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { !session.isReopening }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content, action = response.actionIdentifier
        let id = content.userInfo["notice"] as? String, url = (content.userInfo["url"] as? String).flatMap { URL(string: $0) }
        let account = content.userInfo["account"] as? String
        let banner = account.flatMap { account in id.flatMap { id in url.map { Banner(notice: id, url: $0, account: account) } } }
        let text = (response as? UNTextInputNotificationResponse)?.userText ?? "", title = content.subtitle
        if let banner, action == BannerActions.readID { return await session.model.markRead(banner) }
        // Sent without a word, it is a click.
        if let banner, action == BannerActions.replyID, !text.allSatisfy(\.isWhitespace) { return await session.reply(text, to: banner, title: title) }
        await MainActor.run {
            if let id, let url { session.model.openBanner(id, url: url, account: account) }
            session.showWindow()
        }
    }
}
