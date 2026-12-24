import Foundation
import Observation

/// The search in a panel of its own, apart from the one in the window.
@MainActor @Observable
public final class QuickSearch {
    public static let limit = 8
    private let model: AppModel
    public var text = ""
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

    public init(_ model: AppModel) { self.model = model }

    public var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }
    public var isWaiting: Bool { !isEmpty && answered != text }
    public var needsLogin: Bool { model.client == nil }

    public func clear() { text = ""; hits = []; error = nil; place = 0; answered = ""; running = nil; turn += 1; visit += 1 }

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
        if !isWaiting, !hits.isEmpty { place = min(max(place + step, 0), hits.count - 1) }
    }

    public func choose(_ index: Int) { if !isWaiting, hits.indices.contains(index) { place = index } }

    /// Return: the issue marked, or the one typed or pasted when the answer isn't here yet or has none.
    public func chosen() async -> IssueLink? {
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
