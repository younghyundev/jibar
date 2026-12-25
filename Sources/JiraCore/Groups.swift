import Foundation

/// My issues that have one status.
public struct StatusGroup: Equatable, Sendable, Identifiable {
    public var id: String { status }
    public let status: String
    public let category: String?
    public let issues: [Hit]

    /// What is under way first, then what waits, then what is done. Within these the order of `hits` stays.
    public static func groups(_ hits: [Hit]) -> [StatusGroup] {
        let rank = ["indeterminate": 0, "new": 1, "done": 2]
        var order: [String] = []
        for hit in hits where !order.contains(hit.status) { order.append(hit.status) }
        let groups = order.map { status in
            let issues = hits.filter { $0.status == status }
            return StatusGroup(status: status, category: issues[0].statusCategory, issues: issues)
        }
        return (0...3).flatMap { place in groups.filter { rank[$0.category ?? "", default: 3] == place } }
    }
}

/// What the inbox has about one issue, in its order.
public struct NoticeGroup: Equatable, Sendable, Identifiable {
    /// The issue's key, or for a notice about none its own ID.
    public let id: String
    public let key: String?
    public let notices: [Notice]
    public var title: String { notices[0].title }

    /// The issue heard of last comes first.
    public static func groups(_ notices: [Notice]) -> [NoticeGroup] {
        var order: [String] = [], members: [String: [Notice]] = [:]
        for notice in notices {
            let id = notice.issue?.key ?? notice.id
            if members[id] == nil { order.append(id) }
            members[id, default: []].append(notice)
        }
        return order.compactMap { id in members[id].map { NoticeGroup(id: id, key: $0[0].issue?.key, notices: $0) } }
    }
}

extension Array where Element: Equatable {
    /// What an arrow key goes to: the next one, or the first or last of all while none is chosen.
    public func step(from current: Element?, by step: Int) -> Element? {
        guard let place = current.flatMap(firstIndex) else { return step > 0 ? first : last }
        return indices.contains(place + step) ? self[place + step] : nil
    }
}

/// A comment and the replies to it, oldest first.
struct CommentThread: Equatable {
    /// Nil when it is older than the comments that were loaded.
    let first: Comment?
    var replies: [Comment]

    /// The comment the thread starts with; a reply to a reply belongs to the same one.
    static func root(of comment: Comment, in comments: [Comment]) -> String {
        root(of: comment, Dictionary(comments.map { ($0.id, $0.parentID) }, uniquingKeysWith: { first, _ in first }))
    }

    private static func root(of comment: Comment, _ parents: [String: String?]) -> String {
        var id = comment.id, seen: Set<String> = []
        while seen.insert(id).inserted, let parent = parents[id] ?? nil { id = parent }
        return id
    }

    static func threads(_ comments: [Comment]) -> [CommentThread] {
        let parents = Dictionary(comments.map { ($0.id, $0.parentID) }, uniquingKeysWith: { first, _ in first })
        var threads: [CommentThread] = [], places: [String: Int] = [:]
        for comment in comments where comment.parentID == nil {
            places[comment.id] = threads.count
            threads.append(CommentThread(first: comment, replies: []))
        }
        var older: [CommentThread] = []
        var olderPlaces: [String: Int] = [:]
        for comment in comments where comment.parentID != nil {
            let id = root(of: comment, parents)
            if let place = places[id] {
                threads[place].replies.append(comment)
            } else if let place = olderPlaces[id] {
                older[place].replies.append(comment)
            } else {
                olderPlaces[id] = older.count
                older.append(CommentThread(first: nil, replies: [comment]))
            }
        }
        // Their first comments are older than all that is here.
        return older + threads
    }
}
