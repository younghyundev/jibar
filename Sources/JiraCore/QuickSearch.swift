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

    public init(_ model: AppModel, folder: @escaping () -> URL? = { nil }) { self.model = model; self.folder = folder; recents = model.recents }

    /// What was found, or while nothing is typed the issues of the branches and then the recent ones.
    public var shown: [Hit] {
        guard isEmpty else { return hits }
        let keys = Set(branches.map(\.key))
        return Array((branches.map { Hit(key: $0.key, summary: $0.summary ?? $0.branch.name, type: nil, status: "", statusCategory: nil, updated: nil) }
            + recents.filter { !keys.contains($0.key) }).prefix(Self.limit))
    }
    /// The first of `shown`, while nothing is typed.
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
    public var isWaiting: Bool { !isEmpty && answered != text }
    public var needsLogin: Bool { model.client == nil }

    public func clear() { recents = model.recents; branches = known; isMoved = false; text = ""; hits = []; error = nil; place = start; answered = ""; running = nil; turn += 1; visit += 1 }

    /// What the last look found, if it is still about the same. Issues Jira doesn't know make room for the next.
    private var known: [BranchIssue] {
        guard let account = model.client?.account, found.account == account, found.folder == folder() else { return [] }
        return Array(found.issues.filter { !missing.contains($0.key) && ($0.isLikely || titles[$0.key] != nil) }.prefix(Self.branchLimit)).map(titled)
    }

    private func titled(_ issue: BranchIssue) -> BranchIssue {
        BranchIssue(key: issue.key, branch: issue.branch, summary: titles[issue.key] ?? issue.summary, isLikely: issue.isLikely)
    }

    /// Looks which branches were used last. What was found before stays until then, and when Jira can't be asked.
    public func lookAtBranches() async {
        guard let folder = folder(), let account = model.client?.account else { return }
        looks += 1
        let look = looks
        func isCurrent() -> Bool { look == looks && account == model.client?.account && folder == self.folder() }
        guard let issues = try? await model.branchIssues(in: folder), isCurrent() else { return }
        if found.account != account { titles = [:]; missing = [] }
        found = (folder, account, issues)
        showBranches()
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
            showBranches()
            if !missing.contains(issue.key) { count += 1 }
        }
    }

    /// Once the mark was moved, only titles change: another row must not come under it, nor its own go.
    private func showBranches() {
        if isEmpty, isMoved { branches = branches.map(titled) } else { branches = known; if isEmpty { place = start } }
    }

    /// Asking again while the same search runs waits for that one: a second answer would undo what was marked meanwhile.
    public func search() async {
        guard !isEmpty else { return clear() }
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
