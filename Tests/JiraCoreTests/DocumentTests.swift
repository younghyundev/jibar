import Foundation
import Testing
@testable import JiraCore

@Suite struct DocumentTests {
    private func write(_ content: String, rendered: String = "", inSections: Bool = false) -> RichText {
        let document = try! JSONSerialization.jsonObject(with: Data("{\"type\":\"doc\",\"content\":[\(content)]}".utf8))
        return .make(document: document, rendered: rendered, site: site, inSections: inSections)
    }
    private func p(_ inner: String) -> String { "{\"type\":\"paragraph\",\"content\":[\(inner)]}" }
    private func t(_ text: String, _ marks: String = "") -> String { "{\"type\":\"text\",\"text\":\"\(text)\",\"marks\":[\(marks)]}" }

    @Test func keepsWhatJirasHTMLLoses() {
        let tasks = """
        {"type":"taskList","content":[{"type":"taskItem","attrs":{"state":"DONE"},"content":[\(t("가"))]},{"type":"taskItem","attrs":{"state":"TODO"},"content":[\(t("나"))]}]}
        """
        let html = write(tasks).html
        #expect(html.contains("class=\"task done\"") && html.contains("class=\"task\"") && html.contains("aria-label=\"미완료\""))
        #expect(write(p("{\"type\":\"status\",\"attrs\":{\"text\":\"대기\",\"color\":\"yellow\"}}")).html == "<p><span class=\"status yellow\">대기</span></p>")
        #expect(write("{\"type\":\"panel\",\"attrs\":{\"panelType\":\"warning\"},\"content\":[\(p(t("주의")))]}").html.contains("class=\"panel warning\""))
    }

