import Foundation

/// The notification a banner told of. The banner may be older than the list, the login or this run of the app.
public struct Banner: Equatable, Sendable {
    public let notice: Notice.ID
    public let url: URL
    /// Whose notification it is. Nothing is done with it as someone else.
    public let account: String

    public init(notice: Notice.ID, url: URL, account: String) { self.notice = notice; self.url = url; self.account = account }

    var link: IssueLink? { Site(url.host() ?? "")?.issueLink(url) }
}

public enum BannerReply: Equatable, Sendable {
    case sent
    /// Jira took it, but not as an answer to the comment.
    case sentAsNew
    /// Not sent. The text waits in the issue.
    case failed(String)
    /// It may be in Jira. The text waits too.
    case unconfirmed(String)
}

/// What can be done from the banner itself.
public enum BannerActions: String, CaseIterable, Sendable {
    case read, replyAndRead

    /// Nil where they are turned off, the inbox doesn't know the notice, or the banner doesn't say what it is about.
    public init?(for notice: Notice, style: BannerStyle, isOn: Bool) {
        guard isOn, notice.source == .inbox, notice.url != nil, style != .hidden else { return nil }
        // A reaction is to a comment of one's own.
        self = notice.issue?.commentID == nil || notice.kind == .reaction ? .read : .replyAndRead
    }
}

/// An answer written in a banner that isn't in Jira yet.
public struct Unsent: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let text: String
    let commentID: String
    /// Known once Jira was asked about the comment.
    public internal(set) var reply: AppModel.Reply?
    /// Nil while it is on its way.
    public internal(set) var error: String?
    /// It may have been saved all the same.
    public internal(set) var isUnconfirmed = false
}
