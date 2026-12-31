import Foundation
import Observation

/// What kind of relation it is, for its icon and color.
public enum LinkSign: String, CaseIterable, Sendable {
    case related, blockedBy, blocks, duplicate, copy, other

    /// By Jira's own words for one end of a link.
    init(words: String) {
        self = switch words.lowercased() {
        case "relates to": .related
        case "is blocked by": .blockedBy
        case "blocks": .blocks
        case "is duplicated by", "duplicates": .duplicate
        case "is cloned by", "clones": .copy
        default: .other
        }
    }
}

/// The issues that stand in one relation to an issue, such as "blocks".
public struct LinkGroup: Equatable, Sendable, Identifiable {
    public var id: String { end.isEmpty ? name : end }
    public let name: String
    public internal(set) var issues: [Hit]
    public var sign = LinkSign.other
    /// Which end of which type it is, as in `Relation.end`. Two types may have the same name here.
    var end = ""
    /// The links to each issue, by its key. Two issues may be linked from both ends.
    var links: [String: [String]] = [:]
}

/// One end of a type of link, as an issue has it: "blocks" or "is blocked by".
public struct Relation: Hashable, Sendable, Identifiable {
    /// The ID of the link type.
    let type: String
    let words: String
    /// Whether the words are the type's outward ones.
    let isOutward: Bool
    /// The type's name, where another has the same words.
    var typeName: String?

    public var id: String { end }
    var end: String { Self.end(type, words) }
    static func end(_ type: String, _ words: String) -> String { "\(type) \(words.lowercased())" }
    public var name: String { typeName.map { "\(Self.name(words)) (\($0))" } ?? Self.name(words) }
    public var sign: LinkSign { LinkSign(words: words) }
    /// Those asked for most stand first.
    public var isCommon: Bool { Self.common.contains(words.lowercased()) }

    static let common = ["relates to", "is blocked by", "blocks"]
    private static let order = common + ["is duplicated by", "duplicates", "is cloned by", "clones", "is caused by", "causes"]

    /// Jira has its own relations in English, whatever the account's language. Those a site made keep their words.
    static func name(_ words: String) -> String {
        switch words.lowercased() {
        case "is blocked by": localized("이 작업을 막는 일")
        case "blocks": localized("이 작업을 기다리는 일")
        case "relates to": localized("관련된 일")
        case "is duplicated by": localized("중복 티켓")
        case "duplicates": localized("중복 원본")
        case "is cloned by": localized("복제본")
        case "clones": localized("복제 원본")
        case "is caused by": localized("원인")
        case "causes": localized("영향")
        default: words
        }
    }

    /// Both ends of every type, or one where they read the same. Those of Jira's planning products belong to what those link themselves.
    static func all(of types: [LinkType]) -> [Relation] {
        var known: Set<String> = []
        let names = Dictionary(types.map { ($0.id, $0.name) }) { first, _ in first }
        let ends = types.filter { type in !["Polaris ", "Discovery - "].contains { type.name.hasPrefix($0) } }
            .flatMap { [Relation(type: $0.id, words: $0.outward, isOutward: true), Relation(type: $0.id, words: $0.inward, isOutward: false)] }
            .filter { !$0.words.isEmpty && known.insert($0.end).inserted }
        func place(_ relation: Relation) -> Int { order.firstIndex(of: relation.words.lowercased()) ?? order.count }
        let times = ends.reduce(into: [String: Int]()) { $0[$1.name, default: 0] += 1 }
        let told = ends.map { end in times[end.name] == 1 ? end : Relation(type: end.type, words: end.words, isOutward: end.isOutward, typeName: names[end.type]) }
        return told.enumerated().sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }.map(\.element)
    }

    /// Jira tells an issue the outward words when the other one is the link's outward issue: "AB-1 blocks AB-2" has AB-1 as the inward one.
    func body(from key: String, to other: String) -> [String: Any] {
        ["type": ["id": type], "inwardIssue": ["key": isOutward ? key : other], "outwardIssue": ["key": isOutward ? other : key]]
    }
}

struct LinkType: Decodable, Equatable, Sendable {
    let id, name, inward, outward: String
}

/// Looks for an issue and links it, in the small window over an issue's links.
@MainActor @Observable
public final class LinkFinder {
    private let model: AppModel
    private let key: String
    /// Whose issue it is about; another login has nothing to do with it.
    private let account: String?
    public var text = "" { didSet { if text != oldValue { changes += 1; place = firstFree } } }
    public private(set) var relations: [Relation] = []
    public var relation: Relation? { didSet { if relation != oldValue { changes += 1 }; place = firstFree } }
    private var hits: [Hit] = []
    /// As they were when the window opened, then with their status.
    private var recents: [Hit]
    /// What `hits` are about.
    private var answered = ""
    /// Of the search or the linking.
    public private(set) var error: String?
    /// Why there are no relations.
    public private(set) var relationError: String?
    public private(set) var isLinking = false
    /// In `shown`; -1 when none of them can be linked.
    public private(set) var place = -1
    /// Counts what was typed or chosen, so that Return is only about what was there then.
    @ObservationIgnored private var changes = 0
    /// Counts the searches, so that only the last one answers.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var running: (text: String, task: Task<Void, Never>)?
    /// Whether the window is still there. Without it nothing new is begun, and what fails is told over the issue.
    @ObservationIgnored public var isSeen = true

