import Foundation
import Testing
import WebKit
@testable import JiraCore

/// Runs the page in a real web view, set up as the app sets it up.
@MainActor @Suite struct FillTests {
    private final class Loader: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    /// What `expression` gives on the filled page.
    private func evaluate(_ expression: String, bodies: [String], description: String = "<p>설명</p>") async throws -> String? {
        let comments = bodies.enumerated().map { Comment(id: "\($0.offset)", author: "작성자\($0.offset)", created: nil, edited: false, body: .jira($0.element)) }
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil,
                          reporter: nil, updated: nil, description: .jira(description))
        let page = IssuePage.page(issue: issue, comments: CommentPage(comments: comments, total: comments.count), focus: nil, site: site)
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 600, height: 600), configuration: configuration)
        let loader = Loader()
        view.navigationDelegate = loader
        await withCheckedContinuation { loader.done = $0; view.loadHTMLString(page.html, baseURL: site.url) }
        _ = try await view.callAsyncJavaScript(IssuePage.fillScript, arguments: ["bodies": page.bodies, "focus": NSNull()], contentWorld: .defaultClient)
        return try await view.callAsyncJavaScript("return String(\(expression))", contentWorld: .defaultClient) as? String
    }

    @Test func anUnclosedBodyKeepsToItsPlace() async throws {
        let texts = "[...document.querySelectorAll('.comment .body')].map(e => e.textContent).join('|')"
        #expect(try await evaluate(texts, bodies: ["앞<template>", "</div></article><b>둘", "<!-- 셋", "넷"]) == "앞|둘||넷")
    }

    @Test func aBodyCantLookLikeTheApp() async throws {
        let forged = "<article class=\"comment focus\" id=\"comment-9\" style=\"position:fixed\"><header><b>대표</b></header>글</article>"
        #expect(try await evaluate("document.querySelectorAll('.comment').length + ':' + document.querySelectorAll('[style], .body [id], .body [class]:not(.sec, .in), .body header').length",
                                   bodies: [forged]) == "1:0")
    }

    @Test func aSectionStandsBesideTheOtherParts() async throws {
        let levels = "[...document.querySelectorAll('.description > .body :is(h1, h2, h3, h4)')].map((e) => e.nodeName + (e.getAttribute('aria-level') ?? '')).join()"
        #expect(try await evaluate(levels, bodies: [], description: "<h3>가</h3><p>1</p><h4>작은</h4><h3>나</h3>") == "H32,H4,H32")
        #expect(try await evaluate(levels, bodies: [], description: "<h2>가</h2><p>1</p><h3>작은</h3>") == "H2,H3")
    }

    @Test func jirasOwnHTMLHasBoxesToo() async throws {
        let html = "<p> </p>앞 <b>글</b><p></p>\n<h2><a name=\"a\"></a>가</h2>\n<p>1</p><hr>글<h3>작은</h3><p>2</p><hr>\n<h2>나</h2><p><img src=\"/images/a.png\"></p>"
        #expect(try await evaluate("document.querySelector('.description > .body').innerHTML", bodies: ["<h2>댓글</h2><p>글</p>"], description: html)
            == "<div class=\"sec\"><div class=\"in\"><span>앞 </span><b>글</b></div></div><div class=\"sec\"><h2><a></a>가</h2><div class=\"in\"><p>1</p><hr><span>글</span><h3>작은</h3><p>2</p></div></div><div class=\"sec\"><h2>나</h2><div class=\"in\"><p><img src=\"jira-image://example.atlassian.net/images/a.png\"></p></div></div>")
        #expect(try await evaluate("document.querySelectorAll('.comment .sec').length + ':' + document.querySelectorAll('.description .sec').length", bodies: ["<h2>댓글</h2><p>글</p>"], description: "") == "0:0")
        let lists = "<ul><li><a href=\"https://x.y\">가</a></li><li><p><a href=\"https://x.y\">나</a></p></li><li> <span class=\"jira-issue-macro\"><a href=\"/browse/AB-1\">다</a><span>완료</span></span></li></ul><ul><li>참고 <a href=\"https://x.y\">라</a></li></ul><ul><li><span>참고 <a href=\"https://x.y\">마</a></span></li></ul><ul><li><strong><a href=\"https://x.y\">바</a></strong></li></ul>"
        #expect(try await evaluate("[...document.querySelectorAll('.description ul')].map(e => e.className).join('|')", bodies: [], description: lists) == "links|||links")
        let tables = "<table><tr><td>1</td></tr></table><div class=\"table-wrap\"><table><tr><td>2</td></tr></table></div><blockquote><table></table></blockquote><div>글<table></table></div>"
        #expect(try await evaluate("[...document.querySelectorAll('.description table')].map(e => e.parentElement.className + e.parentElement.innerText.trim()).join('|')", bodies: [], description: tables) == "table1|table2|table|table")
        #expect(try await evaluate("document.querySelector('.description').innerText.trim()", bodies: [], description: "<p> </p>") == "설명이 없습니다.\n웹에서 본문 수정")
        #expect(try await evaluate("document.querySelectorAll('.description .empty').length", bodies: [], description: "") == "1")
    }

    @Test func keepsWhatIssuesUse() async throws {
        let html = "<h3 id=\"x\">제목</h3><table class=\"t\"><tbody><tr><td colspan=\"2\">칸</td></tr></tbody></table><img class=\"icon\" src=\"/images/a.png\" onerror=\"x()\"><script>x()</script>"
        #expect(try await evaluate("document.querySelector('.comment .body').innerHTML", bodies: [html])
            == "<h3>제목</h3><table><tbody><tr><td colspan=\"2\">칸</td></tr></tbody></table><img src=\"jira-image://example.atlassian.net/images/a.png\" class=\"icon\">")
    }

    /// The comment field stands over the page's end: it can be read above it, and a page at its end stays there.
    @Test func makesRoomForTheCommentField() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400)), loader = Loader()
        view.navigationDelegate = loader
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil,
                          reporter: nil, updated: nil, description: .jira(String(repeating: "<p>설명</p>", count: 60)))
        let page = IssuePage.page(issue: issue, comments: CommentPage(comments: [], total: 0), focus: nil, site: site)
        #expect(page.html.contains("<p class=\"empty alone\">"))
        await withCheckedContinuation { loader.done = $0; view.loadHTMLString(page.html, baseURL: site.url) }
        _ = try await view.callAsyncJavaScript(IssuePage.fillScript, arguments: ["bodies": page.bodies, "focus": NSNull()], contentWorld: .defaultClient)
        func room(_ height: Double, follows: Bool = true, seconds: Double = 0) async throws { _ = try await view.callAsyncJavaScript(IssuePage.roomScript, arguments: ["room": height, "follows": follows, "seconds": seconds], contentWorld: .defaultClient) }
        func number(_ expression: String) async throws -> Double { try #require(try await view.callAsyncJavaScript("return " + expression, contentWorld: .defaultClient) as? Double) }
        let height = "document.documentElement.scrollHeight", left = height + " - innerHeight - scrollY"
        let before = try await number(height)
        try await room(80)
        #expect(try await number(height) == before + 80)
        #expect(try await number("scrollY") == 0)
        _ = try await view.callAsyncJavaScript("scrollTo(0, \(height))", contentWorld: .defaultClient)
        try await room(140)
        #expect(try await number(left) < 2)
        #expect(try await number("innerHeight - document.querySelector('.empty').getBoundingClientRect().bottom") >= 140)
        // With time to move it is seen where it was, and the page itself is already there.
        let seen = "document.querySelector('.empty').getBoundingClientRect().bottom", moving = "roomMoves.length", was = try await number(seen)
        try await room(240, seconds: 60)
        #expect(try await number(moving) >= 2)
        var now = try await number(seen)
        #expect(abs(now - was) < 3)
        // Turned back on the way: from where it is seen, not from the end.
        try await room(140, seconds: 60)
        now = try await number(seen)
        #expect(abs(now - was) < 3)
        try await room(240); try await room(140)
        now = try await number(seen)
        #expect(try await number(moving) == 0)
        #expect(abs(now - was) < 2)
        // All in sight: its start is its end too. Only a page that has just come stays at its start.
        _ = try await view.callAsyncJavaScript("for (const p of [...document.querySelectorAll('.body p')].slice(1)) p.remove(); scrollTo(0, 0)", contentWorld: .defaultClient)
        try await room(60, follows: false)
        #expect(try await number("scrollY") == 0)
        #expect(try await number(height + " - innerHeight") < 40)
        try await room(300)
        #expect(try await number("innerHeight - document.querySelector('.empty').getBoundingClientRect().bottom") >= 300)
    }
}
