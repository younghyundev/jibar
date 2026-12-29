import Foundation

/// The Jira Cloud site the app talks to. Only atlassian.net hosts are accepted, so a typo in
/// settings can't send the token somewhere else.
public struct Site: Equatable, Sendable {
    public let host: String

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let host = URLComponents(string: withScheme)?.host,
              host.wholeMatch(of: /[a-z0-9][a-z0-9-]*\.atlassian\.net/) != nil else { return nil }
        self.host = host
    }

    /// From the login, where the domain already stands behind the field. A whole address or a link works there too.
    public init?(company text: String) {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.init(name.wholeMatch(of: Self.name) == nil ? name : name + Self.domain)
    }

    public static let domain = ".atlassian.net"
    private static var name: Regex<Substring> { /[a-z0-9][a-z0-9-]*/ }

    /// What tells this site from the others.
    public var company: String { String(host.dropLast(Self.domain.count)) }

    /// Whether what is typed so far can still become a site, so that nothing is called wrong half way.
    public static func canBegin(with text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), schemes = ["https://", "http://"]
        if schemes.contains(where: { $0.hasPrefix(text) }) || Site(company: text) != nil { return true }
        let address = text.dropFirst(schemes.first(where: text.hasPrefix)?.count ?? 0)
        guard let start = address.prefixMatch(of: name) else { return false }
        return domain.hasPrefix(address[start.range.upperBound...])
    }

    /// Whether more than one letter came in at once, however long the text was before.
    public static func isPasted(_ new: String, over old: String) -> Bool {
        let start = zip(old, new).prefix { $0 == $1 }.count
        let end = zip(old.dropFirst(start).reversed(), new.dropFirst(start).reversed()).prefix { $0 == $1 }.count
        return new.count - start - end > 1
    }

    /// Whether the domain is right, so that only the name can be wrong.
    public static func hasDomain(_ text: String) -> Bool { text.lowercased().firstMatch(of: /\.atlassian\.net(?:[\/:?#]|\s*$)/) != nil }

    public var url: URL { URL(string: "https://\(host)/")! }

    public func issueURL(_ key: String) -> URL { url.appending(path: "browse/\(key)") }

    /// The issue (and the comment it points at) behind a link of this site; nil for any other link.
    public func issueLink(_ url: URL) -> IssueLink? {
        guard url.scheme == "https", url.host()?.lowercased() == host,
              let match = url.path().wholeMatch(of: /\/browse\/([A-Z][A-Z0-9_]*-[0-9]+)\/?/) else { return nil }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let comment = query?.first { $0.name == "focusedCommentId" }?.value
        return IssueLink(key: String(match.1), commentID: comment.flatMap { $0.isEmpty ? nil : $0 })
    }
}

public struct IssueLink: Equatable, Sendable {
    public let key: String
    public let commentID: String?

    public init(key: String, commentID: String? = nil) {
        self.key = key
        self.commentID = commentID
    }
}
