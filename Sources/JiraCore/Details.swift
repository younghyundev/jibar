import Foundation

/// A person, priority, component or version, as Jira names it and as it wants it back.
public struct Choice: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String

    /// Of a person, where Jira tells them.
    public let avatar: URL?
    public let email: String?
    /// Of a priority, where its place among the others is known.
    public let level: PriorityLevel?

    public init(id: String, name: String, avatar: URL? = nil, email: String? = nil, level: PriorityLevel? = nil) {
        self.id = id; self.name = name; self.avatar = avatar; self.email = email; self.level = level
    }

    /// Lists differ in what they tell about the same one.
    public static func == (one: Choice, other: Choice) -> Bool { one.id == other.id && one.name == other.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(id); hasher.combine(name) }

    /// Tells this person from others of the same name in a list.
    public func note(among others: [Choice]) -> String? {
        others.contains { $0.id != id && $0.name == name } ? email ?? localized("계정 …\(String(id.suffix(4)))") : nil
    }
}

/// How pressing a priority is. A site names its own as it likes, so there may be no telling.
public enum PriorityLevel: String, Sendable, CaseIterable {
    case urgent, highest, high, medium, low, lowest, none

    /// By its name, or by the arrow Jira shows for it when the name is another one, as in other languages.
    init?(name: String, icon: String?) {
        switch name.lowercased() {
        case "no priority", "none": self = .none
        case let name:
            // Jira gives "medium.svg", without "_new", to every priority a site adds: that says nothing.
            let arrow = icon.flatMap { URL(string: $0)?.deletingPathExtension().lastPathComponent }.flatMap { $0.hasSuffix("_new") ? String($0.dropLast(4)) : nil }
            let drawn: [Self] = [.highest, .high, .medium, .low, .lowest]
            guard let level = Self(rawValue: name) ?? drawn.first(where: { $0.rawValue == arrow }) else { return nil }
            self = level
        }
    }
}

/// A step the issue's workflow offers now.
public struct Move: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// The status it leads to.
    public let status: String
    /// Of that status: "new", "indeterminate" or "done".
    public let category: String?
    /// Jira asks for more on the way (a screen with a required field), which this app can't.
    public let needsMore: Bool
}

/// The steps that lead to statuses of one category.
public struct MoveGroup: Equatable, Sendable, Identifiable {
    public var id: String { category ?? "" }
    public let category: String?
    public let moves: [Move]
}

extension [Move] {
    /// From what is to do to what is done, and last those Jira tells no known category of. Within a group as Jira has them.
    public var byCategory: [MoveGroup] {
        let known = ["new", "indeterminate", "done"]
        let groups = known.map { category in MoveGroup(category: category, moves: filter { $0.category == category }) }
        return (groups + [MoveGroup(category: nil, moves: filter { !known.contains($0.category ?? "") })]).filter { !$0.moves.isEmpty }
    }
}

/// What the side panel shows about an issue, and what of it may be changed.
public struct Details: Equatable, Sendable {
    public enum Field: Hashable, Sendable { case title, assignee, reporter, priority, labels, components, versions, start, due }

    public var assignee: Choice?
    public var reporter: Choice?
    public var priority: Choice?
    public var labels: [String] = []
    public var components: [Choice] = []
    public var versions: [Choice] = []
    /// Days as Jira writes them, "2026-12-24".
    public var start: String?
    public var due: String?
    public var sprint: String?
    public var parent: Hit?
    /// The issues right below, unless `hasChildrenElsewhere`.
    public var children: [Hit] = []
    /// An epic doesn't list its issues; they have to be looked for.
    public internal(set) var hasChildrenElsewhere = false
    public var links: [LinkGroup] = []
    /// Whether links can be added and removed here.
    public var canLink = false
    public var created: Date?
    public var creator: Choice?

    public var editable: Set<Field> = []
    public var priorities: [Choice] = []
    public var allComponents: [Choice] = []
    /// The `versions` with what Jira tells about them.
    public var releases: [FixVersion] = []
    /// Those not archived or released.
    public var openVersions: [Choice] = []
    public var needsComponent = false
    public var moves: [Move] = []
    /// The start date is a custom field, so its ID differs between sites.
    var startField: String?
    public var hasStart: Bool { startField != nil }

    public init() {}
}

extension [Hit] {
    /// What is left to do first. The order stays otherwise.
    public var openFirst: [Hit] { filter { $0.statusCategory != "done" } + filter { $0.statusCategory == "done" } }
}