    public init(_ model: AppModel, key: String) {
        self.model = model; self.key = key; account = model.client?.account
        recents = model.recents.filter { $0.key != key }.map { model.issue($0.key) ?? $0 }
    }

    public var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }
    public var isWaiting: Bool { !isEmpty && answered != text }
    public var shown: [Hit] { isEmpty ? recents : hits }
    private var firstFree: Int { shown.firstIndex { !isLinked($0) } ?? -1 }

    /// Whether it stands in the chosen relation already.
    public func isLinked(_ hit: Hit) -> Bool {
        guard let relation else { return false }
        return model.links(of: key).contains { $0.id == relation.end && $0.issues.contains { $0.key == hit.key } }
    }

    /// The relations and the recent issues' status, each when the window opens.
    public func start() async {
        async let known: Void = lookAtRecents()
        await loadRelations()
        await known
    }

    public func loadRelations() async {
        relationError = nil
        do {
            relations = try await model.relations()
            if relation == nil { relation = relations.first }
            if relations.isEmpty { relationError = localized("이 사이트에는 고를 수 있는 관계가 없습니다.") }
        } catch is CancellationError {
        } catch { relationError = error.localizedDescription }
    }

    /// They do without it when Jira can't be asked.
    private func lookAtRecents() async {
        guard !recents.isEmpty, let found = try? await model.issues(recents.map(\.key)) else { return }
        let now = Dictionary(found.map { ($0.key, $0) }) { first, _ in first }
        recents = recents.map { now[$0.key] ?? $0 }
    }

    /// Asking again while the same search runs waits for that one.
    public func search() async {
        guard !isEmpty else { hits = []; answered = ""; error = nil; return place = firstFree }
        let text = text
        if let running, running.text == text { return await running.task.value }
        turn += 1
        let turn = turn, task = Task { await look(for: text, turn: turn) }
        running = (text, task)
        await task.value
        if running?.task == task { running = nil }
    }

    private func look(for text: String, turn: Int) async {
        let result: Result<[Hit], Error>
        do { result = .success(try await model.find(text)) } catch { result = .failure(error) }
        // What was typed since is asked for on its own.
        guard text == self.text, turn == self.turn else { return }
        answered = text
        switch result {
        case .success(let found): hits = Array(found.filter { $0.key != key }.prefix(Recents.limit)); error = nil
        case .failure(let failure): hits = []; error = failure.localizedDescription
        }
        place = firstFree
    }

    /// To the next one that can be linked.
    public func move(by step: Int) {
        guard !isWaiting else { return }
        let next = stride(from: place + step, to: step > 0 ? shown.count : -1, by: step).first { !isLinked(shown[$0]) }
        if let next { place = next }
    }

    public func point(at index: Int) { if !isWaiting, shown.indices.contains(index), !isLinked(shown[index]) { place = index } }

    /// Links the marked issue, or the first one found when Return came before the answer. True once it is there.
    public func link() async -> Bool {
        guard !isLinking, let account else { return false }
        if isWaiting {
            let changes = changes
            await search()
            // Closed or changed meanwhile, it isn't what was asked for.
            guard isSeen, changes == self.changes, !isWaiting else { return false }
        }
        guard !isLinking, let relation, shown.indices.contains(place), !isLinked(shown[place]) else { return false }
        isLinking = true; error = nil
        defer { isLinking = false }
        do {
            try await model.link(key, to: shown[place].key, as: relation, account: account)
            return true
        } catch is CancellationError { return false
        } catch {
            if isSeen { self.error = error.localizedDescription } else { model.tell(error.localizedDescription, about: key, account: account) }
            return false
        }
    }
}

/// Removes a line of links, for the window that asks first.
@MainActor @Observable
public final class LinkRemover {
    private let model: AppModel
    /// All links of the line, though it may have fewer by the time this is asked again.
    private let links: [String]
    private let key: String
    private let account: String?
    public let title: String
    /// Only where the issue stands in more than one.
    public let relation: String?
    public private(set) var error: String?
    public private(set) var isRemoving = false
    /// Whether the window is still there.
    @ObservationIgnored public var isSeen = true

    public init(_ model: AppModel, link: String, key: String) {
        self.model = model; self.key = key; account = model.client?.account
        // Kept, as the line goes before the window does.
        let groups = model.links(of: key), group = groups.first { $0.links.values.contains { $0.contains(link) } }
        let issue = group.flatMap { group in group.issues.first { group.links[$0.key]?.contains(link) == true } }
        links = issue.flatMap { group?.links[$0.key] } ?? []
        title = issue.map { $0.summary.isEmpty ? $0.key : $0.summary } ?? ""
        relation = groups.count { $0.issues.contains { $0.key == issue?.key } } > 1 ? group?.name : nil
    }

    /// True once it is gone.
    public func remove() async -> Bool {
        guard !isRemoving, let account else { return false }
        isRemoving = true; error = nil
        defer { isRemoving = false }
        do {
            try await model.unlink(links, of: key, account: account)
            return true
        } catch is CancellationError { return false
        } catch {
            if isSeen { self.error = error.localizedDescription } else { model.tell(error.localizedDescription, about: key, account: account) }
            return false
        }
    }
}
