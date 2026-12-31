import Foundation

/// One field of an issue that somebody changed.
public struct Change: Equatable, Sendable {
    public let field: String
    /// Nil where there was, or is, none. Both are nil for a long text, of which only that it changed is told.
    public let old: String?
    public let new: String?

    public init(field: String, old: String?, new: String?) { self.field = field; self.old = old; self.new = new }

    /// How many are told of one notification.
    public static let limit = 3

    /// What became of the field, or nil when there is nothing to show of it.
    public var value: (old: String?, new: String)? {
        old == nil && new == nil ? nil : (old, new ?? localized("없음"))
    }

    /// In one line, for a banner.
    public var line: String {
        guard let value else { return localized("\(field) 수정") }
        return ([field, value.old].compactMap { $0 } + (value.old == nil ? [] : ["→"]) + [value.new]).joined(separator: " ")
    }

    static func text(_ changes: [Change]) -> String {
        let more = changes.count - limit
        return (changes.prefix(limit).map(\.line) + (more > 0 ? [localized("외 \(more)개")] : [])).joined(separator: "\n")
    }
}

/// What somebody changed in an issue at one time, as Jira's history has it.
struct IssueHistory: Decodable, Equatable {
    struct Author: Decodable, Equatable {
        let displayName: String?
        var accountId: String?
        var avatarUrls: [String: String]?
    }
    struct Item: Decodable, Equatable {
        let field: String
        let fieldId: String?
        /// IDs, or days for a date.
        let from: String?
        let to: String?
        let fromString: String?
        let toString: String?
    }
    let id: String
    let author: Author?
    let created: String
    let items: [Item]

    /// A notification comes within a second of its change, by the clocks of two servers.
    private static let reach = -1.0...2.0

    /// Which of these each notification about one issue is about. Those the history doesn't have are left out.
    /// People change one thing right after another, so each change belongs to one notification only, and in the same order.
    static func matches(for notices: [Notice], in histories: [IssueHistory]) -> [Notice.ID: IssueHistory] {
        // One with nothing to tell, a card's new place in the board, would hide the change made with it.
        let dated = histories.compactMap { history in history.changes.isEmpty ? nil : JiraDate.parse(history.created).map { (date: $0, history: history) } }
        return Dictionary(grouping: notices.filter { $0.date != nil && $0.actor != nil }, by: \.actor).reduce(into: [:]) { found, actor in
            let notices = actor.value.sorted { $0.date! < $1.date! }
            let theirs = dated.filter { $0.history.author?.displayName == actor.key }.sorted { $0.date < $1.date }
            for (notice, history) in pairs(notices.map { $0.date! }, theirs.map(\.date)) { found[notices[notice].id] = theirs[history].history }
        }
    }

    /// Pairs as many of both as belong together without crossing, and of the ways to do so the one with the smallest gaps.
    private static func pairs(_ notices: [Date], _ changes: [Date]) -> [(notice: Int, change: Int)] {
        enum Step { case end, skipNotice, skipChange, pair }
        typealias Way = (count: Int, gap: TimeInterval, step: Step)
        func better(_ a: Way, _ b: Way) -> Way { a.count != b.count ? (a.count > b.count ? a : b) : (a.gap <= b.gap ? a : b) }
        var best = [[Way]](repeating: [Way](repeating: (0, 0, .end), count: changes.count + 1), count: notices.count + 1)
        for n in notices.indices.reversed() {
            for c in changes.indices.reversed() {
                let later = best[n + 1][c], other = best[n][c + 1], gap = notices[n].timeIntervalSince(changes[c])
                best[n][c] = better((later.count, later.gap, .skipNotice), (other.count, other.gap, .skipChange))
                guard reach.contains(gap) else { continue }
                let rest = best[n + 1][c + 1]
                best[n][c] = better((rest.count + 1, rest.gap + abs(gap), .pair), best[n][c])
            }
        }
        var found: [(Int, Int)] = [], n = 0, c = 0
        while n < notices.count, c < changes.count {
            switch best[n][c].step {
            case .pair: found.append((n, c)); n += 1; c += 1
            case .skipNotice: n += 1
            case .skipChange, .end: c += 1
            }
        }
        return found
    }

    var changes: [Change] { changes(withOldTitle: false) }

