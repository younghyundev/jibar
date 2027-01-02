import Foundation
import Testing
@testable import JiraCore

/// The open issue is read again now and then while someone looks at it.
@MainActor @Suite struct CatchUpTests {
    let transport = FakeTransport()
    let model = AppModel()
    private let issue = "/rest/api/3/issue/AB-1", comments = "/rest/api/3/issue/AB-1/comment"
    private let one = #"{"id":"1","renderedBody":"하나"}"#, two = #"{"id":"2","renderedBody":"둘"}"#

    private func open() async {
        transport.on("/rest/api/3/myself", #"{"accountId":"me"}"#)
        transport.on(issue, issueJSON); answer([one])
        model.isIssueInSight = { true }
        model.connect(client(transport))
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false && !model.isRefreshing })
        model.issueLook = .distantPast
    }

    private func answer(_ items: [String]) { transport.on(comments, #"{"total":\#(items.count),"comments":[\#(items.joined(separator: ","))]}"#) }

    @Test func whatOthersWriteAppears() async {
        await open()
        answer([two, one])
        await model.catchUp()
        #expect(model.open?.comments?.comments.map(\.id).sorted() == ["1", "2"] && model.open?.isLoading == false && model.open?.focus == nil)
        // Not again at once.
        let asked = transport.requests(comments).count
        await model.catchUp()
        #expect(transport.requests(comments).count == asked)
    }

    @Test func notWhileNobodyLooks() async {
        await open()
        model.isIssueInSight = { false }
        let asked = transport.requests(comments).count
        await model.catchUp()
        #expect(transport.requests(comments).count == asked)
    }

    @Test func aFailureIsNotTold() async {
        await open()
        let before = model.open
        transport.on(comments, 500, "{}")
        await model.catchUp()
        #expect(model.open == before)
        // It waits when Jira asks for it.
        model.issueLook = .distantPast
        transport.on(comments, 429, "{}")
        await model.catchUp()
        let asked = transport.requests(comments).count
        model.issueLook = .distantPast
        await model.catchUp()
        #expect(transport.requests(comments).count == asked && model.open == before)
    }

    @Test func notWhileItIsSentFromHere() async {
        await open()
        transport.on("POST " + comments) { _ in Thread.sleep(forTimeInterval: 0.2); return (201, #"{"id":"2"}"#) }
        model.setDraft("둘", for: "AB-1")
        let sending = Task { await model.sendComment(to: "AB-1") }
        #expect(await waitUntil { !transport.requests("POST " + comments).isEmpty })
        let asked = transport.requests(comments).count
        await model.catchUp()
        #expect(transport.requests(comments).count == asked)
        await sending.value
    }

    /// A reading that was given up for a later one ends late. The text still waits for the later one.
    @Test func anEarlierReadingDoesntEndTheWait() async {
        await open()
        let first = #"{"total":1,"comments":[\#(one)]}"#, both = #"{"total":2,"comments":[\#(two),\#(one)]}"#
        transport.on(comments) { _ in Thread.sleep(forTimeInterval: 0.15); return (200, first) }
        model.reloadIssue()
        let asked = transport.requests(comments).count
        #expect(await waitUntil { transport.requests(comments).count > asked - 1 && !transport.requests(comments).isEmpty })
        try? await Task.sleep(for: .milliseconds(30))
        transport.on(comments) { _ in Thread.sleep(forTimeInterval: 0.5); return (200, both) }
        transport.on("POST " + comments, 201, #"{"id":"2"}"#)
        model.setDraft("둘", for: "AB-1")
        await model.sendComment(to: "AB-1")
        #expect(model.open?.comments?.comments.count == 2 && model.draft("AB-1").isEmpty)
    }

    /// It was sent, so it isn't left to be sent again.
    @Test func aSentTextGoesAlsoWhenTheCommentsCantBeRead() async {
        await open()
        transport.on("POST " + comments, 201, #"{"id":"2"}"#); transport.on(comments, 500, "{}")
        model.setDraft("둘", for: "AB-1")
        await model.sendComment(to: "AB-1")
        #expect(model.draft("AB-1").isEmpty && !model.isSending("AB-1") && !model.canSend("AB-1"))
    }

    @Test func whatFailedIsAskedForInFull() async {
        transport.on(comments, 500, "{}")
        transport.on(issue, issueJSON)
        model.isIssueInSight = { true }
        model.connect(client(transport))
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false })
        #expect(model.open?.error != nil && model.open?.comments == nil)
        model.reloadIssue()
        #expect(model.open?.error == nil && model.open?.isLoading == true)
        #expect(await waitUntil { model.open?.isLoading == false })
        #expect(model.open?.error != nil)
        // By itself it asks without a word.
        model.issueLook = .distantPast
        await model.catchUp()
        #expect(model.open?.error != nil && model.open?.isLoading == true)
        #expect(await waitUntil { model.open?.isLoading == false })
        answer([one]); model.issueLook = .distantPast
        await model.catchUp()
        #expect(await waitUntil { model.open?.comments != nil && model.open?.isLoading == false })
        #expect(model.open?.error == nil)
    }

    /// The issues below an epic take a request of their own. They come with the rest, and a sent comment doesn't wait for them.
    @Test func anEpicsIssuesToo() async {
        let search = "/rest/api/3/search/jql", first = #"{"issues":[{"key":"AB-2","fields":{"summary":"하나"}}]}"#, both = #"{"issues":[{"key":"AB-2","fields":{"summary":"하나"}},{"key":"AB-3","fields":{"summary":"둘"}}]}"#
        await open()
        transport.on(issue, #"{"key":"AB-1","fields":{"summary":"요약","issuetype":{"name":"에픽","hierarchyLevel":1}}}"#)
        for method in ["", "POST "] { transport.on(method + search, first) }
        model.reloadIssue()
        #expect(await waitUntil { model.open?.isLoading == false && model.open?.children?.count == 1 })
        for method in ["", "POST "] { transport.on(method + search, both) }
        model.issueLook = .distantPast
        await model.catchUp()
        #expect(model.open?.children?.map(\.key) == ["AB-2", "AB-3"])
        for method in ["", "POST "] { transport.on(method + search) { _ in Thread.sleep(forTimeInterval: 0.6); return (200, both) } }
        transport.on("POST " + comments, 201, #"{"id":"2"}"#); answer([two, one])
        model.setDraft("둘", for: "AB-1")
        await model.sendComment(to: "AB-1")
        #expect(model.open?.comments?.comments.count == 2 && model.open?.isLoading == true && model.draft("AB-1").isEmpty)
    }

    @Test func anAnswerFromBeforeIsPassedOver() async {
        await open()
        let old = #"{"total":1,"comments":[\#(one)]}"#, slow = #"{"total":0,"comments":[]}"#
        transport.on(comments) { _ in Thread.sleep(forTimeInterval: 0.2); return (200, slow) }
        let look = Task { await model.catchUp() }, asked = transport.requests(comments).count
        #expect(await waitUntil { transport.requests(comments).count > asked })
        transport.on(comments, old)
        // Whoever asks for it by hand gets the later answer.
        model.reloadIssue()
        await look.value
        #expect(await waitUntil { model.open?.isLoading == false })
        #expect(model.open?.comments?.comments.map(\.id) == ["1"])
    }

    @Test func theTextLeavesTheFieldAsTheCommentAppears() async {
        await open()
        transport.on("POST " + comments, 201, #"{"id":"2"}"#)
        let later = #"{"total":2,"comments":[\#(two),\#(one)]}"#
        transport.on(comments) { _ in Thread.sleep(forTimeInterval: 0.2); return (200, later) }
        model.setDraft("둘", for: "AB-1")
        let sending = Task { await model.sendComment(to: "AB-1") }
        #expect(await waitUntil { !transport.requests("POST " + comments).isEmpty })
        #expect(model.isSending("AB-1") && model.draft("AB-1") == "둘")
        await sending.value
        #expect(model.draft("AB-1").isEmpty && !model.isSending("AB-1") && model.open?.focus == "2" && model.open?.comments?.comments.count == 2)
        #expect(transport.requests("POST " + comments).count == 1)
    }
}
