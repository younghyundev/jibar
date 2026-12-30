import Foundation

/// A version an issue is meant for, which is a release in Jira.
public struct FixVersion: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// The day it is to be released, as Jira writes it. Never guessed from the name.
    public let due: String?
    public let isReleased: Bool

    init?(_ item: [String: Any]) {
        guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
        self.id = id; self.name = name
        due = item["releaseDate"] as? String; isReleased = item["released"] as? Bool ?? false
    }
}

/// The issues a version has.
public struct VersionWork: Equatable, Sendable {
    /// Nil until they are known.
    public internal(set) var issues: [Hit]?
    public internal(set) var assignees: [String: Assigned] = [:]
    /// There are more than these, so they say nothing about how far it is.
    public internal(set) var isCut = false
    public internal(set) var error: String?

    public func count(_ category: String) -> Int { (issues ?? []).count { $0.statusCategory == category } }
}

extension Site {
    /// Its page on the web, in the project of the issue `key`.
    public func versionURL(_ version: String, ofIssue key: String) -> URL? {
        guard let dash = key.lastIndex(of: "-"), JiraClient.isVersion(version) else { return nil }
        return url.appending(path: "projects/\(key[..<dash])/versions/\(version)")
    }
}