    /// Of a title the new one is enough in a notification: two would fill the card.
    func changes(withOldTitle: Bool) -> [Change] {
        var order: [String] = [], members: [String: [Item]] = [:]
        for item in items where !item.isNoise {
            let id = item.fieldId ?? item.field
            if members[id] == nil { order.append(id) }
            members[id, default: []].append(item)
        }
        // Jira resolves an issue by itself when its status changes.
        if order.contains("status") { order.removeAll { $0 == "resolution" } }
        return order.compactMap { id in members[id].map { Self.change($0, withOldTitle: withOldTitle) } }
    }

    /// Of a field with several values each one that came or went is an item of its own.
    private static func change(_ items: [Item], withOldTitle: Bool) -> Change {
        let name = items[0].name
        guard !items.contains(where: \.isText) else { return Change(field: name, old: nil, new: nil) }
        func joined(_ values: [String?]) -> String? {
            let values = values.compactMap { $0 }
            return values.isEmpty ? nil : values.joined(separator: ", ")
        }
        let old = joined(items.map(\.old)), new = joined(items.map(\.new))
        // Others of its values may still be there.
        if new == nil, let old, items[0].hasSeveralValues { return Change(field: name, old: nil, new: localized("\(old) 삭제")) }
        return Change(field: name, old: !withOldTitle && items[0].fieldId == "summary" && new != nil ? nil : old, new: new)
    }
}

private extension IssueHistory.Item {
    static let textLimit = 120

    /// The place in a board's order.
    var isNoise: Bool { field == "Rank" }

    var isText: Bool {
        if ["description", "environment", "comment"].contains(fieldId ?? field) { return true }
        guard fieldId != "summary", field != "Sprint" else { return false }
        return [fromString, toString].contains { $0.map { $0.contains("\n") || $0.count > Self.textLimit } ?? false }
    }

    /// Each comes and goes in an item of its own.
    var hasSeveralValues: Bool { ["fixVersions", "versions", "components", "attachment", "subtask", "Link"].contains(fieldId ?? field) || isOfTheSite }

    /// Whether it holds one value or several isn't said.
    private var isOfTheSite: Bool { fieldId?.hasPrefix("customfield_") == true && field != "Sprint" }

    var old: String? { field == "Sprint" ? sprints.old : value(from, fromString) }
    var new: String? { field == "Sprint" ? sprints.new : value(to, toString) }

    /// An issue keeps the sprints it has been in. The last one is where it is, unless it was only taken out of another.
    private var sprints: (old: String?, new: String?) {
        func list(_ text: String?) -> [String] { (text ?? "").components(separatedBy: ", ").filter { !$0.isEmpty } }
        let before = list(fromString), after = list(toString)
        if let new = after.last(where: { !before.contains($0) }) { return (before.last, new) }
        return (before.last { !after.contains($0) }, nil)
    }

    private func value(_ id: String?, _ text: String?) -> String? {
        // The text is a sentence in English, the ID the other issue's key.
        if field == "Link" { return id.flatMap { $0.isEmpty ? nil : $0 } }
        if let id, let day = JiraDay.date(id) { return JiraDay.short(day) }
        if let time = JiraDate.parse(id) { return JiraDay.shortTime(time) }
        return text.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Jira names its own fields in English here. A field a site made has the name it was given.
    var name: String {
        switch fieldId ?? field {
        case "status": localized("상태")
        case "description": localized("본문")
        case "summary": localized("제목")
        case "assignee": localized("담당자")
        case "reporter": localized("보고자")
        case "duedate": localized("기한")
        case "fixVersions": localized("수정 버전")
        case "versions": localized("영향받는 버전")
        case "components": localized("컴포넌트")
        case "labels": localized("레이블")
        case "priority": localized("우선순위")
        case "issuetype": localized("유형")
        case "resolution": localized("해결 결과")
        case "attachment": localized("첨부 파일")
        case "comment": localized("댓글")
        case "subtask": localized("하위 항목")
        case "parent", "IssueParentAssociation": localized("상위 항목")
        case "Link": localized("연결된 이슈")
        case _ where field == "Sprint": localized("스프린트")
        case _ where field == "Start date": localized("시작 날짜")
        default: field
        }
    }
}
