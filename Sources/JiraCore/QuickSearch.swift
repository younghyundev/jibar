import Foundation
import Observation

/// The search in a panel of its own, apart from the one in the window.
@MainActor @Observable
public final class QuickSearch {
    public static let limit = Recents.limit
    private let model: AppModel
    public var text = "" {
        // The mark belongs to the list that was there.
        didSet { if isEmpty != oldValue.allSatisfy(\.isWhitespace) { place = start; isMoved = false } }
    }
    public private(set) var hits: [Hit] = []
    public private(set) var error: String?
    public private(set) var place = 0
    /// What `hits` and `error` are about.
    private var answered = ""
    /// Counts the searches, so that only the last one answers.
    @ObservationIgnored private var turn = 0
    /// Counts the times it was cleared, as when the panel opens.
    @ObservationIgnored private var visit = 0
    @ObservationIgnored private var running: (text: String, task: Task<Void, Never>)?

    /// Where the repositories are whose branches are shown.
    private let folder: () -> URL?

    public init(_ model: AppModel, folder: @escaping () -> URL? = { nil }) { self.model = model; self.folder = folder; recents = model.recents; account = model.client?.account; startFolder = folder() }

    /// What was found, or while nothing is typed what is being worked on and then the recent ones.
    public var shown: [Hit] {
        // Another login came while it was open: none of this is about that one.
        guard !isOutdated else { return [] }
        guard isEmpty else { return hits }
        let keys = Set(current.map(\.key))
        return Array((current + recents.filter { !keys.contains($0.key) }).prefix(Self.limit))
    }
    /// The first of `shown`, while nothing is typed: the issues of the branches, or without any my own that are under way.
    public var current: [Hit] {
        branches.isEmpty ? mine : branches.map { Hit(key: $0.key, summary: $0.summary ?? $0.branch.name, type: nil, status: "", statusCategory: nil, updated: nil) }
    }
    private var mine: [Hit] = []
    /// Whose issues these are, and the folder that was looked in.
    private var account: String?
    @ObservationIgnored private var startFolder: URL?
    private var isOutdated: Bool { account != model.client?.account }
    /// What Jira said last, for whom and without a branch in which folder.
    @ObservationIgnored private var underWay: (folder: URL?, account: String?, hits: [Hit]) = (nil, nil, [])
    public private(set) var branches: [BranchIssue] = []
    /// What the last look found, and what it is about.
    @ObservationIgnored private var found: (folder: URL, account: String?, issues: [BranchIssue]) = (URL(filePath: "/"), nil, [])
    /// By key, of the account in `found`.
    @ObservationIgnored private var titles: [String: String] = [:]
    @ObservationIgnored private var missing: Set<String> = []
    /// Counts the looks, so that only the last one answers.
    @ObservationIgnored private var looks = 0
    static let branchLimit = 3
    /// The mark was moved, so it stays on its issue.
    @ObservationIgnored private var isMoved = false
    /// As they were when it was cleared: an issue that loads meanwhile must not move under the mark.
    private var recents: [Hit]
    /// The issue that is open already is seldom the one wanted next.
    private var start: Int { isEmpty && shown.count > 1 && shown[0].key == model.open?.link.key ? 1 : 0 }
    public var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }
    public var isWaiting: Bool { !isEmpty && (answered != text || isOutdated) }
    public var needsLogin: Bool { model.client == nil }

    public func clear() { text = ""; visit += 1; forget() }

    /// What was found goes, but not what was typed.
    private func forget() { hits = []; error = nil; answered = ""; running = nil; turn += 1; startOver() }

    /// The list to start with, as things are now.
    private func startOver() { account = model.client?.account; startFolder = folder(); recents = model.recents; branches = known; mine = knownMine; isMoved = false; place = start }

    /// What the last look found, if it is still about the same. Issues Jira doesn't know make room for the next.
    private var known: [BranchIssue] {
        guard let account = model.client?.account, found.account == account, found.folder == folder() else { return [] }
        return Array(found.issues.filter { !missing.contains($0.key) && ($0.isLikely || titles[$0.key] != nil) }.prefix(Self.branchLimit)).map(titled)
    }

    private var knownMine: [Hit] { underWay.account == model.client?.account && underWay.folder == folder() ? underWay.hits : [] }

    private func titled(_ issue: BranchIssue) -> BranchIssue {
        BranchIssue(key: issue.key, branch: issue.branch, summary: titles[issue.key] ?? issue.summary, isLikely: issue.isLikely)
    }

    /// Looks what is being worked on: by the branches used last, and without any by what Jira says is under way.
    /// What was found before stays until then, and when Jira can't be asked.
    public func lookAtWork() async {
        guard let account = model.client?.account else { return }
        if isOutdated || folder() != startFolder { clear() }
        looks += 1
        let look = looks, folder = folder()
        func isCurrent() -> Bool { look == looks && account == model.client?.account && folder == self.folder() }
        if let folder { await lookAtBranches(in: folder, for: account, while: isCurrent) }
        guard isCurrent() else { return }
        // Not asked for while there are branches, so it would be out of date once they are gone.
        guard known.isEmpty else { return underWay = (nil, nil, []) }
        guard let hits = try? await model.workUnderWay(limit: Self.branchLimit), isCurrent() else { return }
        underWay = (folder, account, hits)
        showCurrent()
    }

    private func lookAtBranches(in folder: URL, for account: String, while isCurrent: () -> Bool) async {
        guard let issues = try? await model.branchIssues(in: folder), isCurrent() else { return }
        if found.account != account { titles = [:]; missing = [] }
        found = (folder, account, issues)
        showCurrent()
        var count = 0
        for issue in issues where count < Self.branchLimit {
            // Also those with a title, which may have been changed.
            let hits = try? await model.find(issue.key)
            guard isCurrent() else { return }
            // Without an answer it stays as it was.
            if let hits {
                titles[issue.key] = hits.first { $0.key == issue.key }?.summary
                if titles[issue.key] == nil { missing.insert(issue.key) } else { missing.remove(issue.key) }
            }
            showCurrent()
            if !missing.contains(issue.key) { count += 1 }
        }
    }

    /// Once the mark was moved, only titles change: another row must not come under it, nor its own go.
    private func showCurrent() {
        if isEmpty, isMoved { branches = branches.map(titled) } else { branches = known; mine = knownMine; if isEmpty { place = start } }
    }

    /// Asking again while the same search runs waits for that one: a second answer would undo what was marked meanwhile.
    public func search() async {
        guard !isEmpty else { return clear() }
        if isOutdated { forget() }
        let text = text
        if let running, running.text == text { return await running.task.value }
        turn += 1
        let turn = turn
        let task = Task { await look(for: text, turn: turn) }
        running = (text, task)
        await task.value
        if running?.task == task { running = nil }
    }

    /// An answer that comes after the text has changed is dropped, also when it has changed back since.
    private func look(for text: String, turn: Int) async {
        let result: Result<[Hit], Error>
        do { result = .success(try await model.find(text)) } catch { result = .failure(error) }
        guard text == self.text, turn == self.turn else { return }
        // Another login came meanwhile, so that one is asked instead.
        guard !isOutdated else { return await search() }
        answered = text; place = 0
        switch result {
        case .success(let found): hits = Array(found.prefix(Self.limit)); error = nil
        case .failure(let failure): hits = []; error = failure.localizedDescription
        }
    }

    public func move(by step: Int) {
        if !isWaiting, !shown.isEmpty { place = min(max(place + step, 0), shown.count - 1); isMoved = true }
    }

    public func choose(_ index: Int) { if !isWaiting, shown.indices.contains(index) { place = index; isMoved = true } }

    /// Return: the issue marked, or the one typed or pasted when the answer isn't here yet or has none.
    public func chosen() async -> IssueLink? {
        if isEmpty { return shown.indices.contains(place) ? IssueLink(key: shown[place].key) : nil }
        let text = text, typed = model.typedLink(text)
        if isWaiting {
            if let typed { return typed }
            let visit = visit
            await search()
            guard text == self.text, visit == self.visit, !isWaiting else { return nil }
        }
        guard hits.indices.contains(place) else { return typed }
        // A pasted link may name a comment too.
        return typed?.key == hits[place].key ? typed : IssueLink(key: hits[place].key)
    }
}
