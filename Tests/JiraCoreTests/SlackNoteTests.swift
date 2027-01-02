import Foundation
import Testing
import WebKit
@testable import JiraCore

/// Comments as Slack's Jira app writes them.
@Suite struct SlackNoteTests {
    private let site = Site("example.atlassian.net")!
    private static let bold = #","marks":[{"type":"strong"}]"#
    private static let title = #"{"type":"paragraph","content":[{"type":"text","text":"Attachments"\#(bold)}]}"#

    private static func text(_ text: String, _ marks: String = "") -> String { #"{"type":"text","text":"\#(text)"\#(marks)}"# }
    private static func link(_ address: String) -> String { #","marks":[{"type":"link","attrs":{"href":"\#(address)"}}]"# }
    private static func paragraph(_ inline: String...) -> String { #"{"type":"paragraph","content":[\#(inline.joined(separator: ","))]}"# }
    private static func sent(_ words: String = "다음을 사용하여 보냄", _ app: String = "@Claude", _ marks: String = link("https://demo.slack.com/team/U1")) -> String { [text(words, bold), text(" "), text(app, marks)].joined(separator: ",") }
    private static func files(_ addresses: String...) -> String {
        #"{"type":"bulletList","content":[\#(addresses.map { #"{"type":"listItem","content":[{"type":"paragraph","content":[{"type":"inlineCard","attrs":{"url":"\#($0)"}}]}]}"# }.joined(separator: ","))]}"#
    }
    private static let file = "https://demo.slack.com/files/U1/F1/%ED%99%94%EB%A9%B4%20%3Cb%3E.png"

    private func document(_ blocks: String...) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(#"{"type":"doc","version":1,"content":[\#(blocks.joined(separator: ","))]}"#.utf8)) as? [String: Any])
    }

    private func page(_ body: RichText) -> String {
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil, reporter: nil, updated: nil, description: .jira(""))
        let comment = Comment(id: "7", author: "박가람", created: nil, edited: false, body: body)
        let html = IssuePage.page(issue: issue, comments: CommentPage(comments: [comment], total: 1), focus: nil, site: site).html
        return String(html[html.range(of: "<article")!.lowerBound..<html.range(of: "</article>")!.lowerBound])
    }

    @Test(arguments: [("다음을 사용하여 보냄", "@Claude", link("https://demo.slack.com/team/U1"), "Claude"), ("Sent using", "@내 <앱>", link("https://slack.com/team/U1"), "내 <앱>"), ("Sent using", "@user-U0AB12", bold, "")])
    func theAppGoesFromTheTextToTheName(words: String, app: String, marks: String, name: String) throws {
        let body = RichText.make(document: try document(Self.paragraph(Self.text("봤어요. "), Self.sent(words, app, marks))), rendered: nil, site: site)
        #expect(body.html == "<p>봤어요.</p>" && body.slack == SlackNote(app: name))
        let shown = HTML.escape(name)
        #expect(page(body).contains(name.isEmpty ? #"</b><span class="via" title="앱으로 보냄">앱</span>"# : "</b><span class=\"via\" title=\"\(shown) 앱으로 보냄\">\(shown)</span>"))
    }

    @Test func filesGoBelowTheText() throws {
        let body = RichText.make(document: try document(Self.paragraph(Self.text("화면"), Self.sent()), Self.title, Self.files(Self.file, "https://demo.slack.com/files/U1/F2", "https://demo.slack.com/files/U1/F2/", "https://demo.slack.com/files/U1/F2/%20")), rendered: nil, site: site)
        #expect(body.html == "<p>화면</p>" && body.slack.app == "Claude" && body.slack.files.map(\.name) == ["화면 <b>.png", "Slack 파일", "Slack 파일", "Slack 파일"])
        let html = page(body)
        #expect(html.contains("<span>화면 &lt;b&gt;.png</span><small>Slack에서 열기</small>") && html.contains("href=\"\(Self.file)\""))
        #expect(html.contains("class=\"body\"") && !html.contains("Attachments"))
        // Without a word there is no empty bubble.
        let alone = RichText.make(document: try document(Self.title, Self.files(Self.file)), rendered: nil, site: site)
        #expect(alone.html.isEmpty && !page(alone).contains("class=\"body") && page(alone).contains("sent-file"))
    }

    @Test func whatSomeoneTypedStays() throws {
        let other = "https://example.com/files/U1/F1/a.png"
        for blocks in [
            [Self.paragraph(Self.text("다음을 사용하여 보냄 @Claude"))],
            [Self.paragraph(Self.text("a"), Self.sent("다음을 사용하여 보냄", "@Claude", Self.link("https://example.com/slack.com/team/U1")))],
            [Self.paragraph(Self.text("a"), Self.sent("다음을 사용하여 보냄", "Claude"))], [Self.paragraph(Self.text("a"), Self.sent("다음을 사용하여 보냄", "@Claude", Self.bold))],
            [Self.paragraph(Self.text("a"), Self.sent("다음을 사용하여 보냄", "@개발팀", Self.link("https://demo.slack.com/archives/C1")))], [Self.paragraph(Self.text("a"), Self.sent("다음을 사용하여 보냄", #"@Claude\n뒤"#))],
            [Self.paragraph(Self.text("a"), Self.text("다음을 사용하여 보냄", Self.bold), Self.text("@Claude", Self.link("https://demo.slack.com/team/U1")))],
            [Self.paragraph(Self.text("a"), Self.sent(), Self.text(" 뒤"))],
            // Nothing but the note.
            [Self.paragraph(Self.sent())],
            [Self.title, Self.files(other)], [Self.title, Self.files(Self.file, other)], [Self.title, Self.files("http://demo.slack.com/files/U1/F1/a.png")], [Self.title, Self.files("https://demo.slack.com/archives/C1/p1")],
            [Self.paragraph(Self.text("Attachments")), Self.files(Self.file)], [Self.files(Self.file)], [Self.title], [Self.title, Self.files(Self.file), Self.paragraph(Self.text("뒤"))],
        ] {
            let whole = try #require(JSONSerialization.jsonObject(with: Data(#"{"content":[\#(blocks.joined(separator: ","))]}"#.utf8)) as? [String: Any])
            let (rest, note) = SlackNote.split(whole)
            #expect(note == SlackNote() && NSDictionary(dictionary: rest) == NSDictionary(dictionary: whole), "\(blocks)")
        }
        #expect(SlackNote.split([:]).note == SlackNote())
        // A description keeps all of its text, and so does a comment only Jira's own HTML can show.
        let text = try document(Self.paragraph(Self.text("a"), Self.sent()))
        #expect(RichText.make(document: text, rendered: nil, site: site, inSections: true).slack == SlackNote())
        let odd = try document(#"{"type":"unknown"}"#, Self.title, Self.files(Self.file))
        #expect(RichText.make(document: odd, rendered: "<p>모두</p>", site: site) == .jira("<p>모두</p>"))
    }

    private final class Loader: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    /// As the browser draws them: also where a line starts in another piece of text, and with tabs.
    @MainActor @Test func linesStayLines() async throws {
        let body = RichText.make(document: try document(Self.paragraph(Self.text(#"  하나\r\n\n"#), Self.text(#"    ◦ <둘>\n"#, Self.bold), Self.text(#"\t셋"#)), Self.paragraph(Self.text("넷  다섯"))), rendered: nil, site: site)
        #expect(body.html.hasPrefix("<p class=\"lines\">") && body.html.hasSuffix("<p>넷  다섯</p>"))
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 800, height: 400)), loader = Loader()
        view.navigationDelegate = loader
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil, reporter: nil, updated: nil, description: .jira(""))
        let html = IssuePage.page(issue: issue, comments: CommentPage(comments: [Comment(id: "7", author: "박가람", created: nil, edited: false, body: body)], total: 1), focus: nil, site: site).html
        await withCheckedContinuation { loader.done = $0; view.loadHTMLString(html, baseURL: site.url) }
        #expect(try await view.evaluateJavaScript("document.querySelector('.comment .lines').innerText") as? String == "  하나\n\n    ◦ <둘>\n\t셋")
    }

    @Test(arguments: [(#""https://demo.slack.com/archives/C1/p1?thread_ts=1.2&cid=C1""#, true), (#""https://demo.slack.com/files/U1/F1/a.png""#, false), (#""http://demo.slack.com/archives/C1/p1""#, false), (#""https://demo.slack.com/archives/C1""#, false), (#""https://a@demo.slack.com/archives/C1/p1""#, false), (#""https://demo.slack.com:8443/archives/C1/p1""#, false),
                      (#""https://slack.com.example.com/archives/C1/p1""#, false), ("{}", false), ("null", false), ("7", false)])
    func theMessageItCameFromIsKnown(link: String, isOne: Bool) async throws {
        let transport = FakeTransport()
        transport.on("/rest/api/3/issue/AB-1/comment", #"{"total":2,"comments":[{"id":"2","renderedBody":"나","thirdPartyLink":\#(link),"isThirdPartySyncOn":true},{"id":"1","renderedBody":"가"}]}"#)
        let found = try await client(transport).comments("AB-1").comments
        #expect(found.map(\.id) == ["1", "2"] && found[0].origin == nil)
        #expect(found[1].origin?.absoluteString == (isOne ? "https://demo.slack.com/archives/C1/p1?thread_ts=1.2&cid=C1" : nil))
    }

    /// Nothing of it is cut off at any width, which enlarged letters make smaller still.
    @MainActor @Test func whereItCameFromStandsAfterTheTime() async throws {
        let first = Date(timeIntervalSince1970: 1_700_000_000), long = "Alexandria Montgomery-Featherstonehaugh"
        func comment(_ id: String, _ author: String, app: String? = nil, later: Bool = false, to parent: String? = nil, isOfSlack: Bool = true) -> JiraCore.Comment {
            var new = Comment(id: id, author: author, created: later ? first.addingTimeInterval(400 * 86400) : first, edited: later, body: RichText(html: "<p>좁은 창에서는 한 줄에 다 들어가지 않는 글이에요.</p>", isBuilt: true, slack: SlackNote(app: app)))
            new.parentID = parent; new.origin = isOfSlack ? URL(string: "https://demo.slack.com/archives/C1/p1?thread_ts=1.2&cid=C1") : nil
            return new
        }
        let all = [comment("1", "박가람"), comment("2", "이하늘", app: "Claude", to: "1"), comment("3", "박가람", later: true, to: "1"), comment("4", "이하늘", app: "Claude", later: true, to: "1"),
                   comment("5", long, app: "Claude", later: true, to: "1"), comment("6", "최바다", isOfSlack: false)]
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil, reporter: nil, updated: nil, description: .jira(""))
        let html = IssuePage.page(issue: issue, comments: CommentPage(comments: all, total: 6), focus: nil, site: site).html
        #expect(html.matches(of: /<\/time><a class="origin" href="https:\/\/demo\.slack\.com\/archives\/C1\/p1\?thread_ts=1\.2&amp;cid=C1" title="Slack에서 열기">Slack<\/a><span class="acts">/).count == 5)
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 900, height: 600)), loader = Loader()
        view.navigationDelegate = loader
        await withCheckedContinuation { loader.done = $0; view.loadHTMLString(html, baseURL: site.url) }
        for width in [900.0, 620, 540, 500, 470, 461, 459, 440, 410, 390, 381, 379, 340, 260, 226, 190] {
            view.frame.size.width = width
            let cut = try await view.callAsyncJavaScript("""
            for (let n = 0; innerWidth !== width && n < 100; n++) await new Promise((done) => setTimeout(done, 10));
            if (innerWidth !== width) return 'width ' + innerWidth;
            return [...document.querySelectorAll('header:has(.when)')].flatMap((header) => {
              const edge = header.closest('.main').getBoundingClientRect().right + 1;
              return [...header.querySelectorAll('b, .via, time, .origin, .acts')].filter((part) => {
                const box = part.getBoundingClientRect();
                return box.width < 1 || box.right > edge || (part.textContent !== long && part.scrollWidth > part.clientWidth && part.clientWidth > 0);
              });
            }).map((part) => part.closest('.comment').id + ' ' + part.className + part.textContent.trim()).join();
            """, arguments: ["width": width, "long": long], in: nil, contentWorld: .defaultClient) as? String
            #expect(cut == "", "\(width)")
            // The app's name stays by the author's, and what shows only under the mouse takes no line of its own.
            let loose = try await view.callAsyncJavaScript("""
            return [...document.querySelectorAll('header:has(.when)')].filter((header) => {
              const [name, app, time, acts] = ['b', '.via', 'time', '.acts'].map((part) => header.querySelector(part)?.getBoundingClientRect());
              return (app && app.top < name.bottom && app.left - name.right > 8) || (innerWidth > 260 && acts.top >= time.bottom);
            }).map((header) => header.closest('.comment').id).join();
            """, arguments: [:], in: nil, contentWorld: .defaultClient) as? String
            #expect(loose == "", "\(width)")
        }
    }

    @Test func aPreviewHasTheWordsAlone() throws {
        let whole = try document(Self.paragraph(Self.text("화면"), Self.sent()), Self.title, Self.files(Self.file))
        #expect(ADF.line(ofComment: whole) == "화면" && ADF.line(whole)?.contains("Attachments") == true)
        #expect(ADF.line(ofComment: try document(Self.title, Self.files(Self.file, "https://demo.slack.com/files/U1/F2/b.png"))) == "화면 <b>.png, b.png")
    }
}
