import Foundation

/// What was typed into the search field, as Jira searches. The two run apart, so that many titles with a
/// number in them can't crowd out the issue that has this number.
struct IssueQuery: Equatable {
    /// Finds the issues whose key the text may mean.
    let byKey: String?
    let byTitle: String?

    /// Nil when there is nothing to look for.
    init?(_ text: String, projects: [String]) {
        if let key = Self.key(text) {
            byKey = Self.jql(keys: [key])
            byTitle = nil
            return
        }
        // Letters and digits only: nothing left that JQL or its text search would read as syntax.
        let words = text.split { !$0.isLetter && !$0.isNumber }.prefix(8).map(String.init)
        guard !words.isEmpty else { return nil }
        byKey = Self.isNumber(text) && !projects.isEmpty ? Self.jql(keys: projects.map { "\($0)-\(words[0])" }) : nil
        byTitle = words.map { "summary ~ \"\($0)*\"" }.joined(separator: " AND ") + " ORDER BY updated DESC"
    }

    private static func jql(keys: [String]) -> String {
        "key in (\(keys.map { "\"\($0)\"" }.joined(separator: ", "))) ORDER BY updated DESC"
    }

    /// Whether the text is a number alone, which needs the projects to make a key.
    static func isNumber(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /[0-9]{1,9}/) != nil
    }

    /// "ab-12" typed as a key.
    static func key(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return text.wholeMatch(of: /[A-Z][A-Z0-9_]*-[0-9]+/) == nil ? nil : text
    }
}
