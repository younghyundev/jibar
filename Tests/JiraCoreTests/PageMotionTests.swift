import AppKit
import Foundation
import Testing
import WebKit
@testable import JiraCore

/// The parts of the page that come or move after it is there, in a real web view.
@MainActor @Suite struct PageMotionTests {
    private final class Loader: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    /// As on this Mac: with "동작 줄이기" nothing moves, and all is where it ends at once.
    private let moves = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    private func hit(_ key: String, _ status: String = "대기", _ category: String = "new", summary: String = "제목") -> Hit {
        Hit(key: key, summary: summary, type: nil, status: status, statusCategory: category, updated: nil)
    }

    private func html(parent: Hit? = nil, links: [LinkGroup] = [], children: [Hit] = [], description: String = "<p>설명</p>") -> String {
        var issue = Issue(key: "AB-1", summary: "이 티켓", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil,
                          reporter: nil, updated: nil, description: .jira(description))
        issue.details.parent = parent; issue.details.links = links
        return IssuePage.page(issue: issue, children: children, comments: CommentPage(comments: [], total: 0), focus: nil, site: site).html
    }

    private func view(_ html: String, width: CGFloat = 800) async throws -> WKWebView {
        let view = WKWebView(frame: .init(x: 0, y: 0, width: width, height: 600)), loader = Loader()
        view.navigationDelegate = loader
        await withCheckedContinuation { loader.done = $0; view.loadHTMLString(html, baseURL: site.url) }
        try await run(IssuePage.fillScript, ["bodies": ["<p>설명</p>"], "focus": NSNull()], in: view)
        return view
    }

    private func run(_ script: String, _ arguments: [String: Any], in view: WKWebView) async throws {
        _ = try await view.callAsyncJavaScript(script, arguments: arguments, contentWorld: .defaultClient)
    }

    private func value(_ expression: String, in view: WKWebView) async throws -> String? {
        try await view.callAsyncJavaScript("return String(\(expression))", contentWorld: .defaultClient) as? String
    }

    @Test func theParentStandsOverTheTitle() {
        let shown = html(parent: hit("AB-9", "작업 중", "indeterminate", summary: "<위>"))
        #expect(shown.contains(#"<a class="above" href="https://example.atlassian.net/browse/AB-9" title="AB-9 &lt;위&gt;" aria-label="상위 항목 AB-9 &lt;위&gt;, 작업 중"><b>&lt;위&gt;</b><small>AB-9</small><span class="status blue">작업 중</span></a><h1 class="title">이 티켓</h1>"#))
        #expect(!html().contains("class=\"above\""))
        // One this account may not see has a key at most.
        #expect(html(parent: hit("AB-9", "", summary: "")).contains(#"<b>AB-9</b></a><h1"#))
    }

    @Test func theColumnsOfBothListsAreAsWide() async throws {
        let links = [LinkGroup(name: "관련된 일", issues: [hit("AB-12345", "아주 긴 상태 이름")])]
        let view = try await view(html(links: links, children: [hit("AB-2", "완료", "done")]))
        let widths = "['status', 'key'].map((name) => new Set([...document.querySelectorAll('.linked .' + name)].map((node) => Math.round(node.getBoundingClientRect().width))).size).join()"
        #expect(try await value(widths, in: view) == "1,1")
        // Also when the children come later, and with a longer status than any so far.
        try await run(IssuePage.childrenScript, ["html": IssuePage.childList([hit("AB-3", "그보다도 더 긴 상태")], site: site), "focus": NSNull()], in: view)
        #expect(try await value(widths, in: view) == "1,1")
    }

    /// Neither a page that begins narrow, without the keys, nor a list whose issues have no status.
    @Test func theColumnsAreAsWideWhateverTheyShow() async throws {
        let narrow = try await view(html(links: [LinkGroup(name: "관련된 일", issues: [hit("AB-12345")])], children: [hit("AB-2")]), width: 420)
        narrow.setFrameSize(.init(width: 800, height: 600))
        #expect(try await value("innerWidth + ':' + new Set([...document.querySelectorAll('.linked .key')].map((node) => Math.round(node.getBoundingClientRect().width))).size", in: narrow) == "800:1")
        let hidden = try await view(html(links: [LinkGroup(name: "관련된 일", issues: [hit("AB-3", "")])], children: [hit("AB-2")]))
        #expect(try await value("new Set([...document.querySelectorAll('.linked .key')].map((node) => Math.round(node.getBoundingClientRect().right))).size", in: hidden) == "1")
    }

