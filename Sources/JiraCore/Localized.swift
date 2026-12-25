import Foundation

/// The words in the app's language. The code has them in Korean; Resources/en.lproj has the English.
public func localized(_ words: String.LocalizationValue) -> String { String(localized: words) }

/// Set in the app's settings. macOS keeps it in the same place as the language it lets people choose for one app.
public enum AppLanguage: String, CaseIterable, Sendable {
    case system, korean = "ko", english = "en"

    static let key = "AppleLanguages"

    /// What the words on the screen are in: fixed when the app starts. Where there are no translations, as in tests, Korean.
    public static let running: AppLanguage = Bundle.main.localizedString(forKey: "AppLanguage", value: nil, table: nil) == "en" ? .english : .korean

    /// For dates and numbers. Without translations it is Korean too, whatever the Mac is set to.
    public static let locale = running == .english ? Locale.current : Locale(identifier: "ko_KR")

    /// `preferences` are the app's own, without the system's.
    public static func chosen(in preferences: [String: Any]) -> AppLanguage {
        guard let first = (preferences[key] as? [String])?.first else { return .system }
        return first.hasPrefix("ko") ? .korean : .english
    }

    /// Takes effect when the app starts again.
    public func save(to defaults: UserDefaults) {
        if self == .system { defaults.removeObject(forKey: Self.key) } else { defaults.set([rawValue], forKey: Self.key) }
    }

    /// The language the app starts in with this choice, on a system that prefers `languages`.
    public func resolved(for languages: [String]) -> AppLanguage {
        guard self == .system else { return self }
        return Bundle.preferredLocalizations(from: ["en", "ko"], forPreferences: languages).first == "ko" ? .korean : .english
    }
}
