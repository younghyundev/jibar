import Foundation
import Testing
@testable import JiraCore

@MainActor @Suite struct AppModelTests {
    let transport = FakeTransport()
    let model = AppModel()

    /// Logged in, with the first look at the inbox done.
    private func start(_ items: [(id: String, state: String)]) async {
        transport.on("/_edge/tenant_info", #"{"cloudId":"cloud"}"#)
        transport.on("JiraAppInbox", inbox(items))
        transport.on("/rest/api/3/issue/AB-1", issueJSON)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        model.connect(client(transport))
        #expect(await waitUntil { model.notices.count == items.count })
    }

    @Test func announcesOnlyWhatArrivesLater() async {
        var fresh: [String] = []
        model.onNew = { fresh += $0.map(\.id) }
        await start([("a", "unread")])
        #expect(fresh.isEmpty && model.unreadCount == 1)
        transport.on("JiraAppInbox", inbox([("c", "read"), ("b", "unread"), ("a", "unread")]))
        await model.refresh(); await model.refresh()
        #expect(fresh == ["b"] && model.unreadCount == 2)
    }

    @Test func openingANoticeReadsItAndShowsTheIssue() async {
        await start([("a", "unread")])
        transport.on("JiraAppMarkRead", #"{"data":{"notifications":{"markNotificationsByIdsAsRead":"ok"}}}"#)
        model.select("a")
        #expect(await waitUntil { model.open?.isLoading == false && !transport.requests("JiraAppMarkRead").isEmpty })
        #expect(model.open?.issue?.summary == "요약" && model.open?.focus == "77" && model.unreadCount == 0)
        // The server's list still says unread.
        await model.refresh()
        #expect(model.unreadCount == 0)
    }

    @Test func aFailedMarkIsTakenBack() async {
        await start([("a", "unread")])
        transport.on("JiraAppMarkRead", 500, "")
        await model.markRead("a")
        #expect(model.unreadCount == 1 && model.listError != nil)
    }

    @Test func fallsBackToSearchOnlyAfterRepeatedFailures() async {
        await start([("a", "unread")])
        transport.on("JiraAppInbox", #"{"errors":[{"message":"gone"}]}"#)
        transport.on("/rest/api/3/search/jql", "{\"issues\":[\(issueJSON)]}")
        await model.refresh()
        #expect(!model.usesFallback && model.notices.map(\.id) == ["a"] && model.listError != nil)
        await model.refresh()
        #expect(model.usesFallback && model.notices.first?.source == .search && model.listError == nil)
        transport.on("JiraAppInbox", inbox([("a", "unread")]))
        await model.refresh()
        #expect(!model.usesFallback && model.notices.map(\.id) == ["a"])
    }

    @Test func waitsAsLongAsJiraAsks() async {
        await start([("a", "unread")])
        transport.on("JiraAppInbox", 429, "")
        #expect(await model.refresh() == 300)
        #expect(model.notices.count == 1)
        let asked = transport.requests("JiraAppInbox").count
        let wait = await model.refresh() ?? 0
        #expect(wait > 290 && transport.requests("JiraAppInbox").count == asked)
    }

    @Test func anOldUnreadMovingUpIsNoNews() async {
        var fresh: [String] = []
        model.onNew = { fresh += $0.map(\.id) }
        await start([("a", "unread")])
        transport.on("JiraAppInbox", inbox([("a", "read")], moreUnread: ["z-old"], hasMore: true))
        await model.refresh()
        #expect(fresh.isEmpty && model.unreadText == "1+")
    }

    @Test func aBannerOpensAnIssueThatLeftTheList() async {
        let url = URL(string: "https://example.atlassian.net/browse/AB-9?focusedCommentId=3")!
        model.openBanner("gone", url: url)
        #expect(model.open == nil)
        await start([("a", "read")])
        #expect(model.open?.link == IssueLink(key: "AB-9", commentID: "3"))
        #expect(await waitUntil { !transport.requests("JiraAppMarkRead").isEmpty })
    }

    @Test func followingALinkLeavesTheNotice() async {
        await start([("a", "read")])
        model.select("a")
        model.openIssue(IssueLink(key: "AB-1", commentID: nil))
        #expect(model.selectedID == "a")
        model.openIssue(IssueLink(key: "AB-2", commentID: nil))
        #expect(model.selectedID == nil && model.open?.link.key == "AB-2")
    }

    @Test func readingTheLastVisibleOneBringsMore() async {
        await start([("a", "unread")])
        transport.on("JiraAppInbox", inbox([("a", "unread")], hasMore: true))
        await model.refresh()
        transport.on("JiraAppMarkRead", #"{"data":{"notifications":{"markNotificationsByIdsAsRead":"ok"}}}"#)
        transport.on("JiraAppInbox", inbox([("a", "read")], moreUnread: ["b-old"]))
        await model.markRead("a")
        #expect(model.unreadText == "1" && model.notices.map(\.id) == ["a", "b-old"])
    }

    @Test func anotherAccountStartsEmpty() async {
        await start([("a", "unread")])
        model.setDraft("초안", for: "AB-1")
        model.connect(client(transport))
        #expect(model.draft("AB-1") == "초안")
        model.connect(client(transport, email: "other@b.c"))
        #expect(model.draft("AB-1").isEmpty && model.notices.isEmpty)
        model.connect(client(transport))
        #expect(model.draft("AB-1") == "초안")
    }

    @Test func aRefusedTokenAsksForLogin() async {
        await start([("a", "unread")])
        transport.on("JiraAppInbox", 401, "")
        #expect(await model.refresh() == nil)
        #expect(model.phase == .needsLogin)
    }

    @Test func sendingClearsTheDraftAndFocusesTheComment() async {
        await start([("a", "read")])
        transport.on("POST /rest/api/3/issue/AB-1/comment", 201, #"{"id":"99"}"#)
        model.select("a")
        model.setDraft("  ", for: "AB-1")
        #expect(!model.canSend("AB-1"))
        model.setDraft("확인했습니다", for: "AB-1")
        async let first: Void = model.sendComment(to: "AB-1")
        async let second: Void = model.sendComment(to: "AB-1")
        _ = await (first, second)
        #expect(transport.requests("POST /rest/api/3/issue/AB-1/comment").count == 1)
        #expect(model.draft("AB-1").isEmpty && model.open?.focus == "99")
    }

    @Test func aFailedCommentKeepsTheDraft() async {
        await start([("a", "read")])
        transport.on("POST /rest/api/3/issue/AB-1/comment", 502, "")
        model.setDraft("확인했습니다", for: "AB-1")
        await model.sendComment(to: "AB-1")
        #expect(model.draft("AB-1") == "확인했습니다" && model.sendError("AB-1") == JiraError.unconfirmed.localizedDescription)
        #expect(!model.isSending("AB-1"))
    }
}