    /// Those shown at last count too, and nothing moves while something further down is read.
    @Test func whatIsReadStaysWhereItIs() async throws {
        let links = [LinkGroup(name: "관련된 일", issues: [hit("AB-3")])], many = (2...9).map { hit("AB-\($0)", $0 == 9 ? "아주 긴 상태 이름" : "대기") }
        let view = try await view(html(links: links, children: many))
        try await run(IssuePage.showAllScript, ["id": "child-list"], in: view)
        #expect(try await value("new Set([...document.querySelectorAll('.linked .status')].map((node) => Math.round(node.getBoundingClientRect().width))).size", in: view) == "1")
        let long = try await self.view(html(links: links, description: "<p>설명</p>"))
        _ = try await long.callAsyncJavaScript("document.body.style.minHeight = '3000px'; scrollTo(0, 20)", contentWorld: .defaultClient)
        let top = "Math.round(document.querySelector('#link-list li').getBoundingClientRect().top)", before = try await value(top, in: long)
        try await run(IssuePage.childrenScript, ["html": IssuePage.childList(many, site: site), "focus": NSNull()], in: long)
        #expect(try await value(top, in: long) == before)
        #expect(try await value("document.getAnimations().length", in: long) == "0")
    }

    @Test func aListUnfoldsToItsWholeHeight() async throws {
        let view = try await view(html(children: (2...9).map { hit("AB-\($0)") }))
        try await run(IssuePage.showAllScript, ["id": "child-list"], in: view)
        // Time stands still in a view that no window shows.
        #expect(try await value("document.getAnimations().length", in: view) == (moves ? "4" : "0"))
        // No jump at the end.
        let jump = try await view.callAsyncJavaScript("""
        const all = document.getAnimations(), list = document.getElementById('child-list');
        for (const a of all) { a.pause(); a.currentTime = 279.9; }
        const last = list.offsetHeight; for (const a of all) a.finish(); return Math.abs(last - list.offsetHeight)
        """, contentWorld: .defaultClient) as? Double
        #expect((jump ?? 9) <= 1)
        #expect(try await value("[...document.querySelectorAll('#child-list li')].filter((li) => li.offsetHeight).length + ':' + document.getElementById('child-list').getAttribute('style')", in: view) == "8:null")
    }

    @Test func whatComesLateEndsWhereItWouldStand() async throws {
        for description in ["<p>설명</p>", ""] { try await comesLate(over: description) }
    }

    private func comesLate(over description: String) async throws {
        let view = try await view(html(description: description)), top = "document.getElementById('children').nextElementSibling.getBoundingClientRect().top"
        try await run(IssuePage.childrenScript, ["html": IssuePage.childList([hit("AB-2")], site: site), "focus": NSNull()], in: view)
        // At the last moment of the movement and after it the text is in one place, so it doesn't jump.
        let gap = try await view.callAsyncJavaScript("""
        const all = document.getAnimations(), at = () => \(top);
        for (const a of all) { a.pause(); a.currentTime = 349.9; }
        const last = at(); for (const a of all) a.finish(); return [all.length, Math.abs(last - at())]
        """, contentWorld: .defaultClient) as? [Double]
        #expect(gap?.first == (moves ? 2 : 0) && (gap?.last ?? 9) < 0.6)
        // The names come once; the same ones again don't move.
        try await run(IssuePage.assigneesScript, ["people": IssuePage.assignees(["AB-2": .person("이름")])], in: view)
        #expect(try await value("document.querySelector('.who').textContent + document.querySelector('.who').getAnimations().length", in: view) == (moves ? "이이름1" : "이이름0"))
        _ = try await view.callAsyncJavaScript("for (const a of document.getAnimations()) a.finish()", contentWorld: .defaultClient)
        try await run(IssuePage.assigneesScript, ["people": IssuePage.assignees(["AB-2": .nobody])], in: view)
        #expect(try await value("document.querySelector('.who').getAnimations().length", in: view) == "0")
    }

    // MARK: A later page in the place of the one there

    /// One with files only has no bubble to move.
    @Test func aNewCommentWithoutABubbleComesInToo() async throws {
        let one = comment("1", "하나"), view = try await view(page([one]))
        let file = SlackNote(files: [.init(name: "a.png", address: "https://demo.slack.com/files/U1/F1/a.png")])
        let bare = Comment(id: "2", author: "박가람", created: nil, edited: false, body: RichText(html: "", isBuilt: true, slack: file))
        try await update(view, to: page([one, bare], focus: "2"), focus: "2", goes: true)
        #expect(try await value(same, in: view) == "text=,comment-1=,comment-2!")
        #expect(try await value("document.querySelectorAll('#comment-2 .sent-file').length + ':' + document.querySelectorAll('#comment-2 .body').length + ':' + document.querySelector('#comment-2').getAnimations().length", in: view) == (moves ? "1:0:1" : "1:0:0"))
    }

