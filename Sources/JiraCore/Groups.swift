import Foundation

/// My issues that have one status. In two projects the same name may stand for different categories, and those are two.
public struct StatusGroup: Equatable, Sendable, Identifiable {
    public var id: [String?] { [status, category] }
    public let status: String
    public let category: String?
    public let issues: [Hit]

    /// What is under way first, then what waits, then what is done. Within these the order of `hits` stays.
    public static func groups(_ hits: [Hit]) -> [StatusGroup] {
        let rank = ["indeterminate": 0, "new": 1, "done": 2]
        var groups: [StatusGroup] = []
        for hit in hits where !groups.contains(where: { $0.status == hit.status && $0.category == hit.statusCategory }) {
            groups.append(StatusGroup(status: hit.status, category: hit.statusCategory, issues: hits.filter { $0.status == hit.status && $0.statusCategory == hit.statusCategory }))
        }
        return (0...3).flatMap { place in groups.filter { rank[$0.category ?? "", default: 3] == place } }
    }
}

/// My issues that have one parent.
public struct WorkFamily: Equatable, Sendable, Identifiable {
    /// Not the parent's key alone: that is the ID of its line in the list, which scrolls to it.
    public var id: String { "under \(parent?.key ?? "")" }
    /// Nil for the issues that have none.
    public let parent: Hit.Parent?
    /// What is under way comes first.
    public let groups: [StatusGroup]
    /// In the order they are shown.
    public var issues: [Hit] { groups.flatMap(\.issues) }

    /// The families with something under way first, those without a parent last.
    /// A parent that is mine too is the head of its family instead of one more line.
    public static func families(_ hits: [Hit]) -> [WorkFamily] {
        let mine = Dictionary(hits.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let heads = heads(hits), lines = hits.filter { !heads.contains($0.key) }.inOrderOfStatus
        var order: [String] = [], members: [String: [Hit]] = [:]
        for hit in lines {
            let id = hit.parent?.key ?? ""
            if members[id] == nil { order.append(id) }
            members[id, default: []].append(hit)
        }
        return (order.filter { !$0.isEmpty } + order.filter(\.isEmpty)).map { id in
            // What is known of the issue itself is newer than what its children say about it.
            let own = mine[id].map { Hit.Parent(key: $0.key, summary: $0.summary, status: $0.status, statusCategory: $0.statusCategory) }
            return WorkFamily(parent: own ?? members[id]?[0].parent, groups: StatusGroup.groups(members[id] ?? []))
        }
    }

    /// Those with a line below them. Every other one is a line itself, also a parent whose children are all heads,
    /// so that each issue is there once.
    private static func heads(_ hits: [Hit]) -> Set<String> {
        let children = Dictionary(grouping: hits.filter { $0.parent != nil }) { $0.parent?.key ?? "" }
        var isHead: [String: Bool] = [:]
        func look(_ key: String) -> Bool {
            if let known = isHead[key] { return known }
            isHead[key] = true // Until it is known. Ends a circle, which Jira doesn't allow.
            let answer = children[key]?.contains { !look($0.key) } ?? false
            isHead[key] = answer
            return answer
        }
        return Set(hits.map(\.key).filter(look))
    }
}

private extension [Hit] {
    var inOrderOfStatus: [Hit] {
        let rank = ["indeterminate": 0, "new": 1, "done": 2]
        return (0...3).flatMap { place in filter { rank[$0.statusCategory ?? "", default: 3] == place } }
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
