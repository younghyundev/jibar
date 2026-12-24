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
    private func evaluate(_ expression: String, bodies: [String]) async throws -> String? {
        let comments = bodies.enumerated().map { Comment(id: "\($0.offset)", author: "작성자\($0.offset)", created: nil, edited: false, body: .jira($0.element)) }
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil,
                          reporter: nil, updated: nil, description: .jira("<p>설명</p>"))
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
        #expect(try await evaluate("document.querySelectorAll('.comment').length + ':' + document.querySelectorAll('[style], .body [id], .body [class], .body header').length",
                                   bodies: [forged]) == "1:0")
    }

    @Test func keepsWhatIssuesUse() async throws {
        let html = "<h3 id=\"x\">제목</h3><table class=\"t\"><tbody><tr><td colspan=\"2\">칸</td></tr></tbody></table><img class=\"icon\" src=\"/images/a.png\" onerror=\"x()\"><script>x()</script>"
        #expect(try await evaluate("document.querySelector('.comment .body').innerHTML", bodies: [html])
            == "<h3>제목</h3><table><tbody><tr><td colspan=\"2\">칸</td></tr></tbody></table><img src=\"jira-image://example.atlassian.net/images/a.png\" class=\"icon\">")
    }
}
