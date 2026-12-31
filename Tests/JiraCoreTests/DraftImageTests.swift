import Foundation
import Testing
@testable import JiraCore

@MainActor @Suite struct DraftImageTests {
    let transport = FakeTransport()
    let model = AppModel()
    nonisolated static let issue = "/rest/api/3/issue/AB-1", files = "POST /rest/api/3/issue/AB-1/attachments", post = "POST /rest/api/3/issue/AB-1/comment"
    nonisolated static func media(_ number: Int) -> String { "00000000-0000-4000-8000-00000000000\(number)" }

    init() {
        transport.on("/rest/api/3/myself", #"{"accountId":"me"}"#)
        transport.on(Self.issue, issueJSON)
        transport.on(Self.issue + "/comment", #"{"total":1,"comments":[{"id":"1","author":{"accountId":"me","displayName":"나"},"updated":"t1","renderedBody":"x","body":{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"처음"}]}]}}]}"#)
        // Files are numbered by their names: "1.png" is the attachment 11.
        transport.on(Self.files) { request in
            let number = String(decoding: request.httpBody!, as: UTF8.self).firstMatch(of: /filename="([0-9])\.png"/)!.output.1
            return (200, #"[{"id":"1\#(number)"}]"#)
        }
        for number in 1...3 {
            transport.on("/rest/api/3/attachment/content/1\(number)", 303, "https://api.media.atlassian.com/file/\(Self.media(number))/binary?token=x&name=a.png")
            transport.on("DELETE /rest/api/3/attachment/1\(number)", 204, "")
        }
        transport.on(Self.post, 201, #"{"id":"9"}"#)
        model.connect(client(transport))
    }

    private func open() async {
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false })
    }
    private func put(_ images: [DraftImage]) { if let place = model.awaitImages(for: "AB-1") { model.add(images, to: place) } else { Testing.Issue.record("busy") } }
    private func image(_ number: Int) -> DraftImage { DraftImage(name: "\(number).png", type: "image/png", data: Data("png\(number)".utf8), width: 40, height: 30) }
    private func content(_ request: URLRequest) -> [[String: Any]] { ((FakeTransport.body(request)["body"] as? [String: Any])?["content"] as? [[String: Any]]) ?? [] }

    @Test func imagesStandUnderTheText() async throws {
        await open()
        model.setDraft("화면입니다", for: "AB-1"); put([image(1), image(2)])
        #expect(model.canSend("AB-1") && model.hasDrafts)
        await model.sendComment(to: "AB-1")
        let request = try #require(transport.requests(Self.post).first), blocks = content(request)
        #expect(blocks.map { $0["type"] as? String } == ["paragraph", "mediaSingle", "mediaSingle"])
        let media = try #require((blocks[2]["content"] as? [[String: Any]])?.first?["attrs"] as? [String: Any])
        #expect(media["id"] as? String == Self.media(2) && media["type"] as? String == "file" && media["alt"] as? String == "2.png" && media["width"] as? Int == 40 && media["height"] as? Int == 30)
        #expect((blocks[2]["attrs"] as? [String: Any])?["width"] as? Int == 40 && (blocks[2]["attrs"] as? [String: Any])?["widthType"] as? String == "pixel")
        let file = try #require(transport.requests(Self.files).first), type = try #require(file.value(forHTTPHeaderField: "Content-Type"))
        let boundary = try #require(type.firstMatch(of: /^multipart\/form-data; boundary=(.+)$/)).output.1
        #expect(file.value(forHTTPHeaderField: "X-Atlassian-Token") == "no-check" && file.value(forHTTPHeaderField: "Authorization") != nil)
        #expect(String(decoding: file.httpBody!, as: UTF8.self) == "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"1.png\"\r\nContent-Type: image/png\r\n\r\npng1\r\n--\(boundary)--\r\n")
        #expect(model.images("AB-1").isEmpty && !model.hasDrafts && model.uploaded.isEmpty && model.sendError("AB-1") == nil)
    }

    @Test func anImageAloneIsAComment() async throws {
        await open()
        #expect(!model.canSend("AB-1"))
        put([image(1)])
        await model.sendComment(to: "AB-1")
        #expect(content(try #require(transport.requests(Self.post).first)).map { $0["type"] as? String } == ["mediaSingle"])
    }

    @Test func anotherTryTakesWhatIsThere() async throws {
        await open()
        transport.on("/rest/api/3/attachment/content/12", 502, "")
        model.setDraft("글", for: "AB-1"); put([image(1), image(2)])
        await model.sendComment(to: "AB-1")
        #expect(transport.requests(Self.post).isEmpty && model.sendError("AB-1") != nil && model.images("AB-1").count == 2 && model.draft("AB-1").text == "글")
        transport.on("/rest/api/3/attachment/content/12", 303, "https://api.media.atlassian.com/file/\(Self.media(2))/binary")
        await model.sendComment(to: "AB-1")
        #expect(transport.requests(Self.files).count == 2 && transport.requests(Self.post).count == 1 && model.sendError("AB-1") == nil)
    }

    @Test func whatWasUploadedInVainIsTakenBack() async throws {
        await open()
        transport.on(Self.post, 400, #"{"errorMessages":["안 됨"]}"#)
        put([image(1), image(2)])
        await model.sendComment(to: "AB-1")
        let first = try #require(model.images("AB-1").first)
        model.removeImage(first.id, from: "AB-1")
        #expect(await waitUntil { transport.requests("DELETE /rest/api/3/attachment/11").count == 1 })
        #expect(model.images("AB-1").map(\.name) == ["2.png"] && transport.requests("DELETE /rest/api/3/attachment/12").isEmpty)
        // One that can't be taken back is told of.
        transport.on("DELETE /rest/api/3/attachment/12", 403, "")
        model.removeImage(try #require(model.images("AB-1").first).id, from: "AB-1")
        #expect(await waitUntil { model.sendError("AB-1")?.contains("남아 있습니다") == true })
        #expect(!model.hasDrafts)
    }

    /// The comment may be there with its images: taking them away would leave holes in it.
    @Test func afterAnAnswerThatNeverCameTheFilesStay() async throws {
        await open()
        transport.on(Self.post, 502, "")
        put([image(1)])
        await model.sendComment(to: "AB-1")
        #expect(model.sendError("AB-1") == JiraError.unconfirmed.localizedDescription)
        model.removeImage(try #require(model.images("AB-1").first).id, from: "AB-1")
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.images("AB-1").isEmpty && transport.requests("DELETE /rest/api/3/attachment/11").isEmpty)
    }

    @Test(arguments: [(403, "권한이 없습니다"), (413, "보다 큽니다"), (502, "확인하지 못했습니다")]) func aRefusedImageIsTold(_ status: Int, _ words: String) async {
        await open()
        transport.on(Self.files, status, "")
        model.setDraft("글", for: "AB-1"); put([image(1)])
        await model.sendComment(to: "AB-1")
        #expect(model.sendError("AB-1")?.contains(words) == true && transport.requests(Self.post).isEmpty && model.draft("AB-1").text == "글" && model.images("AB-1").count == 1)
    }

    @Test func anAddressWithoutAnIDIsNoImage() async {
        await open()
        transport.on("/rest/api/3/attachment/content/11", 303, "https://example.atlassian.net/login")
        put([image(1)])
        await model.sendComment(to: "AB-1")
        #expect(model.sendError("AB-1") != nil && transport.requests(Self.post).isEmpty)
    }

    @Test func aChangedCommentHasImagesOfItsOwn() async throws {
        await open()
        let path = Self.issue + "/comment/1"
        transport.on(path, #"{"id":"1","updated":"t1"}"#); transport.on("PUT \(path)", #"{"id":"1"}"#)
        put([image(1)])
        let place = try #require(model.awaitImages(for: "AB-1"))
        model.startEdit(of: "1")
        #expect(model.images("AB-1").isEmpty && !model.isReading("AB-1"))
        // Chosen while the new comment was written, it goes there.
        model.add([image(3)], to: place); put([image(2)])
        #expect(model.images("AB-1").map(\.name) == ["2.png"] && model.hasChange(of: "1"))
        await model.sendComment(to: "AB-1")
        #expect(content(try #require(transport.requests("PUT \(path)").first)).map { $0["type"] as? String } == ["paragraph", "mediaSingle"])
        #expect(model.editedComment("AB-1") == nil && model.images("AB-1").map(\.name) == ["1.png", "3.png"])
    }

    @Test func onlySoManyAtOnce() async {
        await open()
        put((0..<12).map { _ in image(1) })
        #expect(model.images("AB-1").count == DraftImage.countLimit && model.sendError("AB-1") != nil)
    }

    @Test(arguments: [(40, 30, 40), (1400, 900, 420), (900, 1800, 240), (3, 9000, 1)]) func largeOnesAreShownSmaller(_ width: Int, _ height: Int, _ shown: Int) throws {
        var image = DraftImage(name: "a.png", type: "image/png", data: Data(), width: width, height: height)
        #expect(image.node == nil)
        image.media = Self.media(1)
        #expect((try #require(image.node)["attrs"] as? [String: Any])?["width"] as? Int == shown)
    }

    @Test func aNameCannotLeaveItsPlace() {
        let form = String(decoding: DraftImage(name: "가\"\r\nX: y\\.png", type: "image/png", data: Data(), width: 1, height: 1).form(boundary: "b"), as: UTF8.self)
        #expect(form.contains("filename=\"가__X: y_.png\"\r\nContent-Type"))
    }

    /// The files are read apart, and the user goes on meanwhile.
    @Test func imagesStillBeingReadStayWithTheirComment() async throws {
        await open()
        let place = try #require(model.awaitImages(for: "AB-1"))
        model.setDraft("글", for: "AB-1")
        #expect(model.isReading("AB-1") && !model.canSend("AB-1"))
        // Another account has an issue of the same key.
        let other = FakeTransport()
        other.on(Self.issue, issueJSON)
        model.connect(client(other, email: "x@y.z")); await open()
        model.add([image(1)], to: place)
        #expect(model.images("AB-1").isEmpty && !model.isReading("AB-1"))
        model.connect(client(transport)); await open()
        #expect(model.images("AB-1").map(\.name) == ["1.png"] && model.canSend("AB-1"))
        // Once more they come to nothing.
        model.add([image(2)], to: place)
        #expect(model.images("AB-1").count == 1)
    }

    @Test func aChangeThatWasGivenUpGetsNoImages() async throws {
        await open()
        model.startEdit(of: "1")
        let place = try #require(model.awaitImages(for: "AB-1"))
        model.cancelEdit("AB-1"); model.add([image(1)], to: place)
        model.startEdit(of: "1")
        #expect(model.images("AB-1").isEmpty)
    }

    @Test func anAnswerKeepsItsImages() async throws {
        await open()
        transport.on(Self.issue + "/comment", #"{"total":2,"comments":[{"id":"2","renderedBody":"나"},{"id":"1","renderedBody":"가"}]}"#)
        model.reloadIssue()
        #expect(await waitUntil { model.open?.isLoading == false })
        model.startReply(to: "1")
        let place = try #require(model.awaitImages(for: "AB-1"))
        model.startReply(to: "2")
        #expect(model.reply("AB-1")?.parentID == "1" && model.sendError("AB-1") != nil && !model.canResume("AB-1"))
        model.add([], to: place, refusal: "안 됨")
        #expect(model.sendError("AB-1") == "안 됨" && !model.isReading("AB-1") && model.images("AB-1").isEmpty)
        model.cancelReply("AB-1"); put([image(1)])
        #expect(!model.canResume("AB-1"))
    }

    /// What may be in one comment says nothing about an image that came later.
    @Test func onlyTheDoubtfulFilesStay() async throws {
        await open()
        transport.on(Self.post, 502, "")
        put([image(1)]); await model.sendComment(to: "AB-1")
        model.removeImage(try #require(model.images("AB-1").first).id, from: "AB-1")
        transport.on(Self.post, 400, "{}")
        put([image(2)]); await model.sendComment(to: "AB-1")
        model.removeImage(try #require(model.images("AB-1").first).id, from: "AB-1")
        #expect(await waitUntil { transport.requests("DELETE /rest/api/3/attachment/12").count == 1 })
        #expect(transport.requests("DELETE /rest/api/3/attachment/11").isEmpty)
    }

    @Test func theFilesOfADeletedCommentGoToo() async throws {
        await open()
        let path = Self.issue + "/comment/1"
        transport.on(path, #"{"id":"1","updated":"t1"}"#); transport.on("PUT \(path)", 400, "{}"); transport.on("DELETE \(path)", 204, "")
        model.startEdit(of: "1"); model.setDraft("", for: "AB-1"); put([image(1)])
        // Its text was taken out; that isn't undone by coming back.
        model.startReply(to: "1"); model.startEdit(of: "1")
        #expect(model.draft("AB-1").isEmpty && model.images("AB-1").count == 1)
        await model.sendComment(to: "AB-1")
        #expect(model.sendError("AB-1") != nil)
        transport.on("DELETE /rest/api/3/attachment/11", 403, "")
        model.cancelReply("AB-1")
        await model.deleteComment("1")
        #expect(await waitUntil { model.sendError("AB-1")?.contains("남아 있습니다") == true })
        #expect(transport.requests("DELETE /rest/api/3/attachment/11").count == 1 && !model.hasDrafts)
    }

    @Test func nothingIsUploadedForACommentChangedElsewhere() async throws {
        await open()
        transport.on(Self.issue + "/comment/1", #"{"id":"1","updated":"t2"}"#)
        model.startEdit(of: "1"); put([image(1)])
        await model.sendComment(to: "AB-1")
        #expect(model.sendError("AB-1")?.contains("다른 곳에서 바뀌었습니다") == true && transport.requests(Self.files).isEmpty && model.images("AB-1").count == 1)
    }

    @Test func eachCommentHasItsOwnProgress() async throws {
        await open()
        transport.on("/rest/api/3/issue/AB-2", issueJSON.replacingOccurrences(of: "AB-1", with: "AB-2")); transport.on("/rest/api/3/issue/AB-2/comment", commentsJSON)
        transport.on("POST /rest/api/3/issue/AB-2/comment", 201, #"{"id":"8"}"#)
        transport.on(Self.post) { _ in Thread.sleep(forTimeInterval: 0.3); return (201, #"{"id":"9"}"#) }
        put([image(1)])
        let id = try #require(model.images("AB-1").first).id
        async let first: Void = model.sendComment(to: "AB-1")
        #expect(await waitUntil { !transport.requests(Self.post).isEmpty })
        model.setDraft("글", for: "AB-2"); await model.sendComment(to: "AB-2")
        // It has gone, but the comment isn't there yet.
        #expect(model.isSending("AB-1") && model.uploaded[id] == 1)
        await first
        #expect(model.uploaded.isEmpty)
    }
}
