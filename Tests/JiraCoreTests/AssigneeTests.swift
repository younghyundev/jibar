import Foundation
import Testing
@testable import JiraCore

@MainActor @Suite struct AssigneeTests {
    let transport = FakeTransport()
    let model = AppModel()
    private let path = "POST /rest/api/3/issue/bulkfetch"
    private let related = #""subtasks":[{"key":"AB-2"},{"key":"AB-3"}],"issuelinks":[{"type":{"inward":"relates to"},"inwardIssue":{"key":"AB-4"}},{"type":{"inward":"blocks"},"inwardIssue":{"key":"AB-2"}}]"#

    private func open(_ fields: String) async {
        transport.on("/rest/api/3/issue/AB-1", #"{"key":"AB-1","fields":{"summary":"요약",\#(fields)}}"#)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        model.connect(client(transport))
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false })
    }

    private func asked() throws -> [[String]] {
        try transport.requests(path).map { try #require(try JSONSerialization.jsonObject(with: $0.httpBody ?? Data()) as? [String: Any]) }
            .filter { $0["fields"] as? [String] == ["assignee"] }.map { try #require($0["issueIdsOrKeys"] as? [String]) }
    }

    @Test func findsOutWhoHasTheRelatedIssues() async throws {
        transport.on(path, #"{"issues":[{"key":"AB-2","fields":{"assignee":{"accountId":"7","displayName":"이하늘","avatarUrls":{"48x48":"https://secure.gravatar.com/avatar/x"}}}},{"key":"AB-3","fields":{"assignee":null}},{"key":"AB-4","fields":{}}]}"#)
        await open(related)
        #expect(await waitUntil { model.open?.assignees.isEmpty == false })
        // Each once. Without the field nothing is claimed.
        #expect(try asked().map { $0.sorted() } == [["AB-2", "AB-3", "AB-4"]])
        #expect(model.open?.assignees == ["AB-2": .person("이하늘", avatar: URL(string: "https://secure.gravatar.com/avatar/x")), "AB-3": .nobody])
        // Nor does an answer without it take away what is known.
        transport.on(path, #"{"issues":[{"key":"AB-2","fields":{}},{"key":"AB-4","fields":{"assignee":null}}]}"#)
        model.reloadIssue()
        #expect(await waitUntil { model.open?.assignees["AB-4"] == .nobody })
        #expect(model.open?.assignees.count == 3)
        // A failure isn't told, and the names stay.
        transport.on(path, 500, "{}")
        model.reloadIssue()
        #expect(await waitUntil { try! asked().count == 3 && model.open?.isLoading == false })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(model.open?.assignees.count == 3 && model.open?.error == nil)
    }

    @Test func namesGoWithTheLastOfTheIssues() async throws {
        transport.on(path, #"{"issues":[{"key":"AB-2","fields":{"assignee":null}}]}"#)
        await open(#""subtasks":[{"key":"AB-2"}]"#)
        #expect(await waitUntil { model.open?.assignees.count == 1 })
        transport.on("/rest/api/3/issue/AB-1", #"{"key":"AB-1","fields":{"summary":"요약"}}"#)
        model.reloadIssue()
        #expect(await waitUntil { model.open?.isLoading == false && model.open?.assignees.isEmpty == true })
    }

    @Test func waitsWhenJiraAsksForIt() async throws {
        transport.on(path, 429, "{}")
        await open(related)
        #expect(await waitUntil { try! asked().count == 1 })
        try? await Task.sleep(for: .milliseconds(50))
        model.reloadIssue()
        #expect(await waitUntil { model.open?.isLoading == false })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(try asked().count == 1 && model.open?.error == nil)
    }

    @Test func looksForThoseOfAnEpicToo() async throws {
        transport.on("/rest/api/3/search/jql", #"{"issues":[{"key":"AB-5","fields":{"summary":"제목"}}]}"#)
        transport.on(path, #"{"issues":[{"key":"AB-5","fields":{"assignee":null}}]}"#)
        await open(#""issuetype":{"name":"에픽","hierarchyLevel":1}"#)
        #expect(await waitUntil { model.open?.assignees == ["AB-5": .nobody] })
    }

    @Test func doesNotAskRightAfterJiraHeldTheEpicBack() async throws {
        transport.on("/rest/api/3/search/jql") { request in request.url!.query()!.contains("parent") ? (429, "{}") : (200, #"{"issues":[]}"#) }
        await open(#""issuetype":{"name":"에픽","hierarchyLevel":1},"issuelinks":[{"type":{"inward":"blocks"},"inwardIssue":{"key":"AB-2"}}]"#)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(try asked().isEmpty && model.open?.error != nil)
    }

    @Test func asksNothingWithoutRelatedIssues() async throws {
        await open(#""subtasks":[]"#)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(try asked().isEmpty)
    }

    @Test func asksForManyInParts() async throws {
        transport.on(path) { request in
            let keys = (try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any])["issueIdsOrKeys"] as! [String]
            return (200, #"{"issues":[\#(keys.map { #"{"key":"\#($0)","fields":{"assignee":null}}"# }.joined(separator: ","))]}"#)
        }
        let found = try await client(transport).assignees(of: (1...130).map { "AB-\($0)" })
        #expect(found.count == 130)
        #expect(try asked().map(\.count) == [100, 30])
    }

    @Test func theListsKeepAPlaceForTheNames() {
        let list = IssuePage.childList([Hit(key: "AB-2", summary: "제목", type: nil, status: "상태", statusCategory: "new", updated: nil)], site: site)
        #expect(list.contains("data-key=\"AB-2\"") && list.contains("<span class=\"key\">AB-2</span><span class=\"who\"></span><span class=\"status"))
        let people = IssuePage.assignees(["AB-2": .person("이하늘", avatar: URL(string: "https://secure.gravatar.com/avatar/x")), "AB-3": .nobody])
        #expect(people["AB-2"]?["source"] as? String == "\(AvatarURL.scheme)://secure.gravatar.com/avatar/x")
        #expect(people["AB-2"]?["letter"] as? String == "이" && people["AB-2"]?["label"] as? String == "\(localized("담당자")) 이하늘")
        #expect(people["AB-3"]?["name"] as? String == localized("담당자 없음") && people["AB-3"]?["isNobody"] as? Bool == true)
    }
}
