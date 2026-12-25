import Foundation
import Testing
@testable import JiraCore

struct LanguageTests {
    @Test func readsTheChoiceFromTheAppsOwnSettings() {
        #expect(AppLanguage.chosen(in: [:]) == .system)
        #expect(AppLanguage.chosen(in: ["AppleLanguages": [String]()]) == .system)
        #expect(AppLanguage.chosen(in: ["AppleLanguages": ["ko-KR", "en"]]) == .korean)
        #expect(AppLanguage.chosen(in: ["AppleLanguages": ["en-KR"]]) == .english)
    }

    @Test func savesAndClearsTheChoice() throws {
        let name = "LanguageTests.\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func saved() -> AppLanguage { AppLanguage.chosen(in: defaults.persistentDomain(forName: name) ?? [:]) }
        for language in [AppLanguage.english, .korean, .system] {
            language.save(to: defaults)
            #expect(saved() == language)
        }
    }

    /// Korean on a Korean Mac, English on every other.
    @Test(arguments: [(["ko-KR"], AppLanguage.korean), (["en-US", "ko-KR"], .english), (["ja-JP"], .english), (["ja-JP", "ko-KR"], .korean), ([], .english)])
    func followsTheSystem(languages: [String], expected: AppLanguage) {
        #expect(AppLanguage.system.resolved(for: languages) == expected)
        #expect(AppLanguage.korean.resolved(for: languages) == .korean)
        #expect(AppLanguage.english.resolved(for: languages) == .english)
    }

    @Test func isKoreanWithoutTranslations() {
        #expect(AppLanguage.running == .korean)
        #expect(localized("\(3)일 남음") == "3일 남음")
    }
}
