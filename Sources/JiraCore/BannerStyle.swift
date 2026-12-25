import Foundation

/// How much a banner tells.
public enum BannerStyle: String, CaseIterable, Sendable {
    /// `short` leaves out what was written, `hidden` everything but that there is something.
    case full, short, hidden

    public struct Text: Equatable, Sendable {
        public let title: String
        public let subtitle: String
        public let body: String
    }

    public func text(for notice: Notice) -> Text {
        guard self != .hidden else { return Text(title: "Jibar", subtitle: "", body: localized("새 알림이 있습니다")) }
        return Text(title: [notice.actor, notice.message].compactMap { $0 }.joined(separator: " "), subtitle: notice.title,
                    body: self == .full ? notice.excerpt ?? "" : "")
    }

    /// Stands in for a notification where there is none yet.
    public static func sample(actor: String?, message: String, title: String, excerpt: String) -> Notice {
        Notice(id: "sample", source: .search, date: nil, isRead: false, message: message, actor: actor, title: title, excerpt: excerpt, url: nil, issue: nil)
    }
}
