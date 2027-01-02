import Foundation

/// One row of the list: an inbox notification, or a recently changed issue when the inbox can't be read.
public struct Notice: Identifiable, Equatable, Sendable {
    public enum Source: Sendable { case inbox, search }
    /// Starts the ID of a search result, which the inbox knows nothing about.
    static let searchPrefix = "search:"

    public let id: String
    public let source: Source
    public let date: Date?
    public var isRead: Bool
    /// What happened, without who did it.
    public let message: String
    public let actor: String?
    public var avatar: URL?
    public let title: String
    public let excerpt: String?
    public let url: URL?
    public let issue: IssueLink?
    /// Nil for a search result.
    public internal(set) var kind: NoticeKind?
    /// About something new, not a change to it.
    var isNew = false
    /// About an issue that is only watched.
    var isWatching = false
    /// The accounts its text mentions.
    var mentioned: Set<String> = []
    /// What an update changed, as far as it was looked up.
    public internal(set) var changes: [Change] = []

    /// Who did what.
    public var sentence: String { [actor, message].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }

    public init(id: String, source: Source, date: Date?, isRead: Bool, message: String, actor: String?, avatar: URL? = nil,
                title: String, excerpt: String?, url: URL?, issue: IssueLink?) {
        self.id = id; self.source = source; self.date = date; self.isRead = isRead; self.message = message
        self.actor = actor; self.avatar = avatar; self.title = title; self.excerpt = excerpt; self.url = url; self.issue = issue
    }
}

public struct Inbox: Equatable, Sendable {
    public let notices: [Notice]
    public let hasMoreUnread: Bool
}

public struct Issue: Equatable, Sendable {
    public let key: String
    public let summary: String
    public let type: String?
    public let status: String
    /// Jira's status category: "new", "indeterminate" or "done".
    public let statusCategory: String?
    public let priority: String?
    public let assignee: String?
    public let reporter: String?
    public let updated: Date?
    public let description: RichText
    public var details = Details()
    /// The number behind the key.
    var id: String?
    /// Whom its description mentions: names by account.
    var mentions: [String: String] = [:]
}

/// Someone who reacted to a comment. With which emoji, Jira doesn't tell an API token.
public struct Reactor: Equatable, Sendable {
    public let name: String
    public var avatar: URL?
}

public struct Comment: Equatable, Sendable, Identifiable {
    public let id: String
    public let author: String
    public var avatar: URL?
    public let created: Date?
    public let edited: Bool
    public let body: RichText
    /// The comment this one replies to.
    public var parentID: String?
    public var authorID: String?
    /// The message on Slack it came from. Jira doesn't know of every one.
    public var origin: URL?
    /// As Jira wrote it, to tell whether the comment has changed since.
    var updated: String?
    /// For changing it here; nil when that would lose something.
    public var draft: Draft?
    /// Its text in one line; nil when it has none.
    public var excerpt: String?
    /// Whom it mentions: names by account.
    var mentions: [String: String] = [:]
}

/// An issue found by typing.
public struct Hit: Equatable, Sendable, Identifiable {
    public var id: String { key }
    public let key: String
    public let summary: String
    public let type: String?
    public let status: String
    public let statusCategory: String?
    public let updated: Date?
    /// The day it is due, as Jira writes it.
    public var due: String?
    public var parent: Parent?

    /// What an issue knows of the one above it.
    public struct Parent: Equatable, Sendable {
        public let key: String
        public let summary: String
        public let status: String
        public let statusCategory: String?
    }
}

/// Who an issue is assigned to, where Jira tells.
public enum Assigned: Equatable, Sendable { case nobody, person(String, avatar: URL? = nil) }

public struct CommentPage: Equatable, Sendable {
    /// Oldest first.
    public let comments: [Comment]
    public let total: Int
    public var olderCount: Int { max(0, total - comments.count) }
}

public enum JiraError: Error, Equatable, LocalizedError {
    case unauthorized
    case forbidden
    case notFound
    case rateLimited(retryAfter: TimeInterval)
    case server(Int)
    case api(String)
    case network(String)
    case badResponse
    /// A write whose answer never came: it may or may not have been saved.
    case unconfirmed
    /// Someone else changed the same thing after it was shown here.
    case changedMeanwhile
    /// Something about a comment, in words of its own.
    case comment(String)
    /// Likewise about a link between issues.
    case link(String)

    public var errorDescription: String? {
        switch self {
        case .unauthorized: localized("로그인할 수 없습니다. API 토큰이 만료됐거나 이메일이 다릅니다.")
        case .forbidden: localized("이 내용을 볼 권한이 없습니다.")
        case .notFound: localized("티켓을 찾을 수 없습니다. 지워졌거나 볼 권한이 없습니다.")
        case .rateLimited: localized("요청이 많아 Jira가 잠시 막았습니다. 조금 뒤에 다시 시도합니다.")
        case .server(let status): localized("Jira 서버 오류입니다. (\(status)) 잠시 뒤 다시 시도하세요.")
        case .api(let message): localized("Jira가 요청을 거절했습니다. \(message)")
        case .network(let message): localized("연결할 수 없습니다. \(message)")
        case .badResponse: localized("Jira 응답을 읽을 수 없습니다. 잠시 뒤 다시 시도하세요.")
        case .changedMeanwhile: localized("그사이 다른 사람이 이 항목을 바꿨습니다. 지금 값을 확인하고 다시 고르세요.")
        case .comment(let message), .link(let message): message
        case .unconfirmed: localized("저장됐는지 확인하지 못했습니다. 새로고침해서 확인한 뒤 다시 시도하세요.")
        }
    }
}

/// Why something could not be read.
public struct Trouble: Equatable, Sendable {
    public let text: String
    /// What to do about it, short enough to stand below "couldn't open the ticket".
    public let advice: String

    init(_ error: Error) {
        text = error.localizedDescription
        advice = switch error as? JiraError {
        case .unauthorized: localized("설정에서 다시 로그인하세요.")
        case .forbidden: localized("볼 권한이 없습니다.")
        case .notFound: localized("지워졌거나 볼 권한이 없습니다.")
        case .rateLimited, .server, .badResponse: localized("잠시 뒤 다시 시도하세요.")
        case .network: localized("인터넷 연결을 확인하세요.")
        default: text
        }
    }

    /// In words that say both.
    init(_ text: String) { self.text = text; advice = text }
}

enum JiraDate {
    /// Jira sends both "…+0900" and "…Z".
    static func parse(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSXX", "yyyy-MM-dd'T'HH:mm:ssXX"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