    @Test func aDescriptionHasABoxForEachHeading() {
        func h(_ level: Int, _ text: String) -> String { "{\"type\":\"heading\",\"attrs\":{\"level\":\(level)},\"content\":[\(t(text))]}" }
        func html(_ parts: String...) -> String { write(parts.joined(separator: ","), inSections: true).html }
        let blank = p(""), space = p(t(" ")), rule = "{\"type\":\"rule\"}"
        // What stands before the first heading, a smaller heading, blank lines at the ends and between.
        #expect(html(p(t("앞")), h(2, "가"), blank, p(t("1")), blank, p(t("2")), h(3, "작은"), space, rule, h(2, "나"), rule, blank)
            == "<div class=\"sec\"><div class=\"in\"><p>앞</p></div></div><div class=\"sec\"><h2>가</h2><div class=\"in\"><p>1</p><p><br></p><p>2</p><h3>작은</h3></div></div><div class=\"sec\"><h2>나</h2></div>")
        #expect(html(blank, h(4, "가"), p(t("1"))) == "<div class=\"sec\"><h4 aria-level=\"2\">가</h4><div class=\"in\"><p>1</p></div></div>")
        #expect(html(p(t("글", "{\"type\":\"strong\"}"))) == "<div class=\"sec\"><div class=\"in\"><p><strong>글</strong></p></div></div>")
        #expect(html(p(t("1")), rule, p(t("2"))) == "<div class=\"sec\"><div class=\"in\"><p>1</p><hr><p>2</p></div></div>")
        #expect(html(blank) == "")
        // A comment has none.
        #expect(write(h(2, "가")).html == "<h2>가</h2>")
    }

    @Test func aListOfOnlyLinksIsMarked() {
        func list(_ items: String...) -> String { "{\"type\":\"bulletList\",\"content\":[\(items.map { "{\"type\":\"listItem\",\"content\":[\($0)]}" }.joined(separator: ","))]}" }
        let link = t("설계서", "{\"type\":\"link\",\"attrs\":{\"href\":\"https://x.y\"}}"), card = "{\"type\":\"inlineCard\",\"attrs\":{\"url\":\"https://example.atlassian.net/browse/AB-1\"}}"
        #expect(write(list(p(link), p("\(card),\(t(" "))"))).html.hasPrefix("<ul class=\"links\" role=\"list\">"))
        #expect(write(list(p(link), p("\(t("참고 ")),\(card)"))).html.hasPrefix("<ul><li>"))
    }

    @Test func nestsMarks() {
        #expect(write(p(t("a", "{\"type\":\"strong\"},{\"type\":\"link\",\"attrs\":{\"href\":\"https://x.y/?a=1&b=2\"}}"))).html
            == "<p><strong><a href=\"https://x.y/?a=1&amp;b=2\">a</a></strong></p>")
    }

    @Test func nothingTypedBecomesMarkup() {
        let evil = "\\\"><script>x</script>"
        let html = write("""
        \(p(t(evil, "{\"type\":\"link\",\"attrs\":{\"href\":\"javascript:x\"}},{\"type\":\"textColor\",\"attrs\":{\"color\":\"red;}\(evil)\"}}")))
        ,{"type":"expand","attrs":{"title":"\(evil)"},"content":[]},{"type":"codeBlock","content":[\(t(evil))]}
        ,{"type":"panel","attrs":{"panelType":"\(evil)","panelColor":"\(evil)","panelIconText":"\(evil)"},"content":[]}
        ,\(p("{\"type\":\"status\",\"attrs\":{\"text\":\"\(evil)\",\"color\":\"\(evil)\"}},{\"type\":\"mention\",\"attrs\":{\"text\":\"\(evil)\"}},{\"type\":\"inlineCard\",\"attrs\":{\"url\":\"\(evil)\"}}"))
        """)
        #expect(html.isBuilt && !html.html.contains("<script") && !html.html.contains("javascript:") && !html.html.contains("style="))
    }

    @Test func hugeNumbersAreHarmless() {
        let html = write("{\"type\":\"heading\",\"attrs\":{\"level\":1e20}},{\"type\":\"orderedList\",\"attrs\":{\"order\":1e20}},{\"type\":\"mediaSingle\",\"attrs\":{\"width\":-1e300}},"
            + "{\"type\":\"table\",\"content\":[{\"type\":\"tableRow\",\"content\":[{\"type\":\"tableCell\",\"attrs\":{\"colspan\":1e20,\"colwidth\":[1e20]}}]}]},"
            + p("{\"type\":\"date\",\"attrs\":{\"timestamp\":\"1e300\"}}")).html
        #expect(html.hasPrefix("<h6></h6><ol start=\"1\"></ol><figure class=\"center\" style=\"width:1.0%\">") && html.hasSuffix("<span class=\"date\"></span></p>"))
    }

    @Test func tablesKeepTheirShape() {
        let cell = { (type: String, attrs: String, text: String) in "{\"type\":\"\(type)\",\"attrs\":{\(attrs)},\"content\":[\(self.p(self.t(text)))]}" }
        let html = write("""
        {"type":"table","content":[{"type":"tableRow","content":[\(cell("tableHeader", "\"colwidth\":[100]", "가")),\(cell("tableHeader", "\"colwidth\":[300]", "나"))]},
        {"type":"tableRow","content":[\(cell("tableCell", "\"colspan\":2,\"background\":\"#ffebe6\"", "다"))]}]}
        """).html
        #expect(html.contains("<col style=\"width:25.0%\"><col style=\"width:75.0%\">"))
        #expect(html.contains("<td colspan=\"2\" style=\"background:light-dark(#ffebe6,"))
    }

    private let picture = "<span class=\"image-wrap\"><img src=\"https://example.atlassian.net/rest/api/3/attachment/content/11\" alt=\"a &amp; b.png\" width=\"60%\" /></span>"
    private let file = "<a href=\"https://example.atlassian.net/rest/api/3/attachment/content/12\" title=\"표.xlsx\" data-attachment-name=\"표.xlsx\">표.xlsx<sup><img class=\"rendericon\" src=\"/images/icons/link_attachment_7.gif\"/></sup></a>"
    private func media(_ type: String) -> String { "{\"type\":\"\(type)\",\"attrs\":{\"type\":\"file\",\"id\":\"x\"}}" }

    @Test func filesComeFromJirasHTMLInOrder() {
        let content = "{\"type\":\"mediaSingle\",\"attrs\":{\"width\":60,\"widthType\":\"percentage\",\"layout\":\"align-start\"},\"content\":[\(media("media"))]},\(p(media("mediaInline")))"
        let text = write(content, rendered: picture + file)
        #expect(text.html == "<figure class=\"start\" style=\"width:60.0%\"><img alt=\"a &amp; b.png\" src=\"jira-image://example.atlassian.net/rest/api/3/attachment/content/11\"></figure>"
            + "<p><a class=\"file\" href=\"https://example.atlassian.net/rest/api/3/attachment/content/12\">표.xlsx</a></p>")
        #expect(Attachment.list(in: "<a href=\"/rest/api/3/attachment/content/5\" title=\"a\"><jira-attachment-thumbnail url=\"x\"><img src=\"/rest/api/3/attachment/thumbnail/5\"></jira-attachment-thumbnail></a><img src=\"/rest/api/3/attachment/content/5\">").map(\.isImage) == [true, true])
    }

    @Test func fallsBackToJirasHTML() {
        #expect(write("{\"type\":\"mediaSingle\",\"content\":[\(media("media"))]}", rendered: picture + file) == .jira(picture + file))
        #expect(write("{\"type\":\"somethingNew\"}", rendered: "<p>x</p>") == .jira("<p>x</p>"))
        #expect(write(String(repeating: "{\"type\":\"blockquote\",\"content\":[", count: 80) + String(repeating: "]}", count: 80), rendered: "y") == .jira("y"))
        for unnamed in ["{\"type\":\"mention\",\"attrs\":{\"id\":\"1\"}}", "{\"type\":\"inlineCard\",\"attrs\":{\"data\":{}}}"] {
            #expect(write(p(unnamed), rendered: "<p>홍길동</p>") == .jira("<p>홍길동</p>"))
        }
        #expect(RichText.make(document: nil, rendered: "z", site: site) == .jira("z"))
    }

    @Test func aCardTakesNothingFromAfterIt() {
        let rendered = "<span class=\"jira-issue-macro\" data-jira-key=\"AB-3\"><a href=\"x\" title=\"제목\">AB-3</a></span> <img src=\"/a.png\"><span class=\"aui-lozenge aui-lozenge-success\">완료</span>"
        #expect(IssueCard.map(in: rendered, site: site)["AB-3"] == IssueCard(title: "제목", icon: nil, status: nil, color: "neutral"))
    }

    @Test func issueLinksShowTitleAndStatus() {
        let rendered = """
        <span class="jira-issue-macro resolved" data-jira-key="AB-3" > <a href="https://example.atlassian.net/browse/AB-3" class="jira-issue-macro-key issue-link"  title="제목 &lt;3&gt;" >
        <img class="icon" src="https://example.atlassian.net/rest/api/2/universal_avatar/view/type/issuetype/avatar/1?size=medium" /> AB-3 </a>
        <span class="aui-lozenge aui-lozenge-subtle aui-lozenge-success jira-macro-single-issue-export-pdf">완료</span> </span>
        """
        let html = write(p("{\"type\":\"inlineCard\",\"attrs\":{\"url\":\"https://example.atlassian.net/browse/AB-3\"}}"), rendered: rendered).html
        #expect(html == "<p><a class=\"card\" href=\"https://example.atlassian.net/browse/AB-3\"><img class=\"icon\" alt=\"\" src=\"jira-image://example.atlassian.net/rest/api/2/universal_avatar/view/type/issuetype/avatar/1?size=medium\">AB-3: 제목 &lt;3&gt;<span class=\"status green\">완료</span></a></p>")
    }
}
