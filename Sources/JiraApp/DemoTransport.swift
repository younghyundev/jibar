import Foundation
import JiraCore

/// `--demo`: made-up data, no network and no Keychain, to look at the screens.
struct DemoTransport: Transport {
    static let site = Site("demo.atlassian.net")!

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let answer: Any = switch url.lastPathComponent {
        case "tenant_info": ["cloudId": "demo"]
        case "graphql": inbox
        case "comment" where request.httpMethod == "POST": ["id": "2"]
        case "comment": ["total": 60, "comments": [
            comment("2", "이하늘", "네, 오늘 안에 반영하겠습니다. <a href=\"https://demo.atlassian.net/browse/DEMO-7\">DEMO-7</a>도 함께 볼게요."),
            comment("1", "박가람", "<p>표 정렬이 깨져 보여요.</p><ul><li>Safari에서만 재현</li><li>폭 1024 이하</li></ul>")]]
        default: ["key": url.lastPathComponent, "fields": [
            "summary": "상담 목록에서 첨부가 없을 때 빈 상태를 보여 준다", "status": ["name": "작업 중", "statusCategory": ["key": "indeterminate"]],
            "issuetype": ["name": "작업"], "priority": ["name": "Medium"], "assignee": ["displayName": "이하늘"],
            "reporter": ["displayName": "박가람"], "updated": "2026-12-24T10:00:00.000+0900"],
            "renderedFields": ["description": """
            <h2>배경</h2><p>첨부가 없으면 <tt>undefined</tt>가 그대로 보입니다.</p>
            <table><tbody><tr><th>상황</th><th>지금</th><th>바꿀 모습</th></tr><tr><td>첨부 없음</td><td>undefined</td><td>「첨부 없음」</td></tr></tbody></table>
            <pre>if (!files.length) return &lt;Empty /&gt;</pre>
            """]]
        }
        return (try JSONSerialization.data(withJSONObject: answer),
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func image(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) { throw URLError(.resourceUnavailable) }

    private func comment(_ id: String, _ author: String, _ html: String) -> [String: Any] {
        ["id": id, "author": ["displayName": author], "created": "2026-12-24T09:0\(id):00.000+0900", "renderedBody": html]
    }

    private var inbox: [String: Any] {
        let rows = [("박가람", "댓글을 남겼습니다", "상담 목록에서 첨부가 없을 때 빈 상태를 보여 준다", "표 정렬이 깨져 보여요.", "unread"),
                    ("이하늘", "회원님을 멘션했습니다", "릴리즈 노트 정리", "@나 확인 부탁드려요", "unread"),
                    ("최바다", "상태를 변경했습니다", "로그인 화면 문구 수정", "", "read")]
        let nodes = rows.enumerated().map { index, row -> [String: Any] in
            let document = "{\"type\":\"doc\",\"content\":[{\"type\":\"text\",\"text\":\"\(row.3)\"}]}"
            return ["headNotification": ["notificationId": "\(index)", "timestamp": "2026-12-24T0\(3 - index):00:00.000Z", "readState": row.4,
                "content": ["message": row.1, "url": "https://demo.atlassian.net/browse/DEMO-\(index + 1)?focusedCommentId=1",
                    "bodyItems": [["document": ["format": "ADF", "data": document]]], "entity": ["title": row.2], "actor": ["displayName": row.0]]]]
        }
        return ["data": ["notifications": ["recent": ["nodes": nodes], "unread": ["nodes": []], "markNotificationsByIdsAsRead": "ok"]]]
    }
}
