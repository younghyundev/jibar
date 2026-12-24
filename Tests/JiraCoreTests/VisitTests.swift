import Foundation
import Testing
@testable import JiraCore

@MainActor @Suite struct VisitTests {
    let transport = FakeTransport()
    let model = AppModel()

    init() {
        for key in ["AB-1", "AB-2", "AB-3"] { serve(key) }
        model.connect(client(transport))
    }

    private func serve(_ key: String) {
        transport.on("/rest/api/3/issue/\(key)", issueJSON.replacingOccurrences(of: "AB-1", with: key).replacingOccurrences(of: "요약", with: "제목 \(key)"))
        transport.on("/rest/api/3/issue/\(key)/comment", commentsJSON)
    }

    private func open(_ key: String, in model: AppModel) async {
        model.openIssue(IssueLink(key: key))
        #expect(await waitUntil { model.open?.isLoading == false })
    }

    @Test func goesBackAndForward() async {
        #expect(!model.canGoBack && !model.canGoForward)
        await open("AB-1", in: model); await open("AB-2", in: model); await open("AB-3", in: model)
        model.goBack(); model.goBack()
        #expect(model.open?.link.key == "AB-1" && !model.canGoBack && model.canGoForward)
        model.goBack()
        #expect(model.open?.link.key == "AB-1")
        model.goForward()
        #expect(model.open?.link.key == "AB-2" && model.canGoBack && model.canGoForward)
        // Another way from here ends the one forward.
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(!model.canGoForward)
        model.goBack()
        #expect(model.open?.link.key == "AB-2")
    }

    @Test func anotherCommentOfTheSameIssueIsNoStep() {
        model.openIssue(IssueLink(key: "AB-1"))
        model.openIssue(IssueLink(key: "AB-1", commentID: "2"))
        #expect(!model.canGoBack && model.open?.focus == "2")
        model.openIssue(IssueLink(key: "AB-2")); model.goBack()
        #expect(model.open?.link == IssueLink(key: "AB-1", commentID: "2"))
    }

    @Test func aNoticeWithoutAnIssueDoesNotLoseTheWayBack() async {
        transport.on("/_edge/tenant_info", #"{"cloudId":"cloud"}"#)
        transport.on("JiraAppInbox", inbox([("a", "read")]).replacingOccurrences(of: "/browse/AB-1?focusedCommentId=77", with: "/wiki/x"))
        await model.refresh()
        model.openIssue(IssueLink(key: "AB-1")); model.select("a")
        #expect(model.open == nil && model.canGoBack)
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(!model.canGoBack)
        model.select("a"); model.goBack()
        #expect(model.open?.link.key == "AB-1" && !model.canGoForward)
    }

    @Test func anotherLoginForgetsTheWay() {
        model.openIssue(IssueLink(key: "AB-1")); model.openIssue(IssueLink(key: "AB-2")); model.goBack()
        model.connect(client(transport, email: "x@y.z"))
        #expect(!model.canGoBack && !model.canGoForward && model.recents.isEmpty)
    }

    @Test func recentIssuesAreKeptForTheirAccount() async throws {
        let name = "VisitTests-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = AppModel(defaults: defaults)
        first.connect(client(transport))
        for key in ["AB-1", "AB-2", "AB-1"] { await open(key, in: first) }
        // One that can't be read isn't kept.
        await open("NO-1", in: first)
        #expect(first.recents.map(\.key) == ["AB-1", "AB-2"] && first.recents.first?.summary == "제목 AB-1")
        let next = AppModel(defaults: defaults)
        #expect(next.recents.isEmpty)
        next.connect(client(transport))
        #expect(next.recents == first.recents)
        next.connect(client(transport, email: "x@y.z"))
        #expect(next.recents.isEmpty)
        // Another account's don't take their place.
        await open("AB-3", in: next)
        next.connect(client(transport))
        #expect(next.recents == first.recents)
    }

    @Test func recentIssuesHaveALimit() {
        var recents = Recents(account: "a", defaults: nil)
        for number in 1...20 { recents.add("AB-\(number)", "s") }
        #expect(recents.issues.count == Recents.limit && recents.issues.first?.key == "AB-20")
    }

    @Test func anIssueThatLoadsDoesNotMoveUnderTheMark() async {
        await open("AB-1", in: model)
        model.openIssue(IssueLink(key: "AB-2"))
        let quick = QuickSearch(model)
        #expect(quick.shown.map(\.key) == ["AB-1"])
        #expect(await waitUntil { model.recents.count == 2 })
        #expect(await quick.chosen()?.key == "AB-1")
    }

    @Test func thePanelStartsWithTheIssueBefore() async {
        let quick = QuickSearch(model)
        #expect(await quick.chosen() == nil)
        await open("AB-1", in: model); await open("AB-2", in: model)
        quick.clear()
        #expect(quick.shown.map(\.key) == ["AB-2", "AB-1"] && quick.place == 1)
        #expect(await quick.chosen()?.key == "AB-1")
        quick.move(by: -1)
        #expect(await quick.chosen()?.key == "AB-2")
        // Typing leaves the recent ones, and clearing brings them back.
        quick.text = "가"
        #expect(quick.shown.isEmpty && quick.place == 0)
        quick.text = ""
        #expect(quick.shown.count == 2 && quick.place == 1)
    }
}
