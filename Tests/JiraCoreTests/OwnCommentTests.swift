import Foundation
import Testing
@testable import JiraCore

private func document(_ blocks: String) -> Any {
    try! JSONSerialization.jsonObject(with: Data(#"{"type":"doc","version":1,"content":[\#(blocks)]}"#.utf8))
}
private func paragraph(_ nodes: String) -> String { #"{"type":"paragraph","attrs":{"localId":"x"},"content":[\#(nodes)]}"# }
private func text(_ text: String, marks: String = "[]") -> String { #"{"type":"text","text":"\#(text)","marks":\#(marks)}"# }

@Suite struct OwnDraftTests {
    @Test func whatTheFieldCanWriteComesBack() throws {
        let link = text("https://a.b/c", marks: #"[{"type":"link","attrs":{"href":"https://a.b/c"}}]"#)
        let mention = #"{"type":"mention","attrs":{"id":"u1","text":"@김철","accessLevel":"","localId":"y"}}"#
        let source = document([paragraph([mention, text(" 봐 "), text("주세요"), #"{"type":"hardBreak"}"#, link].joined(separator: ",")), paragraph(text("👍 끝")), paragraph("")].joined(separator: ","))
        let draft = try #require(Draft(document: source))
        #expect(draft.text == "@김철 봐 주세요\nhttps://a.b/c\n\n👍 끝")
        #expect(draft.mentionRanges == [NSRange(location: 0, length: 3)])
    }

    @Test(arguments: [
        paragraph(text("빨강", marks: ##"[{"type":"textColor","attrs":{"color":"#ff0000"}}]"##)), paragraph(text("밑줄", marks: #"[{"type":"underline"}]"#)),
        #"{"type":"heading","attrs":{"level":2},"content":[{"type":"text","text":"제목"}]}"#, #"{"type":"codeBlock","attrs":{"language":"swift"},"content":[{"type":"text","text":"a"}]}"#,
        #"{"type":"orderedList","attrs":{"order":3},"content":[{"type":"listItem","content":[\#(paragraph(text("셋")))]}]}"#, #"{"type":"bulletList","content":[{"type":"listItem","content":[{"type":"codeBlock","content":[{"type":"text","text":"a"}]}]}]}"#,
        #"{"type":"bulletList","content":[{"type":"listItem","content":[\#(paragraph(text("가"))),\#(paragraph(text("나")))]}]}"#, #"{"type":"taskList","content":[]}"#,
        #"{"type":"codeBlock","content":[{"type":"text","text":"a"}]},{"type":"codeBlock","content":[{"type":"text","text":"b"}]}"#, #"{"type":"paragraph","marks":[{"type":"alignment","attrs":{"align":"center"}}],"content":[\#(text("가"))]}"#,
        paragraph(text("가")) + "," + paragraph("") + "," + paragraph(text("나")), paragraph(""),
        paragraph(text("https://a.b", marks: #"[{"type":"link","attrs":{"href":"https://a.b","title":"제목"}}]"#)),
        paragraph(#"{"type":"mention","attrs":{"id":"u","text":"@봇","userType":"APP"}}"#),
        paragraph(text("https://a.b/plain")), paragraph(#"{"type":"emoji","attrs":{"text":"👍"}}"#),
        paragraph(#"{"type":"hardBreak"},{"type":"hardBreak"},\#(text("x"))"#), paragraph(text("가") + #",{"type":"hardBreak"}"#) + "," + paragraph(text("나")),
        paragraph(text("가\\n\\n\\n나")),
        paragraph(text("앞")) + #",{"type":"bulletList","content":[]}"#, #"{"type":"mediaSingle"}"#, "",
    ]) func whatWouldBeLostIsNotOffered(_ blocks: String) {
        #expect(Draft(document: document(blocks)) == nil)
    }

    @Test func noDocumentNoDraft() { #expect(Draft(document: nil) == nil) }
}

@MainActor @Suite struct OwnCommentTests {
    let transport = FakeTransport()
    let model = AppModel()
    static let path = "/rest/api/3/issue/AB-1/comment"

    private func item(_ id: String, by author: String, _ body: String, parent: Int? = nil) -> String {
        #"{"id":"\#(id)","author":{"accountId":"\#(author)","displayName":"이름"},"updated":"t1","parentId":\#(parent.map(String.init) ?? "null"),"renderedBody":"x","body":{"type":"doc","version":1,"content":[\#(body)]}}"#
    }

    private func open() async {
        transport.on("/rest/api/3/myself", #"{"accountId":"me"}"#)
        transport.on("/rest/api/3/issue/AB-1", issueJSON)
        let items = [item("3", by: "you", paragraph(text("답")), parent: 1), item("4", by: "me", #"{"type":"rule"}"#), item("2", by: "you", paragraph(text("남"))), item("1", by: "me", paragraph(text("처음")))]
        transport.on(Self.path, #"{"total":4,"comments":[\#(items.joined(separator: ","))]}"#)
        transport.on(Self.path + "/1", #"{"id":"1","updated":"t1","visibility":{"type":"role","value":"팀"}}"#)
        transport.on("PUT \(Self.path)/1", #"{"id":"1"}"#)
        transport.on("DELETE \(Self.path)/1", 204, "")
        model.connect(client(transport))
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false })
    }

    @Test func anUnsentAnswerWaitsWhileItsCommentIsDeleted() async throws {
        await open()
        transport.on(Self.path + "/3", #"{"id":"3","parentId":1,"author":{"displayName":"이름"}}"#)
        transport.on("POST " + Self.path, 400, "{}")
        _ = await model.reply("답", to: Banner(notice: "n", url: URL(string: "https://example.atlassian.net/browse/AB-1?focusedCommentId=3")!, account: model.client!.account))
        let answer = try #require(model.unsentReplies("AB-1").first)
        transport.on("DELETE \(Self.path)/1") { _ in Thread.sleep(forTimeInterval: 0.2); return (204, "") }
        let deletion = Task { await model.deleteComment("1") }
        #expect(await waitUntil { !transport.requests("DELETE \(Self.path)/1").isEmpty })
        model.resume(answer, in: "AB-1")
        #expect(model.draft("AB-1").isEmpty && model.unsentReplies("AB-1") == [answer])
        await deletion.value
    }

    @Test func onlyMyCommentsCanBeChanged() async throws {
        await open()
        let open = try #require(model.open), issue = try #require(open.issue), comments = try #require(open.comments)
        func menu(_ id: String, me: String?) -> [IssuePage.Action]? { comments.comments.first { $0.id == id }.map { IssuePage.menu(for: $0, me: me) } }
        #expect(menu("1", me: model.me) == [.edit("1"), .react("1"), .delete("1")] && menu("4", me: model.me) == [.editOnWeb("4"), .react("4"), .delete("4")])
        #expect(IssuePage.menu(for: try #require(comments.comments.first { $0.id == "4" }), me: model.me, hasChange: true).first == .edit("4"))
        #expect(menu("2", me: model.me) == [.react("2")] && menu("1", me: nil) == [.react("1")])
        let html = IssuePage.page(issue: issue, comments: comments, focus: nil, me: model.me, site: site).html
        #expect(html.contains("id=\"comment-1\" class=\"comment mine\"") && html.contains("id=\"comment-2\" class=\"comment\""))
        #expect(["menu/1", "reply/2", "issue"].allSatisfy { html.contains(IssuePage.actionPrefix + $0) })
        model.startEdit(of: "2"); model.startEdit(of: "4")
        #expect(model.editedComment("AB-1") == nil && !model.canDelete("2") && model.canDelete("4") && model.replyCount("1") == 1)
        await model.deleteComment("2")
        #expect(transport.requests("DELETE \(Self.path)/2").isEmpty)
    }

    @Test func aChangeIsSavedAndLeavesTheNewCommentAlone() async throws {
        await open()
        model.setDraft("쓰던 글", for: "AB-1")
        model.startEdit(of: "1")
        #expect(model.draft("AB-1") == "처음" && model.takeFocusRequest() && !model.takeFocusRequest())
        model.setDraft("고침", for: "AB-1")
        model.startReply(to: "2")
        #expect(model.draft("AB-1") == "쓰던 글" && model.reply("AB-1") != nil)
        model.startEdit(of: "1")
        #expect(model.draft("AB-1") == "고침" && model.reply("AB-1") == nil)
        await model.sendComment(to: "AB-1")
        let sent = FakeTransport.body(try #require(transport.requests("PUT \(Self.path)/1").first))
        #expect((sent["visibility"] as? [String: String])?["value"] == "팀" && Draft(document: sent["body"])?.text == "고침")
        #expect(model.editedComment("AB-1") == nil && model.draft("AB-1") == "쓰던 글" && model.reply("AB-1") != nil && model.open?.focus == "1")
        #expect(transport.requests("POST \(Self.path)").isEmpty)
    }

    @Test func aCommentChangedElsewhereIsNotOverwritten() async {
        await open()
        model.startEdit(of: "1")
        transport.on(Self.path + "/1", #"{"id":"1","updated":"t2"}"#)
        model.setDraft("고침", for: "AB-1")
        await model.sendComment(to: "AB-1")
        #expect(transport.requests("PUT \(Self.path)/1").isEmpty && model.draft("AB-1") == "고침" && model.sendError("AB-1")?.contains("다른 곳") == true)
        model.cancelEdit("AB-1")
        #expect(model.editedComment("AB-1") == nil && model.sendError("AB-1") == nil && model.draft("AB-1").isEmpty)
    }

    @Test func aReplyIsSentWithoutVisibility() async throws {
        transport.on(Self.path + "/3", #"{"id":"3","updated":"t1","parentId":1,"visibility":{"type":"role"}}"#)
        transport.on("PUT \(Self.path)/3", "{}")
        try await client(transport).updateComment("3", of: "AB-1", updated: "t1", draft: "글")
        #expect(FakeTransport.body(transport.requests("PUT \(Self.path)/3")[0])["visibility"] == nil)
    }

    @Test func deletingEndsWhatWasAboutTheComment() async {
        await open()
        model.startReply(to: "3")
        model.startEdit(of: "1")
        await model.deleteComment("1")
        #expect(transport.requests("DELETE \(Self.path)/1").count == 1)
        #expect(model.editedComment("AB-1") == nil && model.reply("AB-1") == nil && model.sendError("AB-1") == nil)
    }

    @Test func whatIsBeingDeletedCannotBeChanged() async {
        await open()
        transport.on("DELETE \(Self.path)/1") { _ in Thread.sleep(forTimeInterval: 0.2); return (502, "") }
        model.startEdit(of: "1")
        model.setDraft("고침", for: "AB-1")
        let deletion = Task { await model.deleteComment("1") }
        #expect(await waitUntil { model.isSending("AB-1") })
        model.setDraft("더 고침", for: "AB-1"); model.cancelEdit("AB-1"); model.startReply(to: "3")
        await model.sendComment(to: "AB-1")
        #expect(model.draft("AB-1") == "고침" && model.editedComment("AB-1") == "1" && transport.requests("PUT \(Self.path)/1").isEmpty)
        await deletion.value
        #expect(model.draft("AB-1") == "고침" && !model.isSending("AB-1") && model.sendError("AB-1") != nil)
    }

    @Test func aReplyDoesNotTurnIntoAnAnswerToAnother() async {
        await open()
        model.startReply(to: "3")
        model.setDraft("A에게", for: "AB-1")
        model.startEdit(of: "1")
        model.startReply(to: "2")
        #expect(model.reply("AB-1")?.parentID == "1" && model.draft("AB-1") == "A에게" && model.sendError("AB-1")?.contains("다른 댓글") == true)
        model.setDraft("", for: "AB-1")
        model.startReply(to: "2")
        #expect(model.reply("AB-1")?.parentID == "2")
    }

    @Test func afterAConflictTheCommentIsReadAgain() async {
        await open()
        model.startEdit(of: "1")
        model.setDraft("고침", for: "AB-1")
        transport.on(Self.path + "/1", #"{"id":"1","updated":"t2"}"#)
        let lined = item("1", by: "me", #"{"type":"rule"}"#)
        transport.on(Self.path, #"{"total":1,"comments":[\#(lined)]}"#)
        await model.sendComment(to: "AB-1")
        #expect(await waitUntil { model.open?.comments?.total == 1 })
        // What was written can still be reached to copy it, until it is given up.
        model.startReply(to: "1"); model.cancelReply("AB-1")
        #expect(model.hasChange(of: "1") && model.draft("AB-1").isEmpty)
        model.startEdit(of: "1")
        #expect(model.draft("AB-1") == "고침")
        model.cancelEdit("AB-1"); model.startEdit(of: "1")
        #expect(!model.hasChange(of: "1") && model.editedComment("AB-1") == nil)
    }

    @Test func aFailedDetailIsToldWhileACommentIsChanged() async throws {
        await open()
        model.startEdit(of: "1")
        transport.on("PUT /rest/api/3/issue/AB-1", 400, "{}")
        await model.edit(.due("2026-12-31"), of: try #require(model.open?.issue), account: try #require(model.client?.account))
        #expect(model.editError("AB-1") != nil)
    }

    @Test func aCommentWithAReplyBeingWrittenIsKept() async {
        await open()
        model.startReply(to: "3")
        model.setDraft("답글", for: "AB-1")
        await model.deleteComment("1")
        #expect(transport.requests("DELETE \(Self.path)/1").isEmpty && model.reply("AB-1") != nil && model.sendError("AB-1")?.contains("쓰던 답글") == true)
    }

    @Test(arguments: [(403, "권한"), (404, "찾을 수 없"), (502, "확인하지 못했")]) func aFailedDeletionIsTold(_ status: Int, _ words: String) async {
        await open()
        transport.on("DELETE \(Self.path)/1", status, "")
        await model.deleteComment("1")
        #expect(model.sendError("AB-1")?.contains(words) == true)
    }
}
