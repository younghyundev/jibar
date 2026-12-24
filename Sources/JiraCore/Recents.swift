import Foundation

/// The issues opened last, newest first, kept for the next start. Each account has its own.
struct Recents {
    static let limit = 8
    private static let key = "recentIssues"
    private let account: String
    private let defaults: UserDefaults?
    /// Without a status: it would be the one from back then.
    private(set) var issues: [Hit] = []

    init(account: String, defaults: UserDefaults?) {
        self.account = account; self.defaults = defaults
        issues = (defaults?.dictionary(forKey: Self.key)?[account] as? [[String]] ?? []).filter { $0.count == 2 }.prefix(Self.limit).map { Self.hit($0[0], $0[1]) }
    }

    mutating func add(_ key: String, _ summary: String) {
        issues = Array(([Self.hit(key, summary)] + issues.filter { $0.key != key }).prefix(Self.limit))
        guard let defaults else { return }
        let saved = defaults.dictionary(forKey: Self.key) ?? [:]
        defaults.set(saved.merging([account: issues.map { [$0.key, $0.summary] }]) { $1 }, forKey: Self.key)
    }

    private static func hit(_ key: String, _ summary: String) -> Hit {
        Hit(key: key, summary: summary, type: nil, status: "", statusCategory: nil, updated: nil)
    }
}