/// One change to an issue. Those to lists add or remove a single item, so what others changed meanwhile stays.
public enum Edit: Equatable, Sendable {
    case move(Move)
    /// `was` is the title that was read before this one was written.
    case title(String, was: String)
    case assignee(Choice?)
    case reporter(Choice)
    case priority(Choice)
    case label(String, isOn: Bool)
    case component(Choice, isOn: Bool)
    case version(Choice, isOn: Bool)
    case start(String?)
    case due(String?)

    /// Whether what this replaces is the same in both. Lists change one item at a time, so there nothing is lost.
    func replacesTheSame(in old: Issue, and new: Issue) -> Bool {
        switch self {
        case .move: old.status == new.status
        case .title(_, let was): new.summary == was
        case .assignee: old.details.assignee?.id == new.details.assignee?.id
        case .reporter: old.details.reporter?.id == new.details.reporter?.id
        case .priority: old.details.priority?.id == new.details.priority?.id
        case .start: old.details.start == new.details.start
        case .due: old.details.due == new.details.due
        case .label, .component, .version: true
        }
    }

    /// The body for Jira. Nil when the site has no such field.
    func body(startField: String?) -> [String: Any]? {
        func set(_ field: String, _ value: Any?) -> [String: Any] { ["fields": [field: value ?? NSNull()]] }
        func toggle(_ field: String, _ value: Any, _ isOn: Bool) -> [String: Any] { ["update": [field: [[isOn ? "add" : "remove": value]]]] }
        return switch self {
        case .move(let move): ["transition": ["id": move.id]]
        case .title(let title, _): set("summary", title)
        case .assignee(let person): set("assignee", person.map { ["accountId": $0.id] })
        case .reporter(let person): set("reporter", ["accountId": person.id])
        case .priority(let priority): set("priority", ["id": priority.id])
        case .label(let label, let isOn): toggle("labels", label, isOn)
        case .component(let item, let isOn): toggle("components", ["id": item.id], isOn)
        case .version(let item, let isOn): toggle("fixVersions", ["id": item.id], isOn)
        case .start(let day): startField.map { set($0, day) }
        case .due(let day): set("duedate", day)
        }
    }
}

extension Details {
    private typealias Object = [String: Any]

    /// From an issue asked for with its fields, `editmeta` and `transitions`. What is missing or odd is left out.
    init(issue: [String: Any]) {
        let fields = issue["fields"] as? Object ?? [:]
        let meta = ((issue["editmeta"] as? Object)?["fields"] as? Object ?? [:]).compactMapValues { $0 as? Object }
        func custom(_ suffix: String) -> [String] {
            meta.filter { (($0.value["schema"] as? Object)?["custom"] as? String)?.hasSuffix(suffix) == true }.keys.sorted()
        }
        func choices(_ value: Any?) -> [Choice] { (value as? [Object] ?? []).compactMap(Self.choice) }
        assignee = Self.person(fields["assignee"])
        reporter = Self.person(fields["reporter"])
        priority = (fields["priority"] as? Object).flatMap(Self.priority)
        labels = fields["labels"] as? [String] ?? []
        components = choices(fields["components"])
        versions = choices(fields["fixVersions"])
        releases = (fields["fixVersions"] as? [Object] ?? []).compactMap(FixVersion.init)
        due = fields["duedate"] as? String
        // With two of that name there is no telling which one is meant.
        let starts = custom(":datepicker").filter { ["시작 날짜", "Start date"].contains(meta[$0]?["name"] as? String) }
        startField = starts.count == 1 ? starts[0] : nil
        start = startField.flatMap { fields[$0] as? String }
        let sprints = custom(":gh-sprint").first.flatMap { fields[$0] as? [Object] } ?? []
        sprint = (sprints.last { $0["state"] as? String != "closed" } ?? sprints.last)?["name"] as? String
        parent = (fields["parent"] as? Object).flatMap(Self.hit)
        children = (fields["subtasks"] as? [Object] ?? []).compactMap(Self.hit)
        hasChildrenElsewhere = ((fields["issuetype"] as? Object)?["hierarchyLevel"] as? Int ?? 0) > 0
        links = Self.links(fields["issuelinks"])
        canLink = (meta["issuelinks"]?["operations"] as? [String])?.contains("add") == true
        created = JiraDate.parse(fields["created"] as? String)
        creator = Self.person(fields["creator"])

        let names: [(Field, String?)] = [(.title, "summary"), (.assignee, "assignee"), (.reporter, "reporter"), (.priority, "priority"), (.labels, "labels"),
                                         (.components, "components"), (.versions, "fixVersions"), (.start, startField), (.due, "duedate")]
        editable = Set(names.filter { field, name in
            let operations = Set(name.flatMap { meta[$0]?["operations"] as? [String] } ?? [])
            // As `Edit.body` asks: lists one item at a time, the others as a whole.
            return operations.isSuperset(of: [.labels, .components, .versions].contains(field) ? ["add", "remove"] : ["set"])
        }.map(\.0))
        priorities = (meta["priority"]?["allowedValues"] as? [Object] ?? []).compactMap(Self.priority)
        allComponents = choices(meta["components"]?["allowedValues"])
        needsComponent = meta["components"]?["required"] as? Bool ?? false
        openVersions = choices((meta["fixVersions"]?["allowedValues"] as? [Object])?.filter {
            $0["released"] as? Bool != true && $0["archived"] as? Bool != true
        })
        moves = (issue["transitions"] as? [Object] ?? []).compactMap { item in
            guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
            let asked = (item["fields"] as? Object ?? [:]).values.compactMap { $0 as? Object }
            let status = item["to"] as? Object
            return Move(id: id, name: name, status: status?["name"] as? String ?? name, category: (status?["statusCategory"] as? Object)?["key"] as? String,
                        needsMore: asked.contains { $0["required"] as? Bool == true && $0["hasDefaultValue"] as? Bool != true })
        }
    }

