import Foundation
import Testing
@testable import JiraCore

@Suite struct ContentTests {
    @Test func siteAcceptsOnlyAtlassianHosts() {
        #expect(Site(" https://Example.atlassian.net/jira ")?.host == "example.atlassian.net")
        for bad in ["", "example.com", "atlassian.net", "evil.com/x.atlassian.net", "a.atlassian.net.evil.com", "a@evil.com"] {
            #expect(Site(bad) == nil, "\(bad)")
        }
    }

    @Test func companyNameIsEnoughForASite() {
        for text in ["example", " Example ", "example.atlassian.net", "https://example.atlassian.net/browse/AB-12?focusedCommentId=5"] {
            #expect(Site(company: text)?.host == "example.atlassian.net", "\(text)")
        }
        #expect(Site("example.atlassian.net")?.company == "example")
        for bad in ["", " ", "-example", "회사", "my company", "a/b", "me@example", "example?x", "jira.example.com", "example.com", "example.atl", "https://example.com"] {
            #expect(Site(company: bad) == nil, "\(bad)")
        }
    }

    @Test func halfTypedAddressIsNotYetWrong() {
        for text in ["", "exa", "example.", "example.atl", "example.atlassian.net", "https:", "https://", "https://example.atl", "http:", "http://example.atlassian.ne", "http://example.atlassian.net"] {
            #expect(Site.canBegin(with: text), "\(text)")
        }
        for text in ["회사", "my company", "me@example", "example.com", "jira.example.com", "example.atlassian.com", "example.atlassian.network", "https://example.com/browse/AB-1", "http://example.com"] {
            #expect(!Site.canBegin(with: text), "\(text)")
        }
    }

    @Test func pasteIsToldFromTyping() {
        for (old, new) in [("", "example.atlassian.net"), ("example-consulting", "abc.atlassian.net"), ("example", "example.atlassian.net")] {
            #expect(Site.isPasted(new, over: old), "\(old) -> \(new)")
        }
        for (old, new) in [("", "e"), ("exmple", "example"), ("example", "exampl"), ("example", ""), ("aa", "aaa"), ("example", "example")] {
            #expect(!Site.isPasted(new, over: old), "\(old) -> \(new)")
        }
    }

    @Test func wrongNameIsToldFromWrongDomain() {
        for text in ["my_team.atlassian.net", "MY_TEAM.Atlassian.net/jira", "my_team.atlassian.net "] { #expect(Site.hasDomain(text), "\(text)") }
        for text in ["example.com", "example.atlassian.network", "example.atlassian.net.example.com"] { #expect(!Site.hasDomain(text), "\(text)") }
    }

    @Test func issueLinks() {
        #expect(site.issueLink(URL(string: "https://example.atlassian.net/browse/AB_C-12?focusedCommentId=5&x=1")!)
            == IssueLink(key: "AB_C-12", commentID: "5"))
        #expect(site.issueLink(URL(string: "https://example.atlassian.net/browse/AB-12")!) == IssueLink(key: "AB-12", commentID: nil))
        for other in ["https://other.atlassian.net/browse/AB-1", "http://example.atlassian.net/browse/AB-1",
                      "https://example.atlassian.net/issues/?jql=x", "https://example.atlassian.net/browse/AB-1/../../x"] {
            #expect(site.issueLink(URL(string: other)!) == nil, "\(other)")
        }
    }

    @Test func dates() {
        #expect(JiraDate.parse("2026-12-23T11:32:51.311+0900") == JiraDate.parse("2026-12-23T02:32:51.311Z"))
        #expect(JiraDate.parse("2026-12-23T02:32:51Z") != nil)
        #expect(JiraDate.parse("어제") == nil)
    }

    private func document(_ text: String) -> NSDictionary? { ADF.document(from: text) as NSDictionary? }
    private func text(_ text: String) -> [String: Any] { ["type": "text", "text": text] }
    private func link(_ url: String) -> [String: Any] {
        ["type": "text", "text": url, "marks": [["type": "link", "attrs": ["href": url]]]]
    }
    private func doc(_ paragraphs: [[String: Any]]...) -> NSDictionary {
        ["type": "doc", "version": 1, "content": paragraphs.map { ["type": "paragraph", "content": $0] }]
    }

    @Test func writesParagraphsAndLineBreaks() {
        #expect(document(" \n\n ") == nil)
        #expect(document("하나\r\n둘\n\n \n셋\n") == doc([text("하나"), ["type": "hardBreak"], text("둘")], [text("셋")]))
    }

    @Test func writesLinks() {
        #expect(document("보기: https://a.com/x?y=1&z=2를 확인") == doc([text("보기: "), link("https://a.com/x?y=1&z=2"), text("를 확인")]))
        #expect(document("(https://a.com/b).") == doc([text("("), link("https://a.com/b"), text(").")]))
        #expect(document("https://a.com/b_(c)") == doc([link("https://a.com/b_(c)")]))
        #expect(document("https://. 끝") == doc([text("https://"), text(". 끝")]))
        #expect(document("a.com") == doc([text("a.com")]))
    }

    @Test func previewsDocuments() {
        let json = """
        {"type":"doc","content":[{"type":"paragraph","content":[{"type":"mention","attrs":{"text":"@나"}},{"type":"text","text":" 봐요"},
        {"type":"hardBreak"},{"type":"text","text":"끝"}]},{"type":"paragraph","content":[{"type":"text","text":"둘째"}]}]}
        """
        #expect(ADF.plainText(json: json) == "@나 봐요 끝 둘째")
        #expect(ADF.plainText(json: "x") == nil)
        let deep = String(repeating: "{\"content\":[", count: 250) + String(repeating: "]}", count: 250)
        #expect(ADF.plainText(json: deep) == nil)
    }

    private func page(description: String = "", author: String = "나", body: String = "", total: Int = 1) -> String {
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil,
                          reporter: nil, updated: nil, description: .jira(description))
        let comment = Comment(id: "7", author: author, created: nil, edited: false, body: .jira(body))
        return IssuePage.page(issue: issue, comments: CommentPage(comments: [comment], total: total), focus: "7", site: site).html
    }

