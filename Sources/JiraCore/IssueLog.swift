import Foundation

/// What was changed in an issue, the latest first.
public struct IssueLog: Equatable, Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public let id: String
        /// Nil for someone Jira doesn't name.
        public let author: Choice?
        public let date: Date
        /// Empty for the one that made the issue.
        public let changes: [Change]
    }

    public struct Day: Equatable, Sendable, Identifiable {
        public let id: Date
        public var entries: [Entry]
    }

    /// Nil until they are read.
    public internal(set) var entries: [Entry]?
    /// Older ones are left out.
    public internal(set) var isCut = false
    public internal(set) var error: String?

    /// How many are read, of those Jira has.
    public static let limit = 100

    /// By day. The issue's beginning is no change to Jira, so it is told apart from them.
    public func days(createdBy creator: Choice?, at created: Date?, in calendar: Calendar = .current) -> [Day] {
        guard let entries else { return [] }
        let beginning = isCut ? nil : created.map { Entry(id: "created", author: creator, date: $0, changes: []) }
        return (entries + [beginning].compactMap(\.self)).reduce(into: []) { days, entry in
            let day = calendar.startOfDay(for: entry.date)
            if days.last?.id == day { days[days.count - 1].entries.append(entry) } else { days.append(Day(id: day, entries: [entry])) }
        }
    }
}

extension IssueLog {
    init(_ histories: [IssueHistory], isCut: Bool) {
        entries = histories.compactMap { history in
            let changes = history.changes(withOldTitle: true)
            guard !changes.isEmpty, let date = JiraDate.parse(history.created) else { return nil }
            let author = history.author.map { author in
                Choice(id: author.accountId ?? "", name: author.displayName ?? localized("알 수 없는 사용자"), avatar: AvatarURL.make(author.avatarUrls?["48x48"]))
            }
            return Entry(id: history.id, author: author, date: date, changes: changes)
        }
        .sorted { $0.date > $1.date }
        self.isCut = isCut
    }
}
