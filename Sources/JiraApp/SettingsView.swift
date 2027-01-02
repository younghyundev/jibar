import JiraCore
import ServiceManagement
import SwiftUI
import UserNotifications

/// Whether macOS shows this app's banners.
enum Alerts {
    case unknown, notAsked, off, on

    static let wantedKey = "banners", soundKey = "bannerSound", hidesNoteKey = "hidesAlertsNote", mutesWatchingKey = "mutesWatchedBanners", styleKey = "bannerStyle", actionsKey = "bannerActions"
    /// What is off is kept, so a kind that is new comes until it is turned off.
    static func mutedKey(_ kind: NoticeKind) -> String { "mutedBanner.\(kind.rawValue)" }
    static var filter: BannerFilter {
        BannerFilter(muted: Set(NoticeKind.allCases.filter { UserDefaults.standard.bool(forKey: mutedKey($0)) }), mutesWatching: UserDefaults.standard.bool(forKey: mutesWatchingKey))
    }
    static var style: BannerStyle { UserDefaults.standard.string(forKey: styleKey).flatMap(BannerStyle.init) ?? .full }
    /// Experimental, so off until it is turned on.
    static var hasActions: Bool { UserDefaults.standard.bool(forKey: actionsKey) }
    static var isWanted: Bool { UserDefaults.standard.object(forKey: wantedKey) as? Bool ?? true }
    static var sound: UNNotificationSound? { UserDefaults.standard.object(forKey: soundKey) as? Bool ?? true ? .default : nil }
}

struct SettingsView: View {
    let session: Session

    var body: some View {
        TabView {
            Tab("일반", systemImage: "gearshape") { GeneralSettings(session: session) }
            Tab("화면", systemImage: "paintbrush") { LookSettings() }
            Tab("알림", systemImage: "bell") { AlertSettings(session: session) }
            Tab("서치바", systemImage: "magnifyingglass") { SearchBarSettings(session: session) }
            Tab("실험적 기능", systemImage: "flask") { ExperimentalSettings(session: session) }
        }
    }
}

extension View {
    func settingsPane() -> some View { formStyle(.grouped).toggleStyle(SwitchStyle()).frame(width: 480).fixedSize(horizontal: false, vertical: true) }
}

struct GeneralSettings: View {
    let session: Session
    @State private var showsLogin = false
    @State private var loginItem = LoginItem.status
    @State private var startError: String?

    var body: some View {
        Form {
            Section("시작") {
                Toggle("로그인할 때 자동 실행", isOn: Binding(get: { loginItem == .enabled || loginItem == .requiresApproval }, set: { startError = LoginItem.set($0); loginItem = LoginItem.status }))
                if loginItem == .requiresApproval {
                    LabeledContent("시스템 설정에서 허용해야 합니다") { Button("시스템 설정 열기") { SMAppService.openSystemSettingsLoginItems() } }
                }
                if let startError { Text(startError).font(.callout).foregroundStyle(Color.late) }
            }
            LanguageSettings(session: session)
            UpdateSettings(session: session)
            Section("계정") {
                if session.model.phase == .ready, !showsLogin {
                    LabeledContent("회사 주소", value: session.savedSite)
                    LabeledContent("이메일", value: session.savedEmail)
                    LabeledContent("로그인 정보") { Button("다시 입력…") { showsLogin = true } }
                } else {
                    LoginView(session: session) { showsLogin = false }
                    if session.model.phase == .ready { Button("취소") { showsLogin = false } }
                }
            }
        }
        .settingsPane()
        // It may have been changed in the system's settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in loginItem = LoginItem.status }
    }
}

struct SearchBarSettings: View {
    let session: Session

    var body: some View {
        Form {
            Section("단축키") { ShortcutRow(session: session) }
            Section("작업 중인 브랜치") { FolderRow(session: session) }
        }
        .settingsPane()
    }
}

struct AlertSettings: View {
    let session: Session
    @AppStorage(Alerts.wantedKey) private var wantsBanners = true
    @AppStorage(Alerts.soundKey) private var wantsSound = true
    @AppStorage(Alerts.styleKey) private var style = BannerStyle.full
    @AppStorage(Session.refreshKey) private var minutes = 1
    @State private var testResult: String?

