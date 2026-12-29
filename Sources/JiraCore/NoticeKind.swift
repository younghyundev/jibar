import Foundation

/// What a notification is about, as far as banners are chosen by it.
public enum NoticeKind: String, CaseIterable, Sendable {
    case mention, comment, assignment, change, reaction, other

    /// `type` is Jira's word for it. Jira has none for assignments, so those are told by the message, in Korean or English.
    init(type: String?, isAboutComment: Bool, isDirect: Bool, message: String) {
        switch type {
        case "mentioned": self = .mention
        case "reacted": self = .reaction
        case _ where isAboutComment: self = .comment
        case "updated": self = isDirect && (message.contains("할당") || message.localizedCaseInsensitiveContains("assign")) ? .assignment : .change
        default: self = .other
        }
    }
}

/// Which notifications come as banners. All of them are in the list anyway.
public struct BannerFilter: Equatable, Sendable {
    public var muted: Set<NoticeKind>
    /// Leaves out issues that are only watched, except where I am mentioned.
    public var mutesWatching: Bool

    public init(muted: Set<NoticeKind> = [], mutesWatching: Bool = false) { self.muted = muted; self.mutesWatching = mutesWatching }

    public func wants(_ notice: Notice, me: String?) -> Bool {
        // Of a search result nobody knows the kind; better one too many. So too for a mention while my ID isn't known.
        guard let kind = notice.kind(for: me) else { return true }
        if kind == .comment, me == nil, notice.isNew, !notice.mentioned.isEmpty, wants(.mention, notice) { return true }
        return wants(kind, notice)
    }

    private func wants(_ kind: NoticeKind, _ notice: Notice) -> Bool {
        !muted.contains(kind) && (kind == .mention || !mutesWatching || !notice.isWatching)
    }
}

extension Notice {
    /// An update of which Jira's notification says no more than that.
    var tellsNoChange: Bool { source == .inbox && excerpt == nil && (kind == .change || kind == .assignment) }

    /// A new comment that mentions me may arrive as a plain comment.
    func kind(for me: String?) -> NoticeKind? {
        kind == .comment && isNew && me.map(mentioned.contains) == true ? .mention : kind
    }
}
