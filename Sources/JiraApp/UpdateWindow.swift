import JiraCore
import SwiftUI

/// Answers someone who asked for an update, from the first look until it is ready.
final class UpdateWindow: NSWindow {
    static let id = "update"

    init(session: Session) {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        title = localized("업데이트"); titleVisibility = .hidden; titlebarAppearsTransparent = true
        isReleasedWhenClosed = false; isRestorable = false; isMovableByWindowBackground = true
        for button in [ButtonType.miniaturizeButton, .zoomButton] { standardWindowButton(button)?.isHidden = true }
        contentViewController = NSHostingController(rootView: UpdateAnswer(session: session) { [weak self] in self?.close() })
    }

    func show() {
        if !isVisible {
            // `center` goes by the size it has now.
            if let view = contentViewController?.view { setContentSize(view.fittingSize) }
            center()
        }
        makeKeyAndOrderFront(nil)
    }

    /// Esc, also where the only button is the default one.
    override func cancelOperation(_ sender: Any?) { close() }
}

private struct UpdateAnswer: View {
    let session: Session
    let close: () -> Void
    @AppStorage(Session.updatesKey) private var isAutomatic = true

    var body: some View {
        UpdateMessage(state: session.updater.state, changes: session.updater.changes, version: session.versionText, installsOnQuit: isAutomatic, close: close, retry: { Task { await session.updater.check() } }, restart: session.restartToUpdate)
    }
}

struct UpdateMessage: View {
    let state: Updater.State
    var changes: [String] = []
    /// The one in use.
    let version: String
    let installsOnQuit: Bool
    let close, retry, restart: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if hasNews { news }
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
                if isBusy { ProgressView().progressViewStyle(.linear).padding(.top, 2).accessibilityLabel(title) }
                HStack(spacing: 8) { Spacer(minLength: 0); buttons }.padding(.top, 10)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding([.horizontal, .bottom], 20).padding(.top, 4).frame(width: 420)
    }

    private var hasNews: Bool { switch state { case .ready, .available: !changes.isEmpty; default: false } }

    private var news: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(verbatim: "•").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(verbatim: change)
                }
            }
        }
        .font(.callout).padding(.vertical, 4)
        .accessibilityElement(children: .contain).accessibilityLabel(localized("바뀐 점"))
    }

    private var isBusy: Bool { switch state { case .idle, .checking, .downloading: true; default: false } }

    private var title: String {
        switch state {
        // Asked for, but not begun yet.
        case .idle, .checking: localized("업데이트를 확인하는 중…")
        case .downloading(let new): localized("Jibar \(new) 받는 중…")
        case .current: localized("최신 버전입니다")
        case .ready(let new): localized("Jibar \(new) 업데이트가 준비됐습니다")
        case .available(let new): localized("Jibar \(new) 업데이트가 있습니다")
        case .failed: localized("업데이트를 확인하지 못했습니다")
        }
    }

    private var detail: String? {
        switch state {
        case .checking, .idle: nil
        case .downloading: localized("이 창을 닫아도 계속 받습니다.")
        case .current: localized("지금 버전은 Jibar \(version)입니다.")
        case .ready: installsOnQuit ? localized("다시 시작하면 바로 설치됩니다. 나중에 Jibar를 종료할 때 설치할 수도 있습니다.") : localized("다시 시작하면 바로 설치됩니다.")
        case .available: localized("이 위치에서는 앱이 스스로 업데이트할 수 없습니다. 웹에서 받아 설치하세요.")
        case .failed(let reason): reason
        }
    }

    @ViewBuilder private var buttons: some View {
        switch state {
        case .idle, .checking, .downloading: Button("닫기", action: close).keyboardShortcut(.cancelAction)
        case .current: Button("확인", action: close).keyboardShortcut(.defaultAction)
        case .ready:
            Button("나중에", action: close).keyboardShortcut(.cancelAction)
            Button("다시 시작", action: restart).keyboardShortcut(.defaultAction)
        case .available:
            Button("나중에", action: close).keyboardShortcut(.cancelAction)
            Button("받기") { openInBrowser(Updater.page); close() }.keyboardShortcut(.defaultAction)
        case .failed:
            Button("닫기", action: close).keyboardShortcut(.cancelAction)
            Button("다시 확인", action: retry).keyboardShortcut(.defaultAction)
        }
    }
}
