import Foundation

/// Someone who has to do with the open issue.
public struct Colleague: Equatable, Sendable, Identifiable {
    /// The account's ID.
    public let id: String
    /// Empty until it is known.
    public let name: String
    public var avatar: URL?

    /// Whether this can be an account. Nothing else gets into a search or an address.
    static func isAccount(_ id: String) -> Bool { id.wholeMatch(of: /[A-Za-z0-9:_-]{1,128}/) != nil }

    init(id: String, name: String, avatar: URL? = nil) { self.id = id; self.name = name; self.avatar = avatar }
    init(_ person: Choice) { self.init(id: person.id, name: person.name, avatar: person.avatar) }
}

/// A person shown beside the open issue.
public struct Profile: Equatable, Sendable {
    public internal(set) var person: Colleague
    /// Their issues that aren't done, lately changed ones first. Nil until they are known.
    public internal(set) var work: [Hit]?
    public internal(set) var error: String?
    /// The name isn't known yet, but may come.
    public internal(set) var isNaming = false

    /// Without the issue `key`: the most urgent first, those that have no day last. Within these the order stays.
    public func others(than key: String) -> [Hit] {
        let others = (work ?? []).filter { $0.key != key }
        let dated = others.compactMap { hit in hit.due.flatMap(JiraDay.date).map { (day: $0, hit: hit) } }
        let known = Set(dated.map(\.hit.key))
        return dated.enumerated().sorted { ($0.element.day, $0.offset) < ($1.element.day, $1.offset) }.map(\.element.hit) + others.filter { !known.contains($0.key) }
    }
}

extension Issue {
    /// What someone is to this issue.
    public func roles(of id: String) -> [String] {
        [details.assignee?.id == id ? localized("담당자") : nil, details.reporter?.id == id ? localized("보고자") : nil].compactMap(\.self)
    }
}

extension Site {
    /// Their page on the web.
    public func profileURL(_ account: String) -> URL { url.appending(path: "jira/people/\(account)") }

    /// Whom a link of this site is about: Jira's own HTML has one for a mention, and comments that come from Slack have their page on the web.
    public func account(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.host()?.lowercased() == host, (url.port ?? 443) == 443 else { return nil }
        let path = url.path(percentEncoded: false)
        let id = path == "/secure/ViewProfile.jspa"
            ? URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "accountId" }?.value
            // Accounts are long and have a digit; "search" and the like are pages of their own. The same as in `IssuePage.peopleScript`.
            : path.wholeMatch(of: /\/jira\/people\/(?=[^\/]*[0-9])([A-Za-z0-9:_-]{16,128})\/?/).map { String($0.output.1) }
        return id.flatMap { Colleague.isAccount($0) ? $0 : nil }
    }
}
