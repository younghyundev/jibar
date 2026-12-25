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
        let json = #"{"fields":{"issuelinks":[{\#(type),"inwardIssue":\#(Self.short("AB-2"))},{\#(type),"inwardIssue":null,"outwardIssue":\#(Self.short("AB-3"))},{\#(type),"inwardIssue":\#(Self.short("AB-4"))},{\#(type),"inwardIssue":\#(Self.short("AB-2"))},{\#(type)},{"outwardIssue":\#(Self.short("AB-6"))}]}}"#
        let links = Details(issue: try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]).links
        #expect(links.map(\.name) == ["is blocked by", "blocks", localized("연결됨")])
        #expect(links.map { $0.issues.map(\.key) } == [["AB-2", "AB-4"], ["AB-3"], ["AB-6"]])
        #expect(links[0].issues[0].summary == "AB-2 제목")
    }
}
