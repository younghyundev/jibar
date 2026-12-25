import JiraCore
import SwiftUI

/// Where a new version waits for the restart.
struct UpdateNote: View {
    let session: Session

    var body: some View {
        switch session.updater.state {
        case .ready(let version): row(localized("Jibar \(version) 업데이트가 준비됐습니다")) { Button("다시 시작", action: session.restartToUpdate).help("Jibar를 다시 시작해 업데이트") }
        case .available(let version): row(localized("Jibar \(version)이 나왔습니다")) { Button("받기") { openInBrowser(Updater.page) }.help("웹에서 받기") }
        default: EmptyView()
        }
    }

    private func row(_ text: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle").foregroundStyle(.tint).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            button()
        }
        .scaledFont(12).padding(.horizontal, 12).padding(.bottom, 8)
    }
}

struct UpdateSettings: View {
    let session: Session
    @AppStorage(Session.updatesKey) private var isAutomatic = true

    var body: some View {
        let updater = session.updater
        Section("업데이트") {
            if updater.version == nil {
                LabeledContent("버전", value: session.versionText)
                Text("직접 빌드한 앱은 자동으로 업데이트되지 않습니다.").font(.callout).foregroundStyle(.secondary)
            } else {
                Toggle("자동으로 업데이트", isOn: $isAutomatic).onChange(of: isAutomatic) { if isAutomatic { Task { await updater.check() } } }
                LabeledContent("버전 \(session.versionText)") {
                    HStack(spacing: 8) {
                        switch updater.state {
                        case .idle: EmptyView()
                        case .checking: Text("확인하는 중…")
                        case .current: Text("최신 버전입니다")
                        case .downloading(let version): Text("\(version) 받는 중…")
                        case .ready(let version): Text("\(version) 준비됨")
                        case .available(let version): Text("\(version) 나옴")
                        case .failed: Text("확인하지 못함")
                        }
                        switch updater.state {
                        case .ready: Button("다시 시작", action: session.restartToUpdate)
                        case .available: Button("받기") { openInBrowser(Updater.page) }
                        default: Button("지금 확인") { Task { await updater.check() } }.disabled(updater.isBusy)
                        }
                    }
                }
                if case .failed(let reason) = updater.state { Text(reason).font(.callout).foregroundStyle(.secondary) }
            }
        }
    }
}
