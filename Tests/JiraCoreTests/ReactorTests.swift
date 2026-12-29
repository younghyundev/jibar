import Foundation
import Testing
@testable import JiraCore

@Suite @MainActor struct ReactorTests {
    private let transport = FakeTransport()
    private let answer = """
    {"data":{"c0":{"edges":[{"node":{"accountId":"a","name":"박가람","picture":"https://avatar-management--avatars.us-west-2.prod.public.atl-paas.net/x"}},{"node":{"accountId":"a","name":"박가람"}},
      null,{"node":{}},{"node":{"accountId":"b","name":"최바다","picture":"https://example.com/x"}}]},"c1":{"edges":[]},"c2":null}}
    """

    @Test func asksOnceForAllComments() async throws {
        transport.on("JiraAppReactors", answer)
        let found = try await client(transport).reactors(issueID: "10", comments: ["1", "2", "3"], cloudID: "c")
        // Once each, without those who have no name.
        #expect(found.keys.sorted() == ["1"] && found["1"]?.map(\.name) == ["박가람", "최바다"])
        #expect(found["1"]?[0].avatar != nil && found["1"]?[1].avatar == nil)
        let request = try #require(transport.requests("JiraAppReactors").first)
        #expect((FakeTransport.body(request)["variables"] as? [String: String]) == ["c0": "ari:cloud:jira:c:issue-comment/10/1", "c1": "ari:cloud:jira:c:issue-comment/10/2", "c2": "ari:cloud:jira:c:issue-comment/10/3"])
        #expect(request.value(forHTTPHeaderField: "X-Query-Context") == "ari:cloud:platform::site/c")
    }

    @Test func asksNothingItCannotAsk() async throws {
        #expect(try await client(transport).reactors(issueID: "10", comments: [], cloudID: "c").isEmpty)
        #expect(try await client(transport).reactors(issueID: "10", comments: ["1", "x/2"], cloudID: "c").isEmpty)
        #expect(transport.requests("JiraAppReactors").isEmpty)
    }

    /// The issue is shown all the same when the query is gone.
    @Test(arguments: [true, false]) func theIssueDoesWithout(_ isThere: Bool) async {
        transport.on("/rest/api/3/issue/AB-1", issueJSON.replacing("{\"key\":\"AB-1\",", with: "{\"key\":\"AB-1\",\"id\":\"10\","))
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        transport.on("/_edge/tenant_info", #"{"cloudId":"c"}"#)
        transport.on("JiraAppReactors", isThere ? answer : #"{"errors":[{"message":"no such field"}]}"#)
        let model = AppModel()
        model.connect(client(transport))
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { !transport.requests("JiraAppReactors").isEmpty && (!isThere || model.open?.reactors.isEmpty == false) })
        #expect(model.open?.issue != nil && model.open?.comments?.comments.count == 2 && model.open?.error == nil)
        #expect(model.open?.reactors.keys.sorted() == (isThere ? ["1"] : []))
    }

    @Test func saysWhoReacted() {
        func text(_ names: String...) -> String? { IssuePage.reactorLines(["1": names.map { Reactor(name: $0) }]).first?["text"] as? String }
        #expect(text() == nil)
        #expect(text("가") == "가 님이 반응했습니다")
        #expect(text("가", "나") == "가, 나 님이 반응했습니다")
        #expect(text("가", "나", "다", "라") == "가, 나 외 2명이 반응했습니다")
        #expect((IssuePage.reactorLines(["1": ["가", "나", "다", "라"].map { Reactor(name: $0) }]).first?["faces"] as? [Any])?.count == 3)
    }
}