    private func comment(_ id: String, _ text: String, by author: String = "박가람") -> JiraCore.Comment {
        Comment(id: id, author: author, created: Date(timeIntervalSince1970: 1_700_000_000), edited: false, body: .jira("<p>\(text)</p>"))
    }

    private func page(_ comments: [JiraCore.Comment], links: [LinkGroup] = [], description: String = "<p>설명</p>", focus: String? = nil, now: Date = .now) -> IssuePage.Page {
        var issue = Issue(key: "AB-1", summary: "이 티켓", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil,
                          reporter: nil, updated: nil, description: .jira(description))
        issue.details.links = links
        return IssuePage.page(issue: issue, comments: CommentPage(comments: comments, total: comments.count), focus: focus, site: site, now: now)
    }

    private func view(_ page: IssuePage.Page) async throws -> WKWebView {
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 800, height: 400)), loader = Loader()
        view.navigationDelegate = loader
        await withCheckedContinuation { loader.done = $0; view.loadHTMLString(page.html, baseURL: site.url) }
        try await run(IssuePage.fillScript, ["bodies": page.bodies, "focus": NSNull()], in: view)
        // To know the same ones again.
        try await run("for (const node of document.querySelectorAll('.comment, .description')) node.was = true", [:], in: view)
        return view
    }

    private func update(_ view: WKWebView, to page: IssuePage.Page, focus: String? = nil, goes: Bool = false, isLate: Bool = false) async throws {
        try await run(IssuePage.updateScript, ["html": page.html, "bodies": page.bodies, "focus": focus ?? NSNull(), "goes": goes, "isLate": isLate], in: view)
    }

    private let same = "[...document.querySelectorAll('.comment, .description')].map((node) => (node.id || 'text') + (node.was ? '=' : '!')).join()"

    @Test func onlyWhatHasChangedIsReplaced() async throws {
        let view = try await view(page([comment("1", "하나"), comment("2", "둘"), comment("3", "셋")]))
        try await run(IssuePage.reactorsScript, ["lines": IssuePage.reactorLines(["2": [Reactor(name: "이하늘")]])], in: view)
        try await update(view, to: page([comment("1", "하나"), comment("2", "둘 고침"), comment("4", "넷 <script>x</script><b onclick='x'>굵게</b>")]))
        #expect(try await value(same, in: view) == "text=,comment-1=,comment-2!,comment-4!")
        #expect(try await value("[...document.querySelectorAll('.comment .body')].map((node) => node.textContent.trim()).join('|')", in: view) == "하나|둘 고침|넷 굵게")
        #expect(try await value("document.querySelectorAll('.comment script, .comment [onclick]').length + ':' + document.querySelectorAll('#comment-2 .reactors').length + ':' + document.querySelector('.part span').textContent", in: view) == "0:1:3")
        // The new one alone comes in; the changed one is where it was.
        #expect(try await value("[...document.querySelectorAll('.comment')].map((node) => node.getAnimations().length).join()", in: view) == (moves ? "0,0,1" : "0,0,0"))
    }

    /// The words beside the days change, the comments under them don't; a reply that says its day is made anew with those who reacted.
    @Test func midnightChangesOnlyTheWords() async throws {
        let calendar = Calendar.current, noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!, day = 86400.0
        func said(_ id: String, _ days: Double, to parent: String? = nil) -> JiraCore.Comment {
            JiraCore.Comment(id: id, author: "가", created: noon.addingTimeInterval(days * day), edited: false, body: .jira("<p>\(id)</p>"), parentID: parent)
        }
        let some = [said("1", -5), said("2", 0, to: "1"), said("3", -1), said("4", 0)], view = try await view(page(some, now: noon))
        try await run(IssuePage.reactorsScript, ["lines": IssuePage.reactorLines(["2": [Reactor(name: "이하늘")]])], in: view)
        let days = "[...document.querySelectorAll('.day')].map((node) => node.textContent.split(' ')[0] + '>' + node.nextElementSibling.querySelector('.comment').id).join()"
        #expect(try await value(days, in: view) == "12월>comment-1,어제>comment-3,오늘>comment-4")
        _ = try await view.callAsyncJavaScript("scrollTo(0, 60)", contentWorld: .defaultClient)
        try await update(view, to: page(some, now: noon.addingTimeInterval(day)))
        #expect(try await value(days, in: view) == "12월>comment-1,12월>comment-3,어제>comment-4")
        #expect(try await value(same, in: view) == "text=,comment-1=,comment-2!,comment-3=,comment-4=")
        #expect(try await value("document.querySelector('#comment-2 time').textContent + document.querySelectorAll('#comment-2 .reactors').length + ':' + Math.round(scrollY)", in: view) == "어제 오후 12:001:60")
    }

    /// Text that is selected and a link that has the keyboard stay so, also the second with one address.
    @Test func whatStaysIsNotEvenMoved() async throws {
        let link = "<a href=\"https://example.atlassian.net/browse/AB-7\">AB-7</a>"
        var answer = comment("5", "답"); answer.parentID = "1"
        let some = [comment("1", "하나 " + link), comment("2", "둘 " + link), comment("3", "셋")], view = try await view(page(some))
        _ = try await view.callAsyncJavaScript("document.querySelector('#comment-2 .body a').focus(); getSelection().selectAllChildren(document.querySelector('#comment-2 .body'))", contentWorld: .defaultClient)
        try await update(view, to: page([some[0], some[1], comment("4", "넷"), answer]))
        #expect(try await value("getSelection().toString().trim() + ':' + document.activeElement.closest('.comment').id", in: view) == "둘 AB-7:comment-2")
        #expect(try await value(same, in: view) == "text=,comment-1=,comment-5!,comment-2=,comment-4!")
        #expect(try await value("document.querySelectorAll('.thread').length + ':' + document.querySelectorAll('.replies #comment-5').length", in: view) == "3:1")
        // The answer goes again, and a new thread comes to stand before the others.
        try await update(view, to: page([comment("0", "영")] + some))
        #expect(try await value(same, in: view) == "text=,comment-0!,comment-1=,comment-2=,comment-3!")
        #expect(try await value("document.querySelectorAll('.replies').length", in: view) == "0")
        try await update(view, to: page([]))
        #expect(try await value("document.querySelectorAll('.comment, .day, .thread').length + ':' + document.querySelectorAll('body > .empty').length", in: view) == "0:1")
    }

    @Test func whatIsReadOfTheDescriptionStaysToo() async throws {
        let text = (1...30).map { "<p>문단 \($0 % 7)</p>" }.joined(), top = "Math.round(document.querySelectorAll('.in > p')[14].getBoundingClientRect().top)"
        let view = try await view(page([], links: [LinkGroup(name: "관련된 일", issues: [hit("AB-3")])], description: text))
        _ = try await view.callAsyncJavaScript("scrollBy(0, document.querySelectorAll('.in > p')[14].getBoundingClientRect().top - 5)", contentWorld: .defaultClient)
        let before = try await value(top, in: view)
        try await update(view, to: page([], links: [LinkGroup(name: "관련된 일", issues: (3...6).map { hit("AB-\($0)") })], description: text))
        #expect(try await value(top, in: view) == before)
        // At the top it stays at the top.
        _ = try await view.callAsyncJavaScript("scrollTo(0, 0)", contentWorld: .defaultClient)
        try await update(view, to: page([], links: [LinkGroup(name: "막는 일", issues: [hit("AB-9")])], description: text))
        #expect(try await value("scrollY", in: view) == "0")
    }

    /// The first one in sight is deleted: the next stays where it is.
    @Test func whatIsReadStaysWhenTheOneAboveGoes() async throws {
        let many = (1...30).map { comment("\($0)", "댓글 \($0)") }, view = try await view(page(many)), top = "Math.round(document.getElementById('comment-13').getBoundingClientRect().top)"
        _ = try await view.callAsyncJavaScript("scrollBy(0, document.getElementById('comment-12').getBoundingClientRect().top + 5)", contentWorld: .defaultClient)
        let before = try await value(top, in: view)
        try await update(view, to: page(many.filter { $0.id != "12" }))
        #expect(try await value(top, in: view) == before)
    }

    @Test func aNewDescriptionKeepsWhatCameLater() async throws {
        let links = [LinkGroup(name: "관련된 일", issues: [hit("AB-3")])]
        let view = try await view(page([comment("1", "하나")], links: links))
        try await run(IssuePage.childrenScript, ["html": IssuePage.childList((4...12).map { hit("AB-\($0)") }, site: site), "focus": NSNull()], in: view)
        try await run(IssuePage.assigneesScript, ["people": IssuePage.assignees(["AB-3": .person("이하늘"), "AB-4": .person("최바다")])], in: view)
        try await run(IssuePage.showAllScript, ["id": "child-list"], in: view)
        try await update(view, to: page([comment("1", "하나")], links: [LinkGroup(name: "관련된 일", issues: [hit("AB-3", "완료", "done")])], description: "<h2>새</h2><p>글</p>"), isLate: true)
        #expect(try await value(same, in: view) == "text!,comment-1=")
        #expect(try await value("[...document.querySelectorAll('.who')].map((node) => node.textContent).join('') + ':' + document.querySelectorAll('#children li').length + ':' + !!document.querySelector('ul.all') + ':' + document.querySelectorAll('.sec').length + ':' + document.querySelector('#link-list .status').textContent", in: view) == "최최바다이이하늘:10:true:1:완료")
        #expect(try await value("document.querySelector('#link-list a').getAttribute('aria-label')", in: view) == "관련된 일, 제목, AB-3, 완료, 담당자 이하늘")
        // One of them is linked now as well, twice: each line has the name.
        let twice = [LinkGroup(name: "관련된 일", issues: [hit("AB-4")]), LinkGroup(name: "막는 일", issues: [hit("AB-4")])]
        try await update(view, to: page([comment("1", "하나")], links: twice), isLate: true)
        #expect(try await value("[...document.querySelectorAll('a[data-key=AB-4] .who')].map((node) => node.textContent).join() + ':' + document.querySelectorAll('.linked a[data-key]:not(:has(.who))').length", in: view) == "최최바다,최최바다,최최바다:0")
        // There are none any more, though nothing else has changed.
        try await update(view, to: page([comment("1", "하나 고침")], links: twice))
        #expect(try await value("document.querySelectorAll('#children li').length + ':' + document.querySelectorAll('#link-list li').length", in: view) == "0:2")
    }

    @Test func aCommentOfOnesOwnFliesUpFromTheField() async throws {
        let many = (1...20).map { comment("\($0)", "댓글 \($0)") }
        let view = try await view(page(many))
        let sent = page(many + [comment("99", "보낸 글")], focus: "99")
        try await update(view, to: sent, focus: "99", goes: true)
        let start = try await view.callAsyncJavaScript("""
        const all = document.getAnimations(), body = document.querySelector('#comment-99 .body'), at = () => body.getBoundingClientRect();
        for (const a of all) { a.pause(); a.currentTime = 0; }
        const first = at(); for (const a of all) a.finish(); const last = at();
        return [all.length, first.left, first.top - innerHeight, last.left, last.top < innerHeight && last.bottom > 0 ? 1 : 0]
        """, contentWorld: .defaultClient) as? [Double] ?? []
        #expect(start.count == 5 && start[4] == 1)
        if moves { #expect(start[0] == 4 && abs(start[1] - 24) < 1 && abs(start[2]) < 1 && start[3] > 40) } else { #expect(start[0] == 0) }
        // Read again, it is no news any more, and the page doesn't go there again.
        _ = try await view.callAsyncJavaScript("scrollTo(0, 0)", contentWorld: .defaultClient)
        try await update(view, to: page(many + [comment("99", "보낸 글"), comment("100", "답")], focus: "99"), focus: "99")
        #expect(try await value("scrollY + ':' + document.querySelector('#comment-99').getAnimations({ subtree: true }).length", in: view) == "0:0")
    }

    @Test func whatIsReadStaysWhenCommentsCome() async throws {
        let many = (1...30).map { comment("\($0)", "댓글 \($0)") }, top = "Math.round(document.getElementById('comment-12').getBoundingClientRect().top)"
        let view = try await view(page(many))
        _ = try await view.callAsyncJavaScript("scrollBy(0, document.getElementById('comment-12').getBoundingClientRect().top - 5)", contentWorld: .defaultClient)
        let before = try await value(top, in: view)
        // Longer above it, one less, and a new one far below.
        try await update(view, to: page([comment("1", "길게<br>길게<br>길게")] + many.dropFirst(2) + [comment("31", "새 글")]))
        #expect(try await value(top, in: view) == before)
        // At the end the page goes along.
        _ = try await view.callAsyncJavaScript("scrollTo(0, 99999)", contentWorld: .defaultClient)
        try await update(view, to: page([comment("1", "길게<br>길게<br>길게")] + many.dropFirst(2) + [comment("31", "새 글"), comment("32", "또")]))
        let meets = try await view.callAsyncJavaScript("""
        const [one, two] = ['31', '32'].map((id) => document.getElementById('comment-' + id));
        const apart = () => two.getBoundingClientRect().top - one.getBoundingClientRect().bottom, all = document.getAnimations();
        for (const a of all) { a.pause(); a.currentTime = 0; }
        const first = apart(); for (const a of all) a.finish();
        return [first >= apart() ? 1 : 0, two.getBoundingClientRect().bottom <= innerHeight ? 1 : 0]
        """, contentWorld: .defaultClient) as? [Double]
        #expect(meets == [1, 1])
    }
}