    var body: some View {
        Form {
            Section {
                Picker("새로고침 주기", selection: $minutes) { ForEach(Session.refreshChoices, id: \.self) { Text("\($0)분").tag($0) } }
                    .onChange(of: minutes) { session.setInterval() }
            } footer: {
                Text("배너는 새로고침할 때 옵니다. 앱이나 메뉴 막대 창을 열면 읽은 지 1분이 넘은 목록은 바로 새로 읽습니다.").font(.callout).foregroundStyle(.secondary)
            }
            Section("배너") {
                Toggle("새 알림을 배너로 받기", isOn: $wantsBanners)
                Toggle("소리 내기", isOn: $wantsSound).disabled(!wantsBanners)
                permission
            }
            Section("배너 형식") {
                BannerStyles(chosen: $style).disabled(!wantsBanners)
                LabeledContent("이 형식으로 시험 알림") {
                    Button("보내기") { Task { testResult = await session.sendTestAlert() ?? localized("보냈습니다. 배너가 안 보이면 집중 모드를 확인하세요.") } }.disabled(session.alerts != .on)
                }
                if let testResult { Text(testResult).font(.callout).foregroundStyle(.secondary) }
            }
            Section {
                ForEach(NoticeKind.allCases, id: \.self) { MuteToggle(name: $0.name, key: Alerts.mutedKey($0)) }
                MuteToggle(name: localized("지켜보기만 하는 티켓의 알림"), key: Alerts.mutesWatchingKey)
            } header: { Text("배너로 받을 알림") } footer: {
                Text("끈 알림도 목록에는 나옵니다. 나를 멘션한 알림은 지켜보기만 하는 티켓이어도 옵니다.").font(.callout).foregroundStyle(.secondary)
            }
            .disabled(!wantsBanners)
        }
        // Taller than some screens; it scrolls instead.
        .formStyle(.grouped).toggleStyle(SwitchStyle()).frame(width: 480, height: 620)
        .task { await session.checkAlerts() }
    }

    private var permission: some View {
        LabeledContent("macOS 알림 권한") {
            HStack(spacing: 8) {
                switch session.alerts {
                case .unknown: Text("확인하는 중…")
                case .on: Text("허용됨")
                case .off:
                    Label { Text("꺼짐") } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                    Button("시스템 설정 열기", action: session.openAlertSettings)
                case .notAsked: Button("허용 요청") { Task { await session.askForAlerts() } }
                }
            }
        }
    }
}

/// On unless it was turned off.
private struct MuteToggle: View {
    let name: String
    @AppStorage private var isMuted: Bool

    init(name: String, key: String) { self.name = name; _isMuted = AppStorage(wrappedValue: false, key) }

    var body: some View { Toggle(name, isOn: Binding(get: { !isMuted }, set: { isMuted = !$0 })) }
}

private extension NoticeKind {
    var name: String {
        switch self {
        case .mention: localized("나를 멘션")
        case .comment: localized("댓글")
        case .assignment: localized("담당자 지정")
        case .change: localized("상태와 내용 변경")
        case .reaction: localized("이모지 반응")
        case .other: localized("그 밖 (새 티켓, 기한 등)")
        }
    }
}

/// In the list while macOS keeps the banners back, until it is closed.
struct AlertsNote: View {
    let session: Session
    @AppStorage(Alerts.wantedKey) private var wantsBanners = true
    @AppStorage(Alerts.hidesNoteKey) private var isHidden = false

    var body: some View {
        if session.alerts == .off, wantsBanners, !isHidden {
            HStack(spacing: 8) {
                Image(systemName: "bell.slash").foregroundStyle(.orange).accessibilityHidden(true)
                Text("macOS 알림이 꺼져 있습니다").fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("설정 열기", action: session.openAlertSettings)
                Button("닫기", systemImage: "xmark") { isHidden = true }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("닫기")
            }
            .scaledFont(12).padding(.horizontal, 12).padding(.bottom, 8)
        }
    }
}
