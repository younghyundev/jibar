import Foundation

/// What a card tells about an issue before it is opened.
public struct IssuePreview: Equatable, Sendable {
    let hit: Hit
    /// Nil when nobody is, or when Jira didn't say.
    let assignee: Colleague?
    /// The beginning of its description, in one line.
    let excerpt: String?

    private static let excerptLimit = 300

    init?(_ object: [String: Any]) {
        guard let key = object["key"] as? String, let fields = object["fields"] as? [String: Any], let hit = Details.hit(object) else { return nil }
        let parent = (fields["parent"] as? [String: Any]).flatMap(Details.hit)
        self.hit = Hit(key: key, summary: hit.summary, type: nil, status: hit.status, statusCategory: hit.statusCategory, updated: nil, due: fields["duedate"] as? String,
                       parent: parent.map { Hit.Parent(key: $0.key, summary: $0.summary, status: $0.status, statusCategory: $0.statusCategory) })
        assignee = fields["assignee"].flatMap(Details.person).map(Colleague.init)
        excerpt = fields["description"].flatMap(Self.beginning(of:))
    }

    /// Without the headings, which only name what follows, unless there is nothing else.
    private static func beginning(of document: Any) -> String? {
        let parts = (document as? [String: Any])?["content"] as? [[String: Any]] ?? []
        return (ADF.line(["type": "doc", "content": parts.filter { $0["type"] as? String != "heading" }]) ?? ADF.line(document)).map { String($0.prefix(excerptLimit)) }
    }

    /// For the card's script.
    public func card(site: Site, today: Date = .now) -> [String: Any] {
        let deadline = hit.statusCategory == "done" ? nil : Deadline(start: nil, due: hit.due, today: today)
        return [
            "url": site.issueURL(hit.key).absoluteString, "key": hit.key, "title": hit.summary.isEmpty ? hit.key : hit.summary,
            "above": hit.parent.map { "\($0.key) \($0.summary)" } ?? "", "status": hit.status, "color": IssuePage.color(of: hit.statusCategory),
            "name": assignee?.name ?? localized("담당자 없음"), "isNobody": assignee == nil, "letter": String((assignee?.name ?? "").prefix(1)), "source": assignee?.avatar.flatMap(AvatarURL.onPage) ?? "",
            "due": deadline?.text ?? "", "isLate": deadline.map { $0.daysLeft < 0 } ?? false, "excerpt": excerpt ?? "",
        ]
    }
}
