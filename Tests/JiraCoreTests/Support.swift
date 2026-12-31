import Foundation
@testable import JiraCore

let site = Site("example.atlassian.net")!

/// Answers by URL path (or GraphQL operation name) and records what was asked.
final class FakeTransport: Transport, @unchecked Sendable {
    typealias Answer = @Sendable (URLRequest) throws -> (Int, String)
    private let lock = NSLock()
    private var answers: [String: Answer] = [:]
    private var log: [URLRequest] = []

    func on(_ key: String, _ body: String) { on(key, 200, body) }
    func on(_ key: String, _ status: Int, _ body: String) { on(key) { _ in (status, body) } }
    func on(_ key: String, _ answer: @escaping Answer) { lock.withLock { answers[key] = answer } }
    func requests(_ key: String) -> [URLRequest] { lock.withLock { log }.filter { Self.key($0) == key } }

    static func key(_ request: URLRequest) -> String {
        if request.url == JiraClient.graphQL { return body(request)["operationName"] as! String }
        return (request.httpMethod == "GET" ? "" : request.httpMethod! + " ") + request.url!.path()
    }
    static func body(_ request: URLRequest) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
    }

    func image(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) { try await send(request) }

    func upload(_ request: URLRequest, _ body: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.httpBody = body
        progress(0.5)
        return try await send(request)
    }

    /// With a status of 303 the answer is where it sends to.
    func head(of request: URLRequest) async throws -> HTTPURLResponse {
        let (data, response) = try await send(request)
        return HTTPURLResponse(url: request.url!, statusCode: response.statusCode, httpVersion: nil, headerFields: ["Location": String(decoding: data, as: UTF8.self)])!
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer = lock.withLock { log.append(request); return answers[Self.key(request)] }
        let (status, body) = try answer?(request) ?? (404, "{}")
        let headers = status == 429 ? ["Retry-After": "300"] : ["Content-Type": "application/json"]
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
    }
}

func client(_ transport: Transport, email: String = "a@b.c") -> JiraClient {
    JiraClient(site: site, credentials: Credentials(email: email, token: "t"), transport: transport)
}

func inbox(_ items: [(id: String, state: String)], moreUnread: [String] = [], hasMore: Bool = false) -> String {
    "{\"errors\":[{\"message\":\"Warning : x\"}],\"data\":{\"notifications\":{\"recent\":{\"nodes\":[\(nodes(items))]},"
        + "\"unread\":{\"pageInfo\":{\"hasNextPage\":\(hasMore)},\"nodes\":[\(nodes(items.filter { $0.state == "unread" } + moreUnread.map { ($0, "unread") }))]}}}}"
}

/// An ID ending in "-old" is dated last month.
private func nodes(_ items: [(id: String, state: String)]) -> String {
    items.map { """
    {"headNotification":{"notificationId":"\($0.id)","timestamp":"2026-\($0.id.hasSuffix("-old") ? "11" : "12")-24T06:53:41.041Z","readState":"\($0.state)","content":{
     "message":"댓글을 남겼습니다","url":"https://example.atlassian.net/browse/AB-1?focusedCommentId=77",
     "bodyItems":[{"document":{"format":"ADF","data":"{\\"type\\":\\"doc\\",\\"content\\":[{\\"type\\":\\"paragraph\\",\\"content\\":[{\\"type\\":\\"text\\",\\"text\\":\\"확인 부탁\\"}]}]}"}}],
     "entity":{"title":"제목"},"actor":{"displayName":"홍길동"}}}}
    """ }.joined(separator: ",")
}

let issueJSON = """
{"key":"AB-1","fields":{"summary":"요약","status":{"name":"작업 중","statusCategory":{"key":"indeterminate"}},"assignee":null,
"updated":"2026-12-23T11:32:51.311+0900"},"renderedFields":{"description":"<p>본문</p>"}}
"""
let commentsJSON = """
{"total":3,"comments":[{"id":"2","author":{"displayName":"나"},"created":"2026-12-23T12:00:00.000+0900","updated":"2026-12-23T12:00:00.000+0900","renderedBody":"둘"},
{"id":"1","created":"2026-12-23T11:00:00.000+0900","updated":"2026-12-23T11:30:00.000+0900","renderedBody":"하나"}]}
"""

@MainActor func waitUntil(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}
