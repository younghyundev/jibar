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
