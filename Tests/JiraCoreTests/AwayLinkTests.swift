import Foundation
import Testing
import WebKit
@testable import JiraCore

/// Under the pointer a link that a click opens in the browser says where it leads.
@MainActor @Suite struct AwayLinkTests {
    private final class Loader: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    private let site = Site("example.atlassian.net")!
    private typealias Run = @MainActor (_ script: String, _ arguments: [String: Any]) async throws -> Any?

    private func page(_ addresses: [String], before: String = "", comment: String? = nil) -> IssuePage.Page {
        let links = before + addresses.map { "<p><a title=\"x\" href=\"\($0)\">글자</a></p>" }.joined()
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil, reporter: nil, updated: nil, description: .jira(links))
        let comments = comment.map { [Comment(id: "1", author: "박가람", created: nil, edited: false, body: .jira($0))] } ?? []
        return IssuePage.page(issue: issue, comments: CommentPage(comments: comments, total: comments.count), focus: nil, site: site)
    }

    private func open(_ page: IssuePage.Page) async throws -> Run {
        let loader = Loader(), configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 600, height: 900), configuration: configuration)
        view.navigationDelegate = loader
        await withCheckedContinuation { loader.done = $0; view.loadHTMLString(page.html, baseURL: site.url) }
        let run: Run = { try await view.callAsyncJavaScript($0, arguments: $1, contentWorld: .defaultClient) }
        _ = try await run(IssuePage.fillScript, ["bodies": page.bodies, "focus": NSNull()])
        _ = try await run(IssuePage.peopleScript, ["people": [String: Any](), "words": IssuePage.cardWords])
        return run
    }

    /// What the label says for each link, and "-" without one. Whether the link is tinted comes after it.
    private func labels(_ addresses: [String]) async throws -> [String] {
        let run = try await open(page(addresses))
        var said: [String] = []
        for index in addresses.indices {
            said.append(try #require(try await run("""
            const link = document.querySelectorAll('.body a')[index], tip = document.getElementById('person-card');
            link.dispatchEvent(new MouseEvent('mouseover', { bubbles: true, clientX: 60 }));
            await new Promise((done) => setTimeout(done, 400));
            const box = tip.getBoundingClientRect(), isOn = tip.classList.contains('on'), isTinted = link.hasAttribute('data-over');
            const isInside = box.left >= 0 && box.right <= innerWidth && box.width <= 420 && box.height < 32;
            document.body.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
            const isLeft = !tip.classList.contains('on') && !link.hasAttribute('data-over');
            return (isOn ? tip.textContent : '-') + (isTinted ? '|tinted' : '') + (isOn && !(isInside && link.title === '') ? '|misplaced' : '') + (isLeft ? '' : '|stays');
            """, ["index": index]) as? String))
        }
        return said
    }

    @Test func itSaysTheAddress() async throws {
        #expect(try await labels([
            "https://www.figma.com/design/x/Empty?node-id=1-2#top", "https://example.org/", "http://localhost:3000/a", "mailto:a@example.org",
            "https://example.org/" + String(repeating: "long/", count: 60), "https://example.atlassian.net/jira/boards/1",
        ]) == ["www.figma.com/design/x/Empty?node-id=1-2#top|tinted", "example.org|tinted", "localhost:3000/a|tinted", "a@example.org|tinted",
               "example.org/" + String(repeating: "long/", count: 60) + "|tinted", "example.atlassian.net/jira/boards/1|tinted"])
    }

    /// The name before an @ isn't the site, a look-alike shows its code, and signs that turn the writing around or can't be seen stay in code.
    @Test func itDoesNotHideWhereItLeads() async throws {
        #expect(try await labels([
            "https://github.com@example.org/a", "https://аpple.com/", "https://example.org/%ED%95%9C%EA%B8%80", "https://example.org/%E2%80%AEmoc", "https://example.org/a%20b", "https://example.org/%FF", "https://example.org/a%252Fb",
        ]) == ["example.org/a|tinted", "xn--pple-43d.com|tinted", "example.org/한글|tinted", "example.org/%E2%80%AEmoc|tinted", "example.org/a%20b|tinted", "example.org/%FF|tinted", "example.org/a%252Fb|tinted"])
    }

    @Test func filesAndTicketsHaveNone() async throws {
        #expect(try await labels(["https://example.atlassian.net/rest/api/3/attachment/content/1", "https://example.atlassian.net/secure/attachment/1/a.png", "https://example.atlassian.net/browse/AB-1", "#x", " #x"])
            == ["-", "-", "지금 보고 있는 티켓", "-", "-"])
        // These a click opens in the browser, though they look a little like the others.
        #expect(try await labels(["https://example.atlassian.net/browse/PROJECT", "https://example.atlassian.net/browse/AB-1/x", "https://example.atlassian.net/rest/api/3/myself", "https://example.atlassian.net/"])
            == ["example.atlassian.net/browse/PROJECT|tinted", "example.atlassian.net/browse/AB-1/x|tinted", "example.atlassian.net/rest/api/3/myself|tinted", "example.atlassian.net|tinted"])
    }

    @Test func aMailShowsEveryoneItGoesTo() async throws {
        #expect(try await labels(["mailto:a@example.org?bcc=b@example.net", "mailto:?to=a@example.org", "mailto:a@%D0%B0pple.com", "mailto:a@example.org?subject=x&CC=b@example.net", "mailto:", "mailto:?subject=x"])
            == ["a@example.org?bcc=b@example.net|tinted", "?to=a@example.org|tinted", "a@%D0%B0pple.com|tinted", "a@example.org?CC=b@example.net|tinted", "-", "-"])
        // However long the first is, the others are to be seen.
        let run = try await open(page(["mailto:" + String(repeating: "long.", count: 14) + "name@example.org?bcc=b@example.net"]))
        #expect(try await run("""
        const link = document.querySelector('.body a'), tip = document.getElementById('person-card');
        link.dispatchEvent(new MouseEvent('mouseover', { bubbles: true, clientX: 60 })); await new Promise((done) => setTimeout(done, 400));
        const box = tip.getBoundingClientRect(), range = document.createRange(); range.selectNodeContents(tip.lastChild);
        const parts = [...range.getClientRects()];
        return tip.classList.contains('on') && parts.length > 0 && parts.every((part) => part.width > 0 && part.left >= box.left && part.right <= box.right && part.bottom <= box.bottom);
        """, [:]) as? Bool == true)
    }

    /// Too long a name loses its beginning: the end says whose it is.
    @Test func aLongNameKeepsItsEnd() async throws {
        let run = try await open(page(["https://accounts.example.com." + String(repeating: "session.", count: 12) + "attacker.org/login"]))
        #expect(try await run("""
        const link = document.querySelector('.body a'), tip = document.getElementById('person-card');
        link.dispatchEvent(new MouseEvent('mouseover', { bubbles: true, clientX: 60 })); await new Promise((done) => setTimeout(done, 400));
        const name = tip.querySelector('b').getBoundingClientRect(), text = tip.querySelector('bdi').getBoundingClientRect(), box = tip.getBoundingClientRect();
        return [tip.classList.contains('on'), box.width <= 420, Math.abs(text.right - name.right) < 1, text.left < name.left - 100].join();
        """, [:]) as? String == "true,true,true,true")
    }

    /// When the page changes under a pointer that stands still, no address stays of a link that is gone or has moved.
    @Test func itGoesWithItsLink() async throws {
        let first = page(["https://example.org/a"], comment: "글"), run = try await open(first)
        func after(_ page: IssuePage.Page) async throws -> String? {
            _ = try await run("document.querySelector('.body a').dispatchEvent(new MouseEvent('mouseover', { bubbles: true, clientX: 60 })); await new Promise((done) => setTimeout(done, 400))", [:])
            let isOn = try await run("return document.getElementById('person-card').classList.contains('on')", [:]) as? Bool
            _ = try await run(IssuePage.updateScript, ["html": page.html, "bodies": page.bodies, "focus": NSNull(), "goes": false, "isLate": false])
            let rest = try await run("const is = [document.getElementById('person-card').classList.contains('on'), !!document.querySelector('[data-over]')].join(); document.body.dispatchEvent(new MouseEvent('mouseover', { bubbles: true })); return is", [:]) as? String
            return isOn == true ? rest : nil
        }
        // A comment below is no reason to take it away.
        #expect(try await after(page(["https://example.org/a"], comment: "다른 글")) == "true,true")
        #expect(try await after(page(["https://example.org/b"], comment: "다른 글")) == "false,false")
        // Reactions that come later to a comment above push it along, too.
        _ = try await run("document.querySelector('.body a').dispatchEvent(new MouseEvent('mouseover', { bubbles: true, clientX: 60 })); await new Promise((done) => setTimeout(done, 400)); document.querySelector('.description').style.paddingTop = '40px'", [:])
        _ = try await run(IssuePage.reactorsScript, ["lines": [Any]()])
        #expect(try await run("return document.getElementById('person-card').classList.contains('on')", [:]) as? Bool == false)
        #expect(try await after(page(["https://example.org/b"], before: "<p>앞에 온 글</p>", comment: "다른 글")) == "false,false")
    }
}