    @Test func pageEscapesNamesAndMarksTheFocusedComment() {
        let html = page(author: "<script>x</script>", total: 9)
        #expect(!html.contains("<script>"))
        #expect(html.contains("id=\"comment-7\" class=\"comment focus\""))
        #expect(html.contains("이전 댓글 8개"))
        #expect(html.contains("default-src 'none'") && html.contains("style-src 'sha256-"))
    }

    @Test func pageLoadsOnlySiteImagesThroughTheApp() {
        #expect(IssuePage.prepare("<img alt=\"a\" src=\"/rest/api/3/attachment/content/1\">", site: site)
            == "<img alt=\"a\" src=\"jira-image://example.atlassian.net/rest/api/3/attachment/content/1\">")
        #expect(IssuePage.prepare("<img src=\"https://example.atlassian.net/secure/x?a=1&amp;b=2\">", site: site)
            == "<img src=\"jira-image://example.atlassian.net/secure/x?a=1&amp;b=2\">")
        for same in ["<img src=\"https://evil.com/x\">", "<img src=\"//evil.com/x\">", "<a href=\"/rest/x\">"] {
            #expect(IssuePage.prepare(same, site: site) == same)
        }
    }

    @Test func imageAddressesStayOnTheSite() {
        func real(_ text: String) -> String? { IssuePage.siteImageURL(URL(string: text)!, site: site)?.absoluteString }
        #expect(real("jira-image://example.atlassian.net/rest/api/3/attachment/content/1?a=b")
            == "https://example.atlassian.net/rest/api/3/attachment/content/1?a=b")
        #expect(real("jira-image://example.atlassian.net/rest/api/2/universal_avatar/view/type/issuetype/avatar/1") != nil)
        for bad in ["jira-image://evil.com/rest/api/3/attachment/content/1", "jira-image://example.atlassian.net/rest/api/3/myself", "https://example.atlassian.net/rest/api/1", "jira-image://example.atlassian.net/logout",
                    "jira-image://example.atlassian.net/rest/api/../../logout", "jira-image://example.atlassian.net/rest/api/%2e%2e/%2e%2e/logout",
                    "jira-image://example.atlassian.net:81/rest/api/1"] {
            #expect(real(bad) == nil, "\(bad)")
        }
    }

    /// Jira answers 406 for an attachment when only "image/*" is accepted.
    @Test func attachmentsAreAskedForInAnyType() async throws {
        let transport = FakeTransport(), path = "/rest/api/3/attachment/thumbnail/1"
        transport.on(path) { $0.value(forHTTPHeaderField: "Accept")?.contains("*/*") == true ? (200, "x") : (406, "{}") }
        #expect(try await client(transport).image(URL(string: "jira-image://example.atlassian.net" + path)!).data == Data("x".utf8))
        #expect(transport.requests(path).count == 1)
    }

    @Test func redirectsDropTheTokenOnAnotherHost() {
        func next(_ url: String, method: String = "GET") -> URLRequest? {
            var request = URLRequest(url: URL(string: url)!)
            request.setValue("Basic x", forHTTPHeaderField: "Authorization")
            return NetworkTransport.redirected(request, from: site.url, method: method)
        }
        #expect(next("https://api.media.atlassian.com/f")?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(next("https://api.media.atlassian.com/f") != nil)
        #expect(next("https://example.atlassian.net/f")?.value(forHTTPHeaderField: "Authorization") == "Basic x")
        #expect(next("http://example.atlassian.net/f") == nil)
        #expect(next("https://example.atlassian.net/f", method: "POST") == nil)
    }
}
