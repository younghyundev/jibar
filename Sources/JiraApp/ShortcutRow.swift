import AppKit
import JiraCore
import SwiftUI

/// The search bar's shortcut: click, then press the new one.
struct ShortcutRow: View {
    let session: Session
    @State private var recorder = Recorder()

    var body: some View {
        LabeledContent("단축키") {
            HStack(spacing: 8) {
                Button { recorder.isOn ? recorder.stop() : recorder.start(session) } label: {
                    Text(recorder.isOn ? localized("키를 누르세요") : session.shortcut?.text ?? localized("없음")).monospacedDigit().frame(minWidth: 88)
                }
                .accessibilityLabel("서치바 단축키 바꾸기").accessibilityValue(session.shortcut?.text ?? localized("없음"))
                .help("누른 뒤 새 단축키를 누릅니다. esc로 취소합니다.")
                if !recorder.isOn, session.shortcut != nil {
                    Button("단축키 없애기", systemImage: "xmark.circle.fill") { recorder.problem = session.change(to: nil) }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("단축키 없애기")
                }
                if !recorder.isOn, session.shortcut != .standard {
                    Button("기본값으로") { recorder.problem = session.change(to: .standard) }
                }
            }
        }
        .onDisappear { recorder.stop() }
        if recorder.isOn, recorder.problem == nil {
            Text("새 단축키를 누르세요. esc를 누르면 취소합니다.").font(.callout).foregroundStyle(.secondary)
        } else if let problem = recorder.problem ?? (session.hotKeyFailed ? localized("이 단축키를 쓸 수 없습니다. 다른 것으로 바꾸세요.") : nil) {
            Text(problem).font(.callout).foregroundStyle(Color.late)
        }
    }
}

@MainActor @Observable
private final class Recorder {
    private(set) var isOn = false
    var problem: String?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private weak var session: Session?

    func start(_ session: Session) {
        guard !isOn else { return }
        self.session = session; isOn = true; problem = nil
        // The present one would open the search bar instead of being heard here.
        session.pauseHotKey()
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.take(event) }
                return nil
            },
        ].compactMap { $0 }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func stop() {
        guard isOn else { return }
        end()
        session?.resumeHotKey()
    }

    private func end() {
        isOn = false; problem = nil
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        observer.map(NotificationCenter.default.removeObserver); observer = nil
    }

    private func take(_ event: NSEvent) {
        guard isOn, !event.isARepeat, let session else { return }
        let new = Shortcut(event)
        if event.keyCode == 53, new.modifiers.isEmpty { return stop() }
        // Another try may follow.
        if let found = new.problem ?? session.change(to: new) { session.pauseHotKey(); problem = found; return }
        // The new one is at work already.
        end()
    }
}
