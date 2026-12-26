import Foundation
import Testing
@testable import JiraCore

@MainActor @Suite struct BannerReplyTests {
    let transport = FakeTransport()
    let model = AppModel()
    nonisolated static let post = "POST /rest/api/3/issue/AB-1/comment", comment = "/rest/api/3/issue/AB-1/comment/77"

    init() {
        transport.on("/_edge/tenant_info", #"{"cloudId":"cloud"}"#)
        transport.on("JiraAppInbox", inbox([("a", "unread")]))
        transport.on("JiraAppMarkRead", #"{"data":{"notifications":{"markNotificationsByIdsAsRead":"ok"}}}"#)
        transport.on("/rest/api/3/issue/AB-1", issueJSON)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        transport.on(Self.comment, #"{"id":"77","parentId":70,"author":{"accountId":"u2","displayName":"박가람"}}"#)
        transport.on(Self.post, 201, #"{"id":"90","parentId":70}"#)
    }

    private func banner(email: String = "a@b.c") -> Banner {
        Banner(notice: "a", url: URL(string: "https://example.atlassian.net/browse/AB-1?focusedCommentId=77")!, account: client(transport, email: email).account)
    }
    private func logIn(email: String = "a@b.c") async {
        model.connect(client(transport, email: email))
        #expect(await waitUntil { model.hasLooked })
    }
    private func openIssue() async {
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.comments != nil && model.open?.isLoading == false })
    }

    @Test func answersInTheThreadAndMarksRead() async throws {
        await logIn()
        #expect(await model.reply("네, 볼게요", to: banner()) == .sent)
        let body = FakeTransport.body(try #require(transport.requests(Self.post).first))
        // A reply's own thread, not the reply: Jira has no replies to replies.
        #expect(body["parentId"] as? Int == 70)
        #expect(await waitUntil { model.unreadCount == 0 && !transport.requests("JiraAppMarkRead").isEmpty })
        #expect(!model.hasDrafts && model.open == nil)
    }

    @Test func waitsForTheLogin() async {
        async let answer = model.reply("답", to: banner())
        async let read: Void = model.markRead(banner())
        #expect(await waitUntil { model.hasDrafts })
        #expect(transport.requests(Self.post).isEmpty)
        await logIn()
        #expect(await answer == .sent)
        await read
        #expect(await waitUntil { !transport.requests("JiraAppMarkRead").isEmpty })
    }

    @Test func doesNotWaitForeverWithoutALogin() async {
        async let answer = model.reply("답", to: banner())
        async let read: Void = model.markRead(banner())
        #expect(await waitUntil { model.hasDrafts })
        model.requireLogin()
        guard case .failed = await answer else { Issue.record("sent"); return }
        await read
        #expect(transport.requests(Self.post).isEmpty)
    }

    @Test func answersTheStartOfAThread() async throws {
        transport.on(Self.comment, #"{"id":"77","author":{"displayName":"박가람"}}"#)
        transport.on(Self.post, 201, #"{"id":"90","parentId":77}"#)
        await logIn()
        #expect(await model.reply("답", to: banner()) == .sent)
        #expect(FakeTransport.body(try #require(transport.requests(Self.post).first))["parentId"] as? Int == 77)
    }

    @Test func looksAgainWhenNobodyKnows() async {
        await logIn()
        await openIssue()
        transport.on(Self.post, 500, "{}")
        let before = transport.requests("/rest/api/3/issue/AB-1/comment").count
        _ = await model.reply("답", to: banner())
        #expect(await waitUntil { transport.requests("/rest/api/3/issue/AB-1/comment").count > before })
    }

    @Test func neverWritesAsSomeoneElse() async {
        await logIn(email: "other@b.c")
        guard case .failed = await model.reply("답", to: banner()) else { Issue.record("sent"); return }
        await model.markRead(banner())
        #expect(transport.requests(Self.comment).isEmpty && transport.requests(Self.post).isEmpty && transport.requests("JiraAppMarkRead").isEmpty)
        await openIssue()
        #expect(model.unsentReplies("AB-1").first == nil)
        // It waits for the one who wrote it.
        await logIn()
        #expect(model.unsentReplies("AB-1").first?.text == "답")
    }

    @Test func aChangeOfAccountStopsIt() async {
        let model = model, other = client(transport, email: "other@b.c")
        await logIn()
        transport.on(Self.comment) { _ in
            DispatchQueue.main.sync { MainActor.assumeIsolated { model.connect(other) } }
            return (200, #"{"id":"77"}"#)
        }
        guard case .failed = await model.reply("답", to: banner()) else { Issue.record("sent"); return }
        #expect(transport.requests(Self.post).isEmpty && model.hasDrafts && model.unsentReplies("AB-1").first == nil)
    }

    @Test(arguments: [500, 400]) func keepsTheTextWhenItFails(status: Int) async throws {
        transport.on(Self.post, status, "{}")
        await logIn()
        let answer = await model.reply("긴 답", to: banner())
        #expect(answer == (status == 500 ? .unconfirmed(JiraError.unconfirmed.localizedDescription) : .failed(JiraError.api("(400)").localizedDescription)))
        #expect(model.hasDrafts && model.unreadCount == 1)
        await openIssue()
        #expect(model.draft("AB-1").isEmpty && model.canResume("AB-1"))
        let waiting = try #require(model.unsentReplies("AB-1").first)
        #expect(waiting.isUnconfirmed == (status == 500))
        model.resume(waiting, in: "AB-1"); model.resume(waiting, in: "AB-1")
        #expect(model.unsentReplies("AB-1").first == nil)
        // As an answer to the same comment, though the list doesn't hold it.
        #expect(model.draft("AB-1") == "긴 답" && model.reply("AB-1")?.parentID == "70" && model.reply("AB-1")?.author == "박가람")
        #expect(model.sendError("AB-1") != nil)
        transport.on(Self.post, 201, #"{"id":"90","parentId":70}"#)
        await model.sendComment(to: "AB-1")
        let last = try #require(transport.requests(Self.post).last)
        #expect(!model.hasDrafts && FakeTransport.body(last)["parentId"] as? Int == 70)
    }

    @Test func leavesWhatIsBeingWritten() async throws {
        await logIn()
        await openIssue()
        model.setDraft("쓰던 글", for: "AB-1")
        transport.on(Self.post, 400, "{}")
        _ = await model.reply("답", to: banner())
        let waiting = try #require(model.unsentReplies("AB-1").first)
        model.resume(waiting, in: "AB-1")
        #expect(!model.canResume("AB-1") && model.draft("AB-1") == "쓰던 글" && model.reply("AB-1") == nil)
        // Nor may it take the place of an answer to someone else that has no text yet.
        model.setDraft("", for: "AB-1")
        let first = try #require(model.open?.comments?.comments.first)
        model.startReply(to: first.id)
        model.resume(waiting, in: "AB-1")
        #expect(!model.canResume("AB-1") && model.draft("AB-1").isEmpty && model.reply("AB-1")?.author == first.author)
        model.cancelReply("AB-1")
        model.resume(waiting, in: "AB-1")
        #expect(model.draft("AB-1") == "답" && model.reply("AB-1")?.parentID == "70")
    }

    @Test func keepsEachOfSeveral() async throws {
        transport.on(Self.post, 400, "{}")
        await logIn()
        for text in ["하나", "둘"] { _ = await model.reply(text, to: banner()) }
        #expect(model.unsentReplies("AB-1").map(\.text) == ["하나", "둘"])
        #expect(model.unsentReplies("AB-1").allSatisfy { $0.reply?.author == "박가람" })
        await openIssue()
        model.resume(try #require(model.unsentReplies("AB-1").last), in: "AB-1")
        #expect(model.draft("AB-1") == "둘" && model.unsentReplies("AB-1").map(\.text) == ["하나"])
    }

    @Test func findsTheThreadAmongTheComments() async throws {
        // Jira couldn't be asked, but by now the comments are here.
        transport.on(Self.comment, 500, "{}")
        transport.on("/rest/api/3/issue/AB-1/comment", #"{"total":2,"comments":[{"id":"77","parentId":70,"author":{"displayName":"박가람"}},{"id":"70","author":{"displayName":"이하늘"}}]}"#)
        await logIn()
        _ = await model.reply("답", to: banner())
        await openIssue()
        model.resume(try #require(model.unsentReplies("AB-1").first), in: "AB-1")
        #expect(model.reply("AB-1")?.parentID == "70" && model.takeFocusRequest())
    }

    @Test func aLogoutWhileSendingLoadsNothing() async {
        let model = model
        await logIn()
        await openIssue()
        transport.on(Self.post) { _ in
            DispatchQueue.main.sync { MainActor.assumeIsolated { model.requireLogin() } }
            return (500, "{}")
        }
        let before = transport.requests("/rest/api/3/issue/AB-1").count
        guard case .unconfirmed = await model.reply("답", to: banner()) else { Issue.record("not told"); return }
        #expect(model.open?.isLoading != true && transport.requests("/rest/api/3/issue/AB-1").count == before && model.hasDrafts)
    }

    @Test func canBeDropped() async throws {
        transport.on(Self.post, 400, "{}")
        await logIn()
        _ = await model.reply("답", to: banner())
        model.drop(try #require(model.unsentReplies("AB-1").first), in: "AB-1")
        #expect(!model.hasDrafts)
    }

    @Test func anotherAccountOpensTheIssueOnly() async {
        await logIn(email: "other@b.c")
        // Though the list has one of the same ID.
        model.openBanner("a", url: banner().url, account: banner().account)
        await openIssue()
        #expect(model.open?.link.key == "AB-1" && transport.requests("JiraAppMarkRead").isEmpty)
    }

    @Test func aCommentThatIsGoneIsNotAnswered() async throws {
        transport.on(Self.comment, 404, "{}")
        await logIn()
        guard case .failed = await model.reply("답", to: banner()) else { Issue.record("sent"); return }
        #expect(transport.requests(Self.post).isEmpty)
        await openIssue()
        model.resume(try #require(model.unsentReplies("AB-1").first), in: "AB-1")
        #expect(model.draft("AB-1") == "답" && model.reply("AB-1") == nil && model.sendError("AB-1")?.contains("새 댓글") == true)
    }

    @Test func tellsWhenJiraMadeItANewComment() async {
        transport.on(Self.post, 201, #"{"id":"90"}"#)
        await logIn()
        #expect(await model.reply("답", to: banner()) == .sentAsNew)
        #expect(!model.hasDrafts)
    }

    @Test func showsTheAnswerInTheOpenIssue() async {
        await logIn()
        await openIssue()
        _ = await model.reply("답", to: banner())
        #expect(model.open?.focus == "90")
    }

    @Test func offersOnlyWhatWorks() {
        func notice(_ source: Notice.Source, comment: String?, url: URL? = site.url) -> Notice {
            Notice(id: "1", source: source, date: nil, isRead: false, message: "", actor: nil, title: "", excerpt: nil, url: url, issue: IssueLink(key: "AB-1", commentID: comment))
        }
        #expect(BannerActions(for: notice(.inbox, comment: "7"), style: .full, isOn: true) == .replyAndRead)
        #expect(BannerActions(for: notice(.inbox, comment: nil), style: .short, isOn: true) == .read)
        #expect(BannerActions(for: notice(.inbox, comment: "7"), style: .hidden, isOn: true) == nil)
        #expect(BannerActions(for: notice(.inbox, comment: nil, url: nil), style: .full, isOn: true) == nil)
        #expect(BannerActions(for: notice(.search, comment: nil), style: .full, isOn: true) == nil)
        #expect(BannerActions(for: notice(.inbox, comment: "7"), style: .full, isOn: false) == nil)
        #expect(BannerActions(for: notice(.inbox, comment: nil), style: .full, isOn: false) == nil)
    }
}
