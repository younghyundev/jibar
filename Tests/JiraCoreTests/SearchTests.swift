import Foundation
import Synchronization
import Testing
@testable import JiraCore

@Suite struct IssueQueryTests {
    @Test func keysNumbersAndWords() {
        let key = IssueQuery(" ab-12 ", projects: ["AB"]), number = IssueQuery("12", projects: ["AB", "CD"])
        #expect(key?.byKey == "key in (\"AB-12\") ORDER BY updated DESC" && key?.byTitle == nil)
        #expect(number?.byKey == "key in (\"AB-12\", \"CD-12\") ORDER BY updated DESC" && number?.byTitle == "summary ~ \"12*\" ORDER BY updated DESC")
        #expect(IssueQuery("등원 인정", projects: ["AB"])?.byTitle == "summary ~ \"등원*\" AND summary ~ \"인정*\" ORDER BY updated DESC")
        #expect(IssueQuery("a\" OR x ~ \\", projects: [])?.byTitle == "summary ~ \"a*\" AND summary ~ \"OR*\" AND summary ~ \"x*\" ORDER BY updated DESC")
        #expect(IssueQuery(" -\"* ", projects: ["AB"]) == nil)
    }
}

@MainActor @Suite struct SearchTests {
    let transport = FakeTransport(), model = AppModel()

