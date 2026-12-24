import JiraCore
import SwiftUI
import UserNotifications

@main
struct JiraApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Jibar", id: "main") {
            MainView(session: delegate.session)
        }
        .defaultSize(width: 1080, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button("새로고침") { delegate.session.reload() }.keyboardShortcut("r")
            }
            CommandGroup(replacing: .textEditing) {
                Button("이슈 찾기") { delegate.session.findRequests += 1 }.keyboardShortcut("f")
                Button("티켓 링크 복사") { delegate.session.copyLink() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
            }
            ZoomCommands()
            CommandMenu("이동") {
                Button("뒤로") { delegate.session.model.goBack() }.keyboardShortcut("[")
                Button("앞으로") { delegate.session.model.goForward() }.keyboardShortcut("]")
            }
        }

        MenuBarExtra {
            MenuPanel(session: delegate.session)
        } label: {
            MenuLabel(session: delegate.session)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(session: delegate.session)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let session = Session()

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [session] _ in
                MainActor.assumeIsolated { session.refreshList() }
            }
        session.start()
        // With the Mac, only the menu bar item: the window comes when it is wanted.
        if LoginItem.isLaunching { NSApp.windows.filter { $0.identifier?.rawValue.hasPrefix("main") == true }.forEach { $0.close() } }
    }

    /// Back from the system's settings, perhaps.
    func applicationDidBecomeActive(_ notification: Notification) { Task { await session.checkAlerts() } }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let id = info["notice"] as? String, url = (info["url"] as? String).flatMap { URL(string: $0) }
        await MainActor.run {
            if let id, let url { session.model.openBanner(id, url: url) }
            session.showWindow()
        }
    }
}