    private static func choice(_ item: Object) -> Choice? {
        guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
        return Choice(id: id, name: name)
    }

    private static func priority(_ item: Object) -> Choice? {
        choice(item).map { Choice(id: $0.id, name: $0.name, level: PriorityLevel(name: $0.name, icon: item["iconUrl"] as? String)) }
    }

    static func person(_ value: Any?) -> Choice? {
        guard let item = value as? Object, let id = item["accountId"] as? String else { return nil }
        return Choice(id: id, name: item["displayName"] as? String ?? localized("알 수 없는 사용자"),
                      avatar: AvatarURL.make((item["avatarUrls"] as? Object)?["48x48"] as? String), email: item["emailAddress"] as? String)
    }

    /// A link is told once, from one of its ends, and has a word for each.
    private static func links(_ value: Any?) -> [LinkGroup] {
        var typeNames: [String: String] = [:]
        let read = (value as? [Object] ?? []).reduce(into: [LinkGroup]()) { groups, link in
            let type = link["type"] as? Object, isInward = link["inwardIssue"] is Object
            guard let issue = (link[isInward ? "inwardIssue" : "outwardIssue"] as? Object).flatMap(hit) else { return }
            let words = type?[isInward ? "inward" : "outward"] as? String ?? type?["name"] as? String
            let end = Relation.end(type?["id"] as? String ?? "", words ?? ""), place = groups.firstIndex { $0.end == end } ?? groups.count
            if place == groups.count { groups.append(LinkGroup(name: words.map(Relation.name) ?? localized("연결됨"), issues: [], sign: LinkSign(words: words ?? ""), end: end)); typeNames[end] = type?["name"] as? String }
            if !groups[place].issues.contains(where: { $0.key == issue.key }) { groups[place].issues.append(issue) }
            if let id = link["id"] as? String { groups[place].links[issue.key, default: []].append(id) }
        }
        // Two types may have the same words.
        let groups = read.map { group in
            guard let type = typeNames[group.end], read.count(where: { $0.name == group.name }) > 1 else { return group }
            return LinkGroup(name: "\(group.name) (\(type))", issues: group.issues, sign: group.sign, end: group.end, links: group.links)
        }
        // What has to be done before others comes first.
        let first = [LinkSign.blockedBy, .blocks]
        return first.flatMap { sign in groups.filter { $0.sign == sign } } + groups.filter { !first.contains($0.sign) }
    }

    static func hit(_ item: [String: Any]) -> Hit? {
        guard let key = item["key"] as? String else { return nil }
        let fields = item["fields"] as? Object ?? [:], status = fields["status"] as? Object
        return Hit(key: key, summary: fields["summary"] as? String ?? "", type: nil, status: status?["name"] as? String ?? "",
                   statusCategory: (status?["statusCategory"] as? Object)?["key"] as? String, updated: nil)
    }
}

/// A day without a time, as Jira's date fields have it.
public enum JiraDay {
    private static func formatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    public static func date(_ text: String) -> Date? { formatter().date(from: text) }
    public static func text(_ date: Date) -> String { formatter().string(from: date) }

    /// In the calendar Jira's days are in, whatever the Mac is set to.
    public static var style: Date.FormatStyle { Date.FormatStyle(locale: AppLanguage.locale, calendar: MonthPage.calendar) }
    public static func long(_ date: Date) -> String { date.formatted(style.year().month().day()) }
    /// Without the year in this year.
    public static func short(_ date: Date) -> String {
        MonthPage.calendar.isDate(date, equalTo: .now, toGranularity: .year) ? date.formatted(style.month().day()) : long(date)
    }
    static func shortTime(_ date: Date) -> String { short(date) + " " + date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: AppLanguage.locale)) }
}
