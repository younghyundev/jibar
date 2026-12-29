import Foundation
import Testing
@testable import JiraCore

@Suite struct ClientTests {
    let transport = FakeTransport()

    @Test func readsTheInboxOfTheSite() async throws {
        transport.on("JiraAppInbox", inbox([("n1", "unread")]))
        let notice = try #require(try await client(transport).inbox(cloudID: "cloud").notices.first)
        #expect(notice.issue == IssueLink(key: "AB-1", commentID: "77"))
        #expect(notice.excerpt == "확인 부탁" && notice.actor == "홍길동" && !notice.isRead && notice.date != nil)
        let request = try #require(transport.requests("JiraAppInbox").first)
        #expect((FakeTransport.body(request)["variables"] as? [String: Any])?["site"] as? String == "ari:cloud:platform::site/cloud")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Basic " + Data("a@b.c:t".utf8).base64EncodedString())
    }

    @Test func addsUnreadOnesThatLeftTheRecentList() async throws {
        transport.on("JiraAppInbox", inbox([("a", "unread"), ("b", "read")], moreUnread: ["c-old"], hasMore: true))
        let result = try await client(transport).inbox(cloudID: "c")
        #expect(Set(result.notices.map(\.id)) == ["a", "b", "c-old"] && result.notices.last?.id == "c-old" && result.hasMoreUnread)
    }

    @Test func markingNeedsAnAnswer() async {
        transport.on("JiraAppMarkRead", #"{"data":{"notifications":null}}"#)
        await #expect(throws: JiraError.badResponse) { try await client(transport).markRead(["a"], cloudID: "c") }
    }

    @Test func graphQLProblemsAreErrors() async throws {
        transport.on("JiraAppInbox", #"{"errors":[{"message":"nope"}],"data":{"notifications":null}}"#)
        await #expect(throws: JiraError.api("nope")) { try await client(transport).inbox(cloudID: "c") }
        // Only what it can do without is refused.
        let good = inbox([("a", "read")])
        transport.on("JiraAppInbox") { ("\(FakeTransport.body($0)["query"]!)".contains("analyticsAttributes") ? (200, #"{"errors":[{"message":"no such field"}]}"#) : (200, good)) }
        #expect(try await client(transport).inbox(cloudID: "c").notices.map(\.id) == ["a"])
    }

    @Test func readsIssuesAndComments() async throws {
        transport.on("/rest/api/3/issue/AB-1", issueJSON)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        let issue = try await client(transport).issue("AB-1")
        #expect(issue.status == "작업 중" && issue.assignee == nil && issue.description == .jira("<p>본문</p>"))
        let page = try await client(transport).comments("AB-1")
        #expect(page.comments.map(\.id) == ["1", "2"] && page.comments.map(\.edited) == [true, false] && page.olderCount == 1)
    }

    @Test func searchEscapesTheQuery() async throws {
        transport.on("/rest/api/3/search/jql", "{\"issues\":[\(issueJSON)]}")
        let notice = try #require(try await client(transport).recentIssues().first)
        #expect(notice.id == "search:AB-1@2026-12-23T11:32:51.311+0900" && notice.isRead && notice.source == .search)
        let query = try #require(transport.requests("/rest/api/3/search/jql").first?.url?.query())
        #expect(query.contains("jql=updated%20%3E%3D%20-7d") || query.contains("jql=updated%20%3E=%20-7d"))
    }

    @Test(arguments: [(401, JiraError.unauthorized), (403, .forbidden), (404, .notFound), (429, .rateLimited(retryAfter: 300)), (503, .server(503))])
    func statuses(status: Int, error: JiraError) async {
        transport.on("/rest/api/3/issue/AB-1", status, "{}")
        await #expect(throws: error) { try await client(transport).issue("AB-1") }
    }

    @Test func postsAComment() async throws {
        transport.on("POST /rest/api/3/issue/AB-1/comment", 201, #"{"id":"99"}"#)
        #expect(try await client(transport).addComment("안녕", to: "AB-1").id == "99")
        let request = try #require(transport.requests("POST /rest/api/3/issue/AB-1/comment").first)
        #expect((FakeTransport.body(request)["body"] as? [String: Any])?["type"] as? String == "doc")
    }

    @Test func aCommentWithoutAnAnswerIsUnconfirmed() async {
        let key = "POST /rest/api/3/issue/AB-1/comment"
        transport.on(key, 502, "")
        await #expect(throws: JiraError.unconfirmed) { try await client(transport).addComment("x", to: "AB-1") }
        for code in [URLError.Code.timedOut, .networkConnectionLost, .cancelled] {
            transport.on(key) { _ in throw URLError(code) }
            await #expect(throws: JiraError.unconfirmed) { try await client(transport).addComment("x", to: "AB-1") }
        }
        transport.on(key) { _ in throw URLError(.notConnectedToInternet) }
        await #expect { try await client(transport).addComment("x", to: "AB-1") } throws: { if case JiraError.network = $0 { true } else { false } }
        transport.on(key, 400, #"{"errorMessages":["너무 깁니다"]}"#)
        await #expect(throws: JiraError.api("너무 깁니다")) { try await client(transport).addComment("x", to: "AB-1") }
    }
}