    init() async {
        transport.on("/rest/api/3/project/search", #"{"values":[{"key":"AB"}]}"#)
        transport.on("/rest/api/3/issue/AB-1", issueJSON)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        found("CD-9", "AB-1", key: "AB-1")
        model.connect(client(transport))
    }
    private func found(_ keys: String..., key: String? = nil) {
        func reply(_ keys: [String]) -> String {
            "{\"issues\":[\(keys.map { "{\"key\":\"\($0)\",\"fields\":{\"summary\":\"s\"}}" }.joined(separator: ","))]}"
        }
        let byTitle = reply(keys), byKey = reply(key.map { [$0] } ?? [])
        transport.on("/rest/api/3/search/jql") { (200, $0.url!.query()!.contains("jql=key") ? byKey : byTitle) }
    }

    /// Without the list's own requests: with no inbox here, it asks for the recent issues.
    private var typedSearches: Int {
        transport.requests("/rest/api/3/search/jql").count { !$0.url!.query()!.contains("jql=updated") }
    }

    @Test func aNumberGoesToItsIssue() async {
        model.query = "1"
        await model.goToQuery()
        #expect(model.hits?.map(\.key) == ["AB-1", "CD-9"] && model.open?.link.key == "AB-1")
    }

    @Test func aKeyOrLinkGoesStraightThere() async {
        model.query = "ab-1"
        await model.goToQuery()
        #expect(model.open?.link.key == "AB-1")
        model.query = "https://example.atlassian.net/browse/AB-7?focusedCommentId=5"
        await model.goToQuery()
        #expect(model.open?.link == IssueLink(key: "AB-7", commentID: "5") && typedSearches == 0)
    }

    @Test func aLateAnswerIsDropped() async {
        let model = model
        transport.on("/rest/api/3/search/jql") { _ in
            DispatchQueue.main.sync { MainActor.assumeIsolated { model.query = "새 검색" } }
            return (200, #"{"issues":[{"key":"AB-1","fields":{}}]}"#)
        }
        model.query = "옛 검색"
        await model.goToQuery()
        #expect(model.hits == nil && model.open == nil)
    }

    @Test func aClickWhileWaitingWins() async {
        let model = model
        transport.on("/rest/api/3/search/jql") { _ in
            DispatchQueue.main.sync { MainActor.assumeIsolated { model.openIssue(IssueLink(key: "AB-5")) } }
            return (200, #"{"issues":[{"key":"AB-1","fields":{}}]}"#)
        }
        model.query = "가"
        await model.goToQuery()
        #expect(model.open?.link.key == "AB-5" && model.hits?.count == 1)
    }

    @Test func theSameSearchRunsOnce() async {
        transport.on("/rest/api/3/search/jql") { _ in
            Thread.sleep(forTimeInterval: 0.1) // Long enough for the second to come while the first runs.
            return (200, #"{"issues":[{"key":"CD-9","fields":{}}]}"#)
        }
        model.query = "가"
        async let first: Void = model.goToQuery()
        async let second: Void = model.search()
        _ = await (first, second)
        #expect(typedSearches == 1 && model.open?.link.key == "CD-9")
        await model.goToQuery()
        #expect(typedSearches == 1)
    }

    @Test func onlyANumberNeedsTheProjects() async {
        transport.on("/rest/api/3/project/search", 503, "")
        model.query = "가"
        await model.search()
        #expect(model.hits?.count == 2)
        model.query = "1"
        await model.search()
        #expect(model.hits == nil && model.searchError != nil)
    }

    @Test func aPastedLinkListsItsIssue() async {
        model.query = "https://example.atlassian.net/browse/AB-1"
        await model.search()
        #expect(model.hits?.map(\.key) == ["AB-1"])
    }

    @Test func oldHitsAreMarked() async {
        model.query = "가"
        await model.search()
        #expect(!model.isAwaitingHits)
        model.query = "나"
        #expect(model.isAwaitingHits)
    }

    @Test func emptyAndFailedSearches() async {
        model.query = "가"
        await model.search()
        #expect(model.hits?.count == 2)
        transport.on("/rest/api/3/search/jql", 503, "")
        await model.search()
        #expect(model.hits == nil && model.searchError != nil && !model.isAwaitingHits)
        model.query = " "
        await model.search()
        #expect(model.hits == nil && model.searchError == nil)
        transport.on("/rest/api/3/search/jql", 400, #"{"errorMessages":["없음"]}"#)
        model.query = "zz-1"
        await model.search()
        #expect(model.hits == [] && model.searchError == nil)
    }

    @Test func aFailedSearchIsAskedAgain() async {
        transport.on("/rest/api/3/search/jql", 503, "")
        model.query = "가"
        await model.search()
        #expect(model.searchError?.text.contains("503") == true && model.searchError?.advice == "잠시 뒤 다시 시도하세요.")
        transport.on("/rest/api/3/search/jql", 403, "")
        let again = Task { await model.searchAgain() }
        // It shows that it asks: the error is gone before the answer comes.
        #expect(await waitUntil { model.isAwaitingHits || model.searchError?.advice == "볼 권한이 없습니다." })
        await again.value
        #expect(model.searchError?.advice == "볼 권한이 없습니다." && !model.isAwaitingHits)
    }

    @Test func anOlderSearchForTheSameChangesNothing() async {
        let asked = Mutex(0), isFirst = Mutex(true)
        transport.on("/rest/api/3/search/jql") { _ in
            // The first one fails, after the last one has answered.
            asked.withLock { $0 += 1 }
            guard isFirst.withLock({ $0 }) else { return (200, #"{"issues":[]}"#) }
            Thread.sleep(forTimeInterval: 0.3); return (503, "")
        }
        model.query = "가"
        let first = Task { await model.search() }
        #expect(await waitUntil { asked.withLock { $0 } > 0 })
        isFirst.withLock { $0 = false }
        model.query = "나"; await model.search()
        model.query = "가"; await model.search()
        #expect(model.hits == [] && model.searchError == nil)
        await first.value
        #expect(model.hits == [] && model.searchError == nil && !model.isAwaitingHits)
    }

    @Test(arguments: [(JiraError.unauthorized, "설정에서 다시 로그인하세요."), (.notFound, "지워졌거나 볼 권한이 없습니다."), (.rateLimited(retryAfter: 1), "잠시 뒤 다시 시도하세요."),
                      (.badResponse, "잠시 뒤 다시 시도하세요."), (.network("끊김"), "인터넷 연결을 확인하세요."), (.api("안 됨"), "Jira가 요청을 거절했습니다. 안 됨")])
    func eachErrorSaysWhatToDo(error: JiraError, advice: String) {
        #expect(Trouble(error).advice == advice && Trouble(error).text == error.localizedDescription)
    }

    @Test func thePanelSearchesOnItsOwn() async {
        let quick = QuickSearch(model)
        quick.text = "가"
        #expect(quick.isWaiting && !quick.needsLogin)
        quick.move(by: 1)
        await quick.search()
        #expect(!quick.isWaiting && quick.hits.count == 2 && quick.place == 0 && model.query.isEmpty && model.hits == nil)
        quick.move(by: 5)
        #expect(quick.place == 1)
        let marked = quick.hits[1].key
        #expect(await quick.chosen()?.key == marked)
        quick.move(by: -5); quick.choose(7)
        #expect(quick.place == 0)
        quick.clear()
        #expect(quick.isEmpty && quick.hits.isEmpty && !quick.isWaiting)
        #expect(await quick.chosen() == nil)
    }

    @Test func returnDoesNotWaitForWhatIsTypedInFull() async {
        let quick = QuickSearch(model)
        quick.text = "xy-3"
        #expect(await quick.chosen()?.key == "XY-3" && quick.hits.isEmpty)
        quick.text = "가"
        #expect(await quick.chosen()?.key == quick.hits.first?.key && !quick.hits.isEmpty)
    }

    @Test func returnWhileSearchingAsksOnce() async {
        let quick = QuickSearch(model)
        quick.text = "가"
        async let typed: Void = quick.search()
        async let link = quick.chosen()
        _ = await (typed, link)
        #expect(typedSearches == 1)
    }

    @Test func anotherLoginIsAskedAnew() async {
        let quick = QuickSearch(model)
        quick.text = "가"
        await quick.search()
        quick.choose(1)
        #expect(quick.shown.count == 2)
        transport.on("/rest/api/3/search/jql", #"{"issues":[{"key":"XY-9","fields":{"summary":"다른 계정"}}]}"#)
        model.connect(client(transport, email: "x@y.z"))
        #expect(quick.shown.isEmpty && quick.isWaiting && quick.text == "가")
        #expect(await quick.chosen()?.key == "XY-9" && quick.shown.map(\.key) == ["XY-9"])
        // The login changes while Jira is asked: neither that answer nor its failure is shown.
        let model = model, transport = transport, asked = Asked()
        transport.on("/rest/api/3/search/jql") { request in
            guard asked.next() == 1 else { return (200, #"{"issues":[{"key":"XY-8","fields":{"summary":"새 계정"}}]}"#) }
            DispatchQueue.main.sync { MainActor.assumeIsolated { model.connect(client(transport, email: "n@e.w")) } }
            return (503, "")
        }
        quick.text = "나"
        await quick.search()
        #expect(quick.shown.map(\.key) == ["XY-8"] && quick.error == nil && !quick.isWaiting)
    }

    @Test func aLateAnswerToTheSameWordsChangesNothing() async {
        let quick = QuickSearch(model), gate = DispatchSemaphore(value: 0), asked = Asked()
        transport.on("/rest/api/3/search/jql") {
            // Not the list's own request, which may come first.
            guard !$0.url!.query()!.contains("jql=updated") else { return (200, #"{"issues":[]}"#) }
            // Only the first request waits.
            if asked.next() == 1 { gate.wait(); return (200, #"{"issues":[{"key":"OLD-1","fields":{"summary":"s"}}]}"#) }
            return (200, #"{"issues":[{"key":"NEW-1","fields":{"summary":"s"}},{"key":"NEW-2","fields":{"summary":"s"}}]}"#)
        }
        quick.text = "가"
        let returned = Task { await quick.chosen() }
        while asked.count == 0 { try? await Task.sleep(for: .milliseconds(2)) }
        // Closed and opened again, with the same words.
        quick.clear(); quick.text = "가"
        await quick.search()
        quick.move(by: 1)
        gate.signal()
        #expect(await returned.value == nil)
        #expect(quick.hits.map(\.key) == ["NEW-1", "NEW-2"] && quick.place == 1)
    }

    @Test func aPastedCommentLinkIsKept() async {
        let quick = QuickSearch(model)
        quick.text = "https://example.atlassian.net/browse/AB-1?focusedCommentId=5"
        await quick.search()
        quick.choose(quick.hits.firstIndex { $0.key == "AB-1" } ?? 0)
        #expect(await quick.chosen() == IssueLink(key: "AB-1", commentID: "5"))
    }

    @Test func thePanelTellsWhatWentWrong() async {
        transport.on("/rest/api/3/search/jql", 500, "")
        let quick = QuickSearch(model)
        quick.text = "가"
        await quick.search()
        #expect(quick.error != nil && quick.hits.isEmpty && !quick.isWaiting)
        #expect(QuickSearch(AppModel()).needsLogin)
    }
}

private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func next() -> Int { lock.withLock { value += 1; return value } }
}
