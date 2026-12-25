import Foundation
import Observation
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

    @Test func anEmptyListMeansNothingBeforeTheFirstAnswer() async {
        // The view has to hear of it, though the list stays as empty as it was.
        await confirmation { heard in
            withObservationTracking { #expect(!model.hasLooked) } onChange: { heard() }
            await start([])
            #expect(await waitUntil { model.hasLooked })
        }
        // Another login starts over.
        model.connect(client(transport))
        #expect(!model.hasLooked)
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

    @Test func asksNothingMoreWhileJiraWantsSilence() async {
        transport.on("/_edge/tenant_info", #"{"cloudId":"cloud"}"#)
        transport.on("JiraAppInbox", 429, "")
        model.connect(client(transport))
        #expect(await waitUntil { model.listError != nil && !model.isRefreshing })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(transport.requests("/rest/api/3/myself").isEmpty)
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

    private func page(_ items: [(String, String)], next: String?) -> String {
        let nodes = items.map { "{\"headNotification\":{\"notificationId\":\"\($0.0)\",\"timestamp\":\"\($0.1)\"}}" }.joined(separator: ",")
        return "{\"data\":{\"notifications\":{\"unread\":{\"pageInfo\":{\"hasNextPage\":\(next != nil),\"endCursor\":\"\(next ?? "end")\"},\"nodes\":[\(nodes)]}}}}"
    }

    @Test func allThatHadArrivedIsMarkedRead() async {
        await start([("a", "unread"), ("b", "read")])
        let many = (0..<60).map { ("m\($0)", "2026-11-01T00:00:00.000Z") }
        // "new" came after the list was read, "later" after the button was pressed, "odd" has no readable date.
        let first = page([("a", "2026-12-24T06:53:41.041Z"), ("new", "2026-12-24T07:00:00.000Z"), ("later", "2999-01-01T00:00:00.000Z"), ("odd", "?")], next: "c1")
        let second = page(many, next: nil)
        transport.on("JiraAppUnread") { request in
            let after = (FakeTransport.body(request)["variables"] as? [String: Any])?["after"] as? String
            return (200, after == "c1" ? second : first)
        }
        transport.on("JiraAppMarkRead", #"{"data":{"notifications":{"markNotificationsByIdsAsRead":"ok"}}}"#)
        await model.markAllRead()
        let marked = transport.requests("JiraAppMarkRead").map { (FakeTransport.body($0)["variables"] as? [String: Any])?["ids"] as? [String] ?? [] }
        #expect(marked.map(\.count) == [50, 12] && Set(marked.joined()) == Set(["a", "new"] + many.map(\.0)))
        #expect(model.unreadCount == 0 && !model.isMarkingAll && !model.canMarkAll && model.listError?.contains("1개는 안 읽음") == true)
    }

    @Test func pagesThatRepeatEndWithAnError() async {
        await start([("a", "unread")])
        transport.on("JiraAppUnread", page([], next: "same"))
        await model.markAllRead()
        #expect(transport.requests("JiraAppUnread").count == 2 && transport.requests("JiraAppMarkRead").isEmpty && model.unreadCount == 1 && model.listError != nil)
    }

    @Test func whatCouldNotBeMarkedStaysUnread() async {
        await start([("a", "unread")])
        transport.on("JiraAppUnread", page([], next: nil))
        transport.on("JiraAppMarkRead", 500, "")
        await model.markAllRead()
        #expect(model.unreadCount == 1 && model.listError?.contains("모두 읽음") == true && model.canMarkAll)
    }

    private func openWithThread() async {
        await start([("a", "read")])
        transport.on("/rest/api/3/issue/AB-1/comment", #"{"total":2,"comments":[{"id":"8","author":{"displayName":"답한 이"},"parentId":7,"renderedBody":"답"},{"id":"7","renderedBody":"글"}]}"#)
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false })
        model.startReply(to: "8")
        model.setDraft("네", for: "AB-1")
    }

    @Test func aReplyGoesToTheThread() async {
        await openWithThread()
        #expect(model.reply("AB-1")?.author == "답한 이")
        transport.on("POST /rest/api/3/issue/AB-1/comment", 201, #"{"id":"9","parentId":7}"#)
        await model.sendComment(to: "AB-1")
        #expect(FakeTransport.body(transport.requests("POST /rest/api/3/issue/AB-1/comment")[0])["parentId"] as? Int == 7)
        #expect(model.reply("AB-1") == nil && model.sendError("AB-1") == nil && model.draft("AB-1").isEmpty)
    }

    @Test func saysWhenJiraDidNotTakeItAsAReply() async {
        await openWithThread()
        transport.on("POST /rest/api/3/issue/AB-1/comment", 201, #"{"id":"9"}"#)
        await model.sendComment(to: "AB-1")
        #expect(model.sendError("AB-1")?.contains("새 댓글") == true && model.draft("AB-1").isEmpty)
    }

    /// What the text view tells while someone types, deletes or picks a name.
    private func replace(_ old: NSRange, with new: String, picking person: Choice? = nil) {
        let text = (model.draft("AB-1") as NSString).replacingCharacters(in: old, with: new)
        model.edited(old, length: (new as NSString).length, in: "AB-1")
        model.setDraft(text, for: "AB-1")
        if let person { model.mention(person, at: old.location, in: "AB-1") }
    }

    private func sentLine() async throws -> [[String: Any]] {
        transport.on("POST /rest/api/3/issue/AB-1/comment", 201, #"{"id":"9"}"#)
        await model.sendComment(to: "AB-1")
        let body = FakeTransport.body(try #require(transport.requests("POST /rest/api/3/issue/AB-1/comment").last))["body"] as? [String: Any]
        return try #require((body?["content"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
    }

    @Test func aMentionIsSentWithTheAccount() async throws {
        await start([("a", "read")])
        replace(NSRange(location: 0, length: 0), with: "@김철 ", picking: Choice(id: "u1", name: "김철"))
        replace(NSRange(location: 4, length: 0), with: "@김철 ", picking: Choice(id: "u2", name: "김철"))
        replace(NSRange(location: 0, length: 0), with: "👍 ")
        replace(NSRange(location: 11, length: 0), with: "@김철수")
        #expect(model.mentionRanges("AB-1") == [NSRange(location: 3, length: 3), NSRange(location: 7, length: 3)])
        let line = try await sentLine()
        #expect(line.compactMap { ($0["attrs"] as? [String: String])?["id"] } == ["u1", "u2"])
        #expect(line.compactMap { $0["text"] as? String } == ["👍 ", " ", " @김철수"])
        #expect(model.mentionRanges("AB-1").isEmpty)
    }

    @Test func aNameTypedAfterThePickedOneWasTakenOutMentionsNobody() async throws {
        await start([("a", "read")])
        replace(NSRange(location: 0, length: 0), with: "@김철 ", picking: Choice(id: "u1", name: "김철"))
        replace(NSRange(location: 0, length: 4), with: "")
        replace(NSRange(location: 0, length: 0), with: "@김철수")
        #expect(try await sentLine().compactMap { $0["type"] as? String } == ["text"])
    }

    @Test func undoBringsMentionsBackUnlessTheTextHadOthers() async {
        await start([("a", "read")])
        let all = NSRange(location: 0, length: 4)
        model.rememberMentions("AB-1")
        replace(NSRange(location: 0, length: 0), with: "@김철 ", picking: Choice(id: "u1", name: "김철")); model.rememberMentions("AB-1")
        replace(all, with: ""); model.rememberMentions("AB-1")
        replace(NSRange(location: 0, length: 0), with: "@김철 "); model.recallMentions("AB-1")
        #expect(model.mentionRanges("AB-1") == [NSRange(location: 0, length: 3)])
        replace(all, with: "@김철 ", picking: Choice(id: "u2", name: "김철")); model.rememberMentions("AB-1")
        model.recallMentions("AB-1")
        #expect(model.mentionRanges("AB-1").isEmpty)
    }

    @Test func aChangedNameMentionsNobody() async throws {
        await start([("a", "read")])
        replace(NSRange(location: 0, length: 0), with: "@김철 ", picking: Choice(id: "u1", name: "김철"))
        replace(NSRange(location: 2, length: 0), with: "이")
        #expect(try await sentLine().compactMap { $0["type"] as? String } == ["text"])
    }

    @Test func whatIsBeingSentCannotBeChanged() async {
        await openWithThread()
        transport.on("POST /rest/api/3/issue/AB-1/comment") { _ in Thread.sleep(forTimeInterval: 0.2); return (201, #"{"id":"9","parentId":7}"#) }
        let sending = Task { await model.sendComment(to: "AB-1") }
        #expect(await waitUntil { model.isSending("AB-1") })
        model.setDraft("다음 글", for: "AB-1"); model.cancelReply("AB-1")
        #expect(model.draft("AB-1") == "네" && model.reply("AB-1") != nil)
        await sending.value
        #expect(model.draft("AB-1").isEmpty && model.reply("AB-1") == nil)
    }

    @Test func peopleWhoSeeTheIssueCanBeMentioned() async throws {
        await start([("a", "read")])
        let twins = #"[{"accountId":"id-aaaa","displayName":"김철","emailAddress":"k@b.c","avatarUrls":{"48x48":"https://secure.gravatar.com/avatar/x"}},{"accountId":"id-bbbb","displayName":"김철"},{"accountId":"id-cccc","displayName":"이하늘"}]"#
        transport.on("/rest/api/3/user/viewissue/search", twins)
        transport.on("/rest/api/3/user/assignable/search", "[]")
        let found = try await model.mentionable("김", in: "AB-1")
        #expect(found.map { $0.note(among: found) } == ["k@b.c", "계정 …bbbb", nil] && found[0].avatar != nil)
        #expect(try await model.mentionable("", in: "AB-1").isEmpty)
    }

    @Test func picturesComeOnlyFromAtlassiansHosts() {
        let url = AvatarURL.make("https://secure.gravatar.com/avatar/x?d=a%2Fb&s=48")
        #expect(url.flatMap(AvatarURL.onPage).flatMap { URL(string: $0) }.flatMap(AvatarURL.real) == url && url != nil)
        for text in ["http://secure.gravatar.com/a", "https://evil.example/a", "https://atl-paas.net.evil.example/a", "https://secure.gravatar.com:8443/a", ""] { #expect(AvatarURL.make(text) == nil) }
        #expect(AvatarURL.mayRedirect(to: URL(string: "https://i1.wp.com/a")!) && !AvatarURL.mayRedirect(to: URL(string: "https://evil.example/a")!) && !AvatarURL.mayRedirect(to: URL(string: "http://i1.wp.com/a")!))
        #expect(AvatarURL.real(URL(string: "jira-avatar://evil.example/a")!) == nil)
    }

    @Test func aNameIsLookedForAfterAnAtSign() {
        func find(_ text: String, _ caret: Int? = nil) -> MentionQuery? { MentionQuery(in: text, caret: caret ?? (text as NSString).length) }
        #expect(find("@")?.name == "" && find("👍 @김철")?.name == "김철" && find("👍 @김철")?.range == NSRange(location: 3, length: 3))
        #expect(find("a@b") == nil && find("@김 철") == nil && find("가 @나 다", 4)?.name == "나" && find("x", 9) == nil)
    }

    @Test func onlyTheAppsOwnLinksAskForAnAction() {
        func action(_ path: String) -> IssuePage.Action? { IssuePage.action(URL(string: IssuePage.actionPrefix + path)!) }
        #expect(action("reply/12") == .reply("12") && action("menu/12") == .menu("12") && action("issue") == .showOnWeb)
        // Asked for in the menu, not by a link.
        #expect(action("delete/1") == nil && action("edit/1") == nil && action("react/1") == nil)
        #expect(action("reply/x") == nil && action("other/1") == nil && action("issue/1") == nil)
        for link in ["jira-app:delete/1", "jira-app:issue", "jira-app:x/delete/1", "https://a.b/reply/1"] { #expect(IssuePage.action(URL(string: link)!) == nil) }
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
