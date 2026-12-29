import Foundation
import Testing
@testable import JiraCore

@MainActor @Suite struct RelatedIssuesTests {
    let transport = FakeTransport()
    let model = AppModel()

    nonisolated private static func short(_ key: String, _ category: String = "new") -> String {
        #"{"key":"\#(key)","fields":{"summary":"\#(key) 제목","status":{"name":"상태","statusCategory":{"key":"\#(category)"}}}}"#
    }
    private func open(_ fields: String) async {
        transport.on("/rest/api/3/issue/AB-1", #"{"key":"AB-1","fields":{"summary":"요약","status":{"name":"작업 중"},\#(fields)}}"#)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        if model.phase != .ready { model.connect(client(transport)) }
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false })
    }

    /// Those for children; the inbox's fallback searches too.
    private var searches: [String] {
        transport.requests("/rest/api/3/search/jql").compactMap { $0.url?.query(percentEncoded: false) }.filter { $0.contains("parent =") }
    }

    @Test func readsSubtasksFromTheIssue() async {
        await open(#""issuetype":{"name":"작업","hierarchyLevel":0},"subtasks":[\#(Self.short("AB-2", "done")),\#(Self.short("AB-3"))]"#)
        #expect(model.open?.children?.map(\.key) == ["AB-2", "AB-3"])
        #expect(model.open?.children?.openFirst.map(\.key) == ["AB-3", "AB-2"])
        #expect(searches.isEmpty)
    }

    @Test func looksForTheIssuesOfAnEpic() async {
        transport.on("/rest/api/3/search/jql", #"{"issues":[\#(Self.short("AB-5"))]}"#)
        await open(#""issuetype":{"name":"에픽","hierarchyLevel":1},"subtasks":[]"#)
        #expect(model.open?.children?.map(\.key) == ["AB-5"])
        #expect(searches.count == 1 && searches[0].contains(#"parent = "AB-1""#))
        // What was there stays when a later look fails, and the failure is told.
        transport.on("/rest/api/3/search/jql", 500, "{}")
        model.reloadIssue()
        #expect(await waitUntil { model.open?.error != nil })
        #expect(model.open?.children?.count == 1)
    }

    @Test func aLateAnswerStaysWithItsEpic() async {
        await open(#""issuetype":{"name":"작업","hierarchyLevel":0}"#)
        transport.on("/rest/api/3/issue/AB-7", #"{"key":"AB-7","fields":{"summary":"에픽","issuetype":{"name":"에픽","hierarchyLevel":1}}}"#)
        transport.on("/rest/api/3/issue/AB-7/comment", commentsJSON)
        transport.on("/rest/api/3/search/jql") { _ in Thread.sleep(forTimeInterval: 0.2); return (200, #"{"issues":[\#(Self.short("AB-5"))]}"#) }
        model.openIssue(IssueLink(key: "AB-7"))
        #expect(await waitUntil { !searches.isEmpty })
        model.openIssue(IssueLink(key: "AB-1"))
        try? await Task.sleep(for: .milliseconds(400))
        #expect(model.open?.link.key == "AB-1" && model.open?.children?.isEmpty == true)
    }

    @Test func anotherIssueStartsWithoutThem() async {
        await open(#""subtasks":[\#(Self.short("AB-2"))]"#)
        #expect(model.open?.children?.count == 1)
        model.openIssue(IssueLink(key: "AB-8"))
        #expect(model.open?.children == nil)
        #expect(await waitUntil { model.open?.isLoading == false })
        #expect(model.open?.children == nil)
    }

    @Test func namesEachEndOfALink() {
        let type = #""type":{"name":"Blocks","inward":"is blocked by","outward":"blocks"}"#
        let json = #"{"fields":{"issuelinks":[{"type":{"name":"우리 관계","inward":"검토 대상","outward":"검토"},"outwardIssue":\#(Self.short("AB-7"))},{\#(type),"inwardIssue":null,"outwardIssue":\#(Self.short("AB-3"))},{\#(type),"inwardIssue":\#(Self.short("AB-2"))},{\#(type),"inwardIssue":\#(Self.short("AB-4"))},{\#(type),"inwardIssue":\#(Self.short("AB-2"))},{\#(type)},{"outwardIssue":\#(Self.short("AB-6"))}]}}"#
        let links = Details(issue: try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]).links
        // Jira's own relations have a name of the app's; what holds others up comes first.
        #expect(links.map(\.name) == [localized("이 작업을 막는 일"), localized("이 작업을 기다리는 일"), "검토", localized("연결됨")])
        #expect(links.map { $0.issues.map(\.key) } == [["AB-2", "AB-4"], ["AB-3"], ["AB-7"], ["AB-6"]])
        #expect(links[0].issues[0].summary == "AB-2 제목")
    }

    private func page(_ links: [(String, String)]) -> String {
        let items = links.map { #"{"type":{"inward":"\#($0.0)"},"inwardIssue":\#($0.1)}"# }.joined(separator: ",")
        var issue = Issue(key: "AB-1", summary: "요약", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil,
                          reporter: nil, updated: nil, description: .jira("<p>설명</p>"))
        issue.details = Details(issue: try! JSONSerialization.jsonObject(with: Data(#"{"fields":{"issuelinks":[\#(items)]}}"#.utf8)) as! [String: Any])
        return IssuePage.page(issue: issue, comments: CommentPage(comments: [], total: 0), focus: nil, site: site).html
    }

    @Test func showsLinksBelowTheTitle() throws {
        #expect(!page([]).contains("class=\"linked") && page([]).contains("<div id=\"children\"></div>"))
        let html = page([("relates to", Self.short("AB-2", "done")), ("relates to", Self.short("AB-3", "indeterminate")), ("<b>", Self.short("AB-4"))])
        let list = try #require(html.firstMatch(of: /<div id="children"><\/div><h2 class="list-name">[^<]*<span>3<\/span><\/h2><ul id="link-list" class="linked".*?<\/ul>/.dotMatchesNewlines())).output
        #expect(list.matches(of: /<li class="([^"]*)"><a href="https:\/\/[^"]*\/browse\/(AB-\d)"/).map { "\($0.output.2) \($0.output.1)" } == ["AB-3 first", "AB-2 over", "AB-4 first"])
        // The relation stands once, but is told with each.
        #expect(list.components(separatedBy: ">\(localized("관련된 일"))</span>").count == 2)
        #expect(list.contains("aria-label=\"\(localized("관련된 일")), AB-2 제목, AB-2, 상태\""))
        #expect(list.contains("&lt;b&gt;") && !list.contains("<b>") && list.contains("status blue") && !list.contains("more-links"))
    }

    /// Such as one this account may not see.
    @Test func aLinkWithoutATitleShowsItsKeyOnce() {
        let html = page([("relates to", #"{"key":"AB-2"}"#)])
        #expect(html.contains("aria-label=\"\(localized("관련된 일")), AB-2\"") && html.contains("<span class=\"name\">AB-2</span><span class=\"key\"></span>"))
    }

    @Test func hidesManyLinksUntilAsked() throws {
        func shown(_ count: Int) -> (rest: Int, hasMore: Bool) {
            let html = page((2..<count + 2).map { ("relates to", Self.short("AB-\($0)")) })
            return (html.components(separatedBy: "class=\"rest\"").count - 1, html.contains("<li class=\"more-links\">"))
        }
        #expect(shown(5) == (0, false))
        #expect(shown(6) == (0, false))
        #expect(shown(8) == (3, true))
        #expect(IssuePage.action(URL(string: IssuePage.actionPrefix + "link-list")!) == .showAll("link-list"))
        #expect(IssuePage.action(URL(string: IssuePage.actionPrefix + "other")!) == nil)
    }

    private func children(_ count: Int, done: Int) -> [Hit] {
        (0..<count).map { Hit(key: "AB-\($0 + 2)", summary: $0 == 0 ? "<b>" : "제목", type: nil, status: "상태", statusCategory: $0 < done ? "done" : "new", updated: nil) }
    }

    @Test func showsChildrenAboveTheLinks() {
        let list = IssuePage.childList(children(3, done: 1), site: site)
        #expect(list.contains(localized("\(1)/\(3) 완료")) && list.contains("width:33%") && list.contains("&lt;b&gt;") && !list.contains("<b>"))
        // What is done comes last, and there is no relation.
        #expect(list.matches(of: /<li class="([^"]*)"><a href="https:\/\/[^"]*\/browse\/(AB-\d)"/).map { "\($0.output.2) \($0.output.1)" } == ["AB-3 ", "AB-4 ", "AB-2 over"])
        #expect(IssuePage.childList([], site: site).isEmpty)
        let issue = Issue(key: "AB-1", summary: "요약", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil, reporter: nil, updated: nil, description: .jira("<p>설명</p>"))
        #expect(IssuePage.page(issue: issue, children: children(3, done: 1), comments: CommentPage(comments: [], total: 0), focus: nil, site: site).html.contains("<div id=\"children\">\(list)</div>"))
    }

    @Test func aCutListOfChildrenDoesNotCountWhatIsDone() {
        let list = IssuePage.childList(children(8, done: 2), isCut: true, site: site)
        #expect(!list.contains("class=\"share\"") && list.contains(localized("먼저 만든 \(8)개만 보여 줍니다.")))
        #expect(list.components(separatedBy: "rest\"").count == 4 && list.contains(IssuePage.actionPrefix + "child-list"))
    }
}
