import Foundation
import Testing
import WebKit
@testable import JiraCore

/// The title, written on the page in a real web view.
@MainActor @Suite struct TitleTests {
    private final class App: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
        var done: CheckedContinuation<Void, Never>?
        var asked: [[String: String]] = []
        var isSaved = true
        /// Runs before the answer, as the page of the saved issue may come first.
        var meanwhile: () async -> Void = {}
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
            let question = message.body as? [String: String] ?? [:]
            asked.append(question)
            guard question["title"] != nil else { return (true, nil) }
            await meanwhile()
            return (isSaved, nil)
        }
        var titles: [[String: String]] { asked.filter { $0["title"] != nil } }
    }

    private let app = App(), view: WKWebView

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.userContentController.addScriptMessageHandler(app, contentWorld: .defaultClient, name: IssuePage.cardHandler)
        view = WKWebView(frame: .init(x: 0, y: 0, width: 600, height: 500), configuration: configuration)
        view.navigationDelegate = app
    }

    private func page(_ title: String, canEdit: Bool = true, description: String = "<p>본문</p>") -> IssuePage.Page {
        var details = Details()
        if canEdit { details.editable = [.title] }
        let issue = JiraCore.Issue(key: "AB-1", summary: title, type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil, reporter: nil, updated: nil, description: .jira(description), details: details)
        return IssuePage.page(issue: issue, comments: CommentPage(comments: [], total: 0), focus: nil, site: site)
    }
    @discardableResult private func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await view.callAsyncJavaScript(script, arguments: arguments, contentWorld: .defaultClient)
    }
    private func load(_ page: IssuePage.Page) async throws {
        await withCheckedContinuation { app.done = $0; view.loadHTMLString(page.html, baseURL: site.url) }
        try await run(IssuePage.fillScript, ["bodies": page.bodies, "focus": NSNull()])
    }
    private func update(_ page: IssuePage.Page) async throws {
        try await run(IssuePage.updateScript, ["html": page.html, "bodies": page.bodies, "focus": NSNull(), "goes": false, "isLate": false])
    }
    private func begin(_ draft: TitleDraft? = nil) async throws -> Bool { try await run(IssuePage.titleScript, ["words": IssuePage.titleWords, "draft": draft.map { ["text": $0.text, "was": $0.was] } as Any? ?? NSNull()]) as? Bool == true }
    private func press(_ key: String, typed: String? = nil, code: Int = 0) async throws {
        try await run("""
        const text = document.querySelector('.words');
        if (typed !== null) text.textContent = typed;
        text.dispatchEvent(new KeyboardEvent('keydown', { key, keyCode: code, bubbles: true, cancelable: true }));
        await new Promise((done) => setTimeout(done, 60));
        """, ["key": key, "typed": typed as Any? ?? NSNull(), "code": code])
    }
    /// What it says, whether it is being written, and whether that is being saved.
    private func state() async throws -> String? {
        try await run("const title = document.querySelector('.title'); return [title.querySelector('.words')?.textContent ?? title.textContent, title.matches('.editing'), title.matches('.saving')].join()") as? String
    }

    @Test func onlyWhoMayChangeItGetsTheButton() async throws {
        #expect(page("가 & 나", canEdit: false).html.contains("<h1 class=\"title\">가 &amp; 나</h1>"))
        #expect(page("가 & 나").html.contains("<span class=\"words\">가 &amp; 나</span><a class=\"pen\" href=\"jira-app:"))
        try await load(page("가", canEdit: false))
        #expect(try await !begin())
        let object = try #require(JSONSerialization.jsonObject(with: Data(#"{"fields":{},"editmeta":{"fields":{"summary":{"operations":["set"]}}}}"#.utf8)) as? [String: Any])
        #expect(Details(issue: object).editable == [.title])
        #expect(IssuePage.action(URL(string: IssuePage.actionPrefix + "title")!) == .title)
    }

    @Test func returnSavesAndEscDoesNot() async throws {
        try await load(page("옛 제목"))
        #expect(try await begin())
        #expect(try await state() == "옛 제목,true,false" && app.asked == [["writing": "1"]])
        try await press("Escape", typed: "버릴 것")
        #expect(try await state() == "옛 제목,false,false" && app.asked.last == ["done": "1"] && app.titles.isEmpty)
        #expect(try await begin())
        // Return ends a syllable first.
        try await press("Enter", typed: "새 제", code: 229)
        #expect(app.titles.isEmpty)
        try await press("Enter", typed: "  새\n  제목 ")
        #expect(app.titles == [["title": "새 제목", "was": "옛 제목"]])
        // The page with it doesn't come: it stands there all the same.
        try await Task.sleep(for: .milliseconds(1000))
        #expect(try await state() == "새 제목,false,false" && app.asked.last == ["done": "1"])
        #expect(try await run("return document.querySelectorAll('.keys, [contenteditable]').length") as? Int == 0)
    }

    @Test(arguments: ["", "   ", "옛 제목", " 옛  제목 "]) func nothingNewIsNotSaved(_ typed: String) async throws {
        try await load(page("옛 제목"))
        #expect(try await begin())
        try await press("Enter", typed: typed)
        #expect(try await state() == "옛 제목,false,false" && app.titles.isEmpty)
    }

    @Test func aTitleTooLongIsTold() async throws {
        try await load(page("옛 제목"))
        #expect(try await begin())
        try await press("Enter", typed: String(repeating: "가", count: 256))
        #expect(app.titles.isEmpty)
        #expect((try await run("return document.querySelector('.note').textContent") as? String)?.contains("255") == true)
        try await press("Enter", typed: String(repeating: "가", count: 255))
        #expect(app.titles.count == 1)
    }

    @Test func thePageWithTheNewTitleTakesOver() async throws {
        try await load(page("옛 제목"))
        #expect(try await begin())
        app.meanwhile = { try? await update(page("새 제목")) }
        try await press("Enter", typed: "새 제목")
        #expect(try await waitFor("새 제목,false,false") && app.asked.last == ["writing": ""])
    }

    @Test func whatIsWrittenOutlivesAChangeOfThePage() async throws {
        try await load(page("옛 제목"))
        #expect(try await begin())
        try await run("document.querySelector('.words').textContent = '쓰던 것'")
        try await update(page("옛 제목", description: "<p>새 본문</p>"))
        #expect(try await state() == "쓰던 것,true,false")
        #expect(try await run("return document.querySelector('.description > .body').textContent") as? String == "새 본문")
        // Someone else's title came first: it isn't saved, and esc shows theirs.
        app.isSaved = false
        app.meanwhile = { try? await update(page("남의 제목")) }
        try await press("Enter")
        #expect(try await waitFor("쓰던 것,true,false") && app.titles == [["title": "쓰던 것", "was": "옛 제목"]])
        app.meanwhile = {}
        // It has been told whose title goes.
        #expect(try await note().contains("남의 제목"))
        try await press("Enter")
        #expect(app.titles.last == ["title": "쓰던 것", "was": "남의 제목"])
        try await press("Escape")
        #expect(try await state() == "남의 제목,false,false")
    }

    private func note() async throws -> String { try await run("return document.querySelector('.note')?.textContent ?? ''") as? String ?? "" }

    /// Two spaces are Jira's own: they are no change by someone else, and may be what one wants to mend.
    @Test func aTitleIsComparedAsItIs() async throws {
        try await load(page("옛  제목"))
        #expect(try await begin())
        try await press("Enter")
        #expect(app.titles.isEmpty)
        #expect(try await begin())
        try await press("Enter", typed: "옛 제목")
        #expect(app.titles == [["title": "옛 제목", "was": "옛  제목"]])
    }

    @Test func escWorksFromAnywhereOnThePage() async throws {
        try await load(page("옛 제목"))
        #expect(try await begin())
        try await run("document.querySelector('.words').textContent = '쓰던 것'; document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); await new Promise((done) => setTimeout(done, 60))")
        #expect(try await state() == "옛 제목,false,false" && app.asked.last == ["done": "1"])
    }

    @Test func whatWasLeftIsGoneOnWith() async throws {
        try await load(page("옛 제목"))
        #expect(try await begin())
        try await run("const text = document.querySelector('.words'); text.textContent = '쓰던 것'; text.dispatchEvent(new Event('input', { bubbles: true })); await new Promise((done) => setTimeout(done, 60))")
        #expect(app.asked.last == ["text": "쓰던 것", "was": "옛 제목"])
        try await load(page("남의 제목"))
        #expect(try await begin(TitleDraft(text: "쓰던 것", was: "옛 제목")))
        #expect(try await state() == "쓰던 것,true,false")
        #expect(try await note().contains("남의 제목"))
        try await press("Escape")
        #expect(try await state() == "남의 제목,false,false")
    }

    @Test func aTitleNotTouchedYetFollows() async throws {
        try await load(page("옛 제목"))
        #expect(try await begin())
        try await update(page("남의 제목"))
        #expect(try await state() == "남의 제목,true,false")
        #expect(try await note().isEmpty)
    }

    @Test func withoutTheRightItEnds() async throws {
        try await load(page("옛 제목"))
        #expect(try await begin())
        try await run("document.querySelector('.words').textContent = '쓰던 것'")
        try await update(page("옛 제목", canEdit: false))
        #expect(try await state() == "옛 제목,false,false")
        #expect(await waitUntil { app.asked.last == ["writing": ""] })
    }

    private func waitFor(_ wanted: String) async throws -> Bool {
        for _ in 0..<40 { if try await state() == wanted { return true }; try await Task.sleep(for: .milliseconds(25)) }
        return false
    }
}

