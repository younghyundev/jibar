import JiraCore
import SwiftUI

/// What isn't tried enough yet. All of it is off until it is turned on here.
struct ExperimentalSettings: View {
    let session: Session
    @AppStorage(Alerts.actionsKey) private var hasActions = false
    @AppStorage(Alerts.wantedKey) private var wantsBanners = true
    @AppStorage(Alerts.styleKey) private var style = BannerStyle.full

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Dinosaur.picture(width: 62)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("먼저 써 보는 기능").font(.headline)
                        Text("아직 충분히 시험하지 못해 제대로 동작하지 않을 수 있습니다. 언제든 끌 수 있습니다.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            Section {
                Toggle(isOn: $hasActions) {
                    Text("배너에서 답글 쓰기와 읽음 표시")
                    Text("배너에 답글과 읽음으로 표시 버튼을 붙입니다.")
                }
                if hasActions, let obstacle {
                    Label { Text(obstacle) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }.font(.callout)
                }
                note("bell.badge", "켠 뒤에 오는 배너부터 버튼이 나옵니다")
                note("arrowshape.turn.up.left", "답글은 원래 댓글 아래에 바로 올라갑니다")
                note("tray", "보내지 못한 글은 앱을 끌 때까지 티켓의 댓글 칸 위에 남습니다")
            }
            Section {
                LabeledContent("잘 안 되는 점이 있나요?") { Link("GitHub에서 알리기…", destination: Session.reportPage).buttonStyle(.bordered) }
            }
        }
        .settingsPane()
        .task { await session.checkAlerts() }
    }

    /// Why no button would come although it is turned on.
    private var obstacle: LocalizedStringKey? {
        if !wantsBanners { return "알림 탭에서 「새 알림을 배너로 받기」를 켜야 합니다" }
        if session.alerts == .off { return "macOS 알림이 꺼져 있습니다" }
        if session.alerts == .notAsked { return "알림 탭에서 macOS 알림을 허용해야 합니다" }
        if style == .hidden { return "배너 형식이 「내용 숨김」이면 버튼이 나오지 않습니다" }
        return session.model.usesFallback ? "지금은 알림함을 읽지 못해 버튼이 나오지 않습니다" : nil
    }

    private func note(_ icon: String, _ text: LocalizedStringKey) -> some View {
        Label { Text(text) } icon: { Image(systemName: icon).foregroundStyle(.tint) }
            .font(.callout).foregroundStyle(hasActions ? .primary : .secondary).animation(Motion.fade(), value: hasActions)
    }
}
