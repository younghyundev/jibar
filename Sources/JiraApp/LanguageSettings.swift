import JiraCore
import SwiftUI

struct LanguageSettings: View {
    let session: Session
    @State private var language = chosen
    @State private var system = systemLanguages

    var body: some View {
        Section {
            Picker("언어", selection: Binding(get: { language }, set: { $0.save(to: .standard); language = $0 })) {
                Text("시스템 설정 따르기").tag(AppLanguage.system)
                Text(verbatim: "한국어").tag(AppLanguage.korean)
                Text(verbatim: "English").tag(AppLanguage.english)
            }
            if language.resolved(for: system) != .running {
                LabeledContent("다시 시작하면 바뀝니다") { Button("다시 시작", action: session.restartForLanguage) }
            }
        }
        // Either may have been changed in the system's settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in (language, system) = (Self.chosen, Self.systemLanguages) }
    }

    private static var chosen: AppLanguage {
        AppLanguage.chosen(in: Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain) ?? [:])
    }

    private static var systemLanguages: [String] {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String] ?? []
    }
}
