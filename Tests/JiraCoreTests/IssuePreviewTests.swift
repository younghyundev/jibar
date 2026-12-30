import Foundation
import Testing
import WebKit
@testable import JiraCore

@MainActor @Suite struct IssuePreviewTests {
    private let transport = FakeTransport(), model = AppModel()
    private static let path = "/rest/api/3/issue/AB-2"
    nonisolated private static let answer = #"""
    {"key":"AB-2","fields":{"summary":"정렬 <기준>","status":{"name":"작업 중","statusCategory":{"key":"indeterminate"}},"duedate":"2026-12-28",
    "assignee":{"accountId":"p","displayName":"박가람","avatarUrls":{"48x48":"https://a.atl-paas.net/p/48"}},"parent":{"key":"AB-9","fields":{"summary":"위"}},
    "description":{"type":"doc","content":[{"type":"heading","attrs":{"level":2},"content":[{"type":"text","text":"배경"}]},{"type":"paragraph","content":[{"type":"text","text":"올린 순서와"}]},{"type":"paragraph","content":[{"type":"text","text":"이름 순서"}]}]}}}
    """#

    @Test func tellsWhatACardShows() throws {
        let object = try #require(JSONSerialization.jsonObject(with: Data(Self.answer.utf8)) as? [String: Any])
        let today = try #require(JiraDay.date("2026-12-30")), card = try #require(IssuePreview(object)).card(site: site, today: today)
        #expect(card["url"] as? String == "https://example.atlassian.net/browse/AB-2" && card["title"] as? String == "정렬 <기준>" && card["above"] as? String == "AB-9 위")
        #expect(card["status"] as? String == "작업 중" && card["color"] as? String == "blue" && card["name"] as? String == "박가람" && card["excerpt"] as? String == "올린 순서와 이름 순서")
        #expect(card["due"] as? String == localized("\(2)일 지남") && card["isLate"] as? Bool == true)
        // Nothing but the key. A day that has passed says nothing about what is done.
        let bare = try #require(IssuePreview(["key": "AB-3", "fields": ["duedate": "2026-12-28", "assignee": NSNull(), "description": NSNull(), "status": ["name": "완료", "statusCategory": ["key": "done"]]]])).card(site: site, today: today)
        #expect(bare["title"] as? String == "AB-3" && bare["isNobody"] as? Bool == true && bare["due"] as? String == "" && bare["excerpt"] as? String == "" && bare["above"] as? String == "")
    }

    @Test func asksOnceInAWhile() async {
        transport.on(Self.path, Self.answer); transport.on("/rest/api/3/issue/AB-4", 429, "{}")
        #expect(await model.preview(of: "AB-2") == nil)
        model.connect(client(transport))
        for _ in 0..<2 { #expect(await model.preview(of: "AB-2")?.excerpt == "올린 순서와 이름 순서") }
        #expect(transport.requests(Self.path).count == 1)
        // One that isn't there isn't asked for again either. Then Jira wants to be left alone; what is known still shows.
        for key in ["AB-3", "AB-4"] {
            for _ in 0..<2 { #expect(await model.preview(of: key) == nil) }
            #expect(transport.requests("/rest/api/3/issue/\(key)").count == 1)
        }
        #expect(await model.preview(of: "AB-5") == nil && transport.requests("/rest/api/3/issue/AB-5").isEmpty)
        #expect(await model.preview(of: "AB-2") != nil)
    }

    @Test func oneRequestForThoseWhoAskMeanwhile() async {
        transport.on(Self.path) { _ in Thread.sleep(forTimeInterval: 0.1); return (200, Self.answer) }
        model.connect(client(transport))
        async let first = model.preview(of: "AB-2"), second = model.preview(of: "AB-2")
        let both = await (first, second)
        #expect(both.0 != nil && both.0 == both.1 && transport.requests(Self.path).count == 1)
    }

    @Test func anotherAccountDoesntGetTheAnswer() async {
        transport.on(Self.path) { _ in Thread.sleep(forTimeInterval: 0.1); return (200, Self.answer) }
        model.connect(client(transport))
        async let late = model.preview(of: "AB-2")
        try? await Task.sleep(for: .milliseconds(30))
        let other = FakeTransport()
        model.connect(client(other, email: "x@y.z"))
        #expect(await late == nil)
        #expect(await model.preview(of: "AB-2") == nil && other.requests(Self.path).count == 1)
    }

    @Test func notForTheOpenIssue() async {
        transport.on("/rest/api/3/issue/AB-1", issueJSON)
        model.connect(client(transport)); model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false })
        let count = transport.requests("/rest/api/3/issue/AB-1").count
        #expect(await model.preview(of: "AB-1") == nil && transport.requests("/rest/api/3/issue/AB-1").count == count)
    }

    // MARK: The page

    private final class Loader: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
        var done: CheckedContinuation<Void, Never>?
        var asked: [[String: String]] = []
        var card: [String: Any] = [:]
        var delay = 0.0
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
            let body = message.body as? [String: String] ?? [:]
            asked.append(body)
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            if body["copy"] != nil { return (true, nil) }
            return (body["issue"]?.hasSuffix("2") == true ? card : NSNull(), nil)
        }
    }

    @Test func theCardStaysForThePointer() async throws {
        let object = try #require(JSONSerialization.jsonObject(with: Data(Self.answer.utf8)) as? [String: Any]), loader = Loader()
        loader.card = try #require(IssuePreview(object)).card(site: site)
        let links = #"<p><a href="https://example.atlassian.net/browse/AB-2">하나</a> <a href="https://example.atlassian.net/browse/AB-3">둘</a> <a href="https://example.com/browse/AB-2">셋</a> <a href="https://example.atlassian.net/browse/AB-22">넷</a></p>"#
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil, reporter: nil, updated: nil, description: .jira(links))
        let page = IssuePage.page(issue: issue, comments: CommentPage(comments: [], total: 0), focus: nil, site: site), configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.userContentController.addScriptMessageHandler(loader, contentWorld: .defaultClient, name: IssuePage.cardHandler)
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 600, height: 600), configuration: configuration)
        view.navigationDelegate = loader
        await withCheckedContinuation { loader.done = $0; view.loadHTMLString(page.html, baseURL: site.url) }
        func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> String? { try await view.callAsyncJavaScript(script, arguments: arguments, contentWorld: .defaultClient) as? String }
        _ = try await run(IssuePage.fillScript, ["bodies": page.bodies, "focus": NSNull()])
        _ = try await run(IssuePage.peopleScript, ["people": [String: Any](), "words": IssuePage.cardWords])
        func over(_ selector: String, wait: Int) async throws -> String? {
            try await run("""
            document.querySelector(selector).dispatchEvent(new MouseEvent('mouseover', { bubbles: true, clientX: 60 }));
            await new Promise((done) => setTimeout(done, wait));
            const pop = document.getElementById('issue-card'), box = pop.getBoundingClientRect();
            return [pop.classList.contains('on'), box.left >= 0 && box.right <= innerWidth && box.top >= 0 && box.bottom <= innerHeight].join();
            """, ["selector": selector, "wait": wait])
        }
        #expect(try await over(".body a", wait: 700) == "true,true")
        #expect(try await run("return ['.over-title', '.name', '.status', '.key', '.whose', '.text'].map((name) => document.querySelector('#issue-card ' + name).textContent).join('|')") == "AB-9 위|정렬 <기준>|작업 중|AB-2|박가람|올린 순서와 이름 순서")
        // Right on to another link. The end of the first card isn't that of the second.
        #expect(try await over(".body a:last-child", wait: 900) == "true,true" && loader.asked.count == 2)
        #expect(try await over(".body a", wait: 900) == "true,true" && loader.asked.count == 3)
        loader.asked = [["issue": "https://example.atlassian.net/browse/AB-2"]]
        // The pointer passes over the page on its way to the card, and copies there.
        _ = try await over("h1", wait: 50)
        #expect(try await over("#issue-card .name", wait: 400) == "true,true")
        #expect(try await run("const copy = document.querySelector('#issue-card button'); copy.dispatchEvent(new MouseEvent('mousedown', { bubbles: true })); copy.click(); await new Promise((done) => setTimeout(done, 100)); return String(copy.classList.contains('done') && document.getElementById('issue-card').classList.contains('on'))") == "true")
        #expect(loader.asked == [["issue": "https://example.atlassian.net/browse/AB-2"], ["copy": "https://example.atlassian.net/browse/AB-2"]])
        #expect(try await over("h1", wait: 400)?.hasPrefix("false") == true)
        // On to the card over a link that stands between, and back to that one.
        loader.asked = []
        _ = try await over(".body a", wait: 700); _ = try await over(".body a:last-child", wait: 60); _ = try await over("#issue-card .name", wait: 500)
        #expect(loader.asked.count == 1)
        #expect(try await over(".body a:last-child", wait: 700) == "true,true" && loader.asked.count == 2)
        _ = try await over("h1", wait: 400); loader.asked = [[:], [:]]
        // One Jira doesn't show, and one of another site, which isn't asked for.
        #expect(try await over(".body a + a", wait: 700)?.hasPrefix("false") == true && loader.asked.count == 3)
        #expect(try await over(".body a:nth-child(3)", wait: 700)?.hasPrefix("false") == true && loader.asked.count == 3)
        // Gone before it asks, and before the answer comes.
        _ = try await over(".body a", wait: 100); _ = try await over("h1", wait: 600)
        #expect(loader.asked.count == 3)
        loader.delay = 0.3
        _ = try await over(".body a", wait: 550)
        #expect(loader.asked.count == 4)
        #expect(try await over("h1", wait: 500)?.hasPrefix("false") == true)
        // The button to open is there still when it is let go.
        loader.delay = 0; _ = try await over(".body a", wait: 700)
        #expect(try await run("document.querySelector('#issue-card a').dispatchEvent(new MouseEvent('mousedown', { bubbles: true })); return String(document.getElementById('issue-card').classList.contains('on'))") == "true")
    }
}