@MainActor @Suite struct TitleSavingTests {
    let transport = FakeTransport()
    let model = AppModel()

    private func open() async throws -> (JiraCore.Issue, String) {
        transport.on("/rest/api/3/issue/AB-1", issueJSON); transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON); transport.on("PUT /rest/api/3/issue/AB-1", 204, "")
        model.connect(client(transport)); model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false })
        return (try #require(model.open?.issue), try #require(model.client?.account))
    }

    @Test func onlyTheTitleThatWasSeenIsReplaced() async throws {
        let (issue, account) = try await open()
        #expect(await model.edit(.title("새 제목", was: "요약"), of: issue, account: account))
        #expect((FakeTransport.body(try #require(transport.requests("PUT /rest/api/3/issue/AB-1").first))["fields"] as? [String: String]) == ["summary": "새 제목"])
        #expect(await !model.edit(.title("다른 제목", was: "옛 요약"), of: issue, account: account))
        #expect(model.editError("AB-1") != nil && transport.requests("PUT /rest/api/3/issue/AB-1").count == 1)
        transport.on("PUT /rest/api/3/issue/AB-1", 403, "")
        #expect(await !model.edit(.title("다른 제목", was: "요약"), of: issue, account: account))
    }

    /// The page may be gone before the answer comes.
    @Test func aSavedTitleIsNoDraftAnyMore() async throws {
        let (issue, account) = try await open(), draft = TitleDraft(text: "새 제목", was: "요약")
        model.keepTitle(draft, of: "AB-1", account: account); model.keepTitle(draft, of: "AB-1", account: "other")
        #expect(model.hasDrafts && model.titleDraft(of: "AB-1", account: account) == draft)
        transport.on("PUT /rest/api/3/issue/AB-1", 400, "{}")
        #expect(await !model.edit(.title("새 제목", was: "요약"), of: issue, account: account))
        #expect(model.titleDraft(of: "AB-1", account: account) == draft)
        transport.on("PUT /rest/api/3/issue/AB-1", 204, "")
        #expect(await model.edit(.title("새 제목", was: "요약"), of: issue, account: account))
        #expect(model.titleDraft(of: "AB-1", account: account) == nil && model.titleDraft(of: "AB-1", account: "other") == draft)
        model.keepTitle(TitleDraft(text: "요약", was: "요약"), of: "AB-1", account: "other")
        #expect(!model.hasDrafts)
    }

    @Test func theIssueIsNotReadAnewWhileItIsWritten() async throws {
        _ = try await open()
        model.isIssueInSight = { true }; model.issueLook = .distantPast; model.isWritingTitle = true
        let count = transport.requests("/rest/api/3/issue/AB-1").count
        await model.catchUp()
        #expect(transport.requests("/rest/api/3/issue/AB-1").count == count)
        model.isWritingTitle = false
        await model.catchUp()
        #expect(transport.requests("/rest/api/3/issue/AB-1").count == count + 1)
    }
}
