import AppKit
import JiraCore

/// `--demo`: made-up data, no network and no Keychain, to look at the screens.
struct DemoTransport: Transport {
    static let site = Site("demo.atlassian.net")!

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let answer: Any = switch url.lastPathComponent {
        case "search" where url.path().hasSuffix("project/search"): ["values": [["key": "DEMO"]]]
        case "jql": ["issues": [("DEMO-7", "첨부 목록 정렬", "완료", "done"), ("DEMO-1", "상담 목록에서 첨부가 없을 때 빈 상태를 보여 준다", "작업 중", "indeterminate"),
                                   ("DEMO-3", "로그인 화면 문구 수정", "대기 중", "new"), ("DEMO-4", "알림 설정 화면", "작업 중", "indeterminate")].map {
            ["key": $0.0, "fields": ["summary": $0.1, "status": ["name": $0.2, "statusCategory": ["key": $0.3]], "updated": "2026-12-23T10:00:00.000+0900"]] as [String: Any]
        }]
        case "search" where url.path().contains("/user/"): [["accountId": "1", "displayName": "이하늘"], ["accountId": "2", "displayName": "박가람", "avatarUrls": ["48x48": Self.avatar]], ["accountId": "3", "displayName": "최바다"]]
        case "label": ["values": ["web", "app"]]
        case "tenant_info": ["cloudId": "demo"]
        case "graphql": inbox
        case "myself": ["accountId": "1"]
        case _ where url.path().contains("/comment/"): comment("2", "이하늘", "")
        case "comment" where request.httpMethod == "POST": ["id": "2"]
        case "comment": ["total": 60, "comments": [
            comment("3", "박가람", "고맙습니다. 반영되면 다시 볼게요.", parent: 1),
            comment("4", "최바다", "배포는 다음 주입니다."),
            comment("2", "이하늘", "네, 오늘 안에 반영하겠습니다. <a href=\"https://demo.atlassian.net/browse/DEMO-7\">DEMO-7</a>도 함께 볼게요.", parent: 1),
            comment("1", "박가람", "<p>표 정렬이 깨져 보여요.</p><ul><li>Safari에서만 재현</li><li>폭 1024 이하</li></ul>")]]
        default: ["key": url.lastPathComponent, "fields": [
            "summary": url.lastPathComponent == "DEMO-2" ? "상담 첨부 개선" : "상담 목록에서 첨부가 없을 때 빈 상태를 보여 준다", "status": url.lastPathComponent == "DEMO-7" ? ["name": "완료", "statusCategory": ["key": "done"]] : ["name": "작업 중", "statusCategory": ["key": "indeterminate"]] as [String: Any],
            "issuetype": ["name": "작업"], "priority": ["id": "3", "name": "Medium"], "assignee": ["accountId": "1", "displayName": "이하늘"],
            "reporter": ["accountId": "2", "displayName": "박가람", "avatarUrls": ["48x48": Self.avatar]], "duedate": JiraDay.text(.now.addingTimeInterval(6 * 86400)), "labels": ["web"],
            "customfield_1": JiraDay.text(.now.addingTimeInterval(-3 * 86400)), "customfield_2": [["name": "스프린트 12", "state": "active"]],
            "parent": url.lastPathComponent == "DEMO-2" ? NSNull() : ["key": "DEMO-2", "fields": ["summary": "상담 첨부 개선"]] as Any,
            "components": [["id": "1", "name": "FE"]], "created": "2026-12-20T10:00:00.000+0900", "updated": "2026-12-24T10:00:00.000+0900",
            "description": try JSONSerialization.jsonObject(with: Data(Self.document.utf8))],
            "editmeta": ["fields": ["assignee": ["operations": ["set"]], "reporter": ["operations": ["set"]], "duedate": ["operations": ["set"]],
                "customfield_1": ["name": "시작 날짜", "schema": ["custom": "demo:datepicker"], "operations": ["set"]], "customfield_2": ["name": "스프린트", "schema": ["custom": "demo:gh-sprint"]],
                "fixVersions": ["operations": ["add", "remove"], "allowedValues": [["id": "1", "name": "1.4.0"]]], "labels": ["operations": ["add", "remove"]],
                "priority": ["operations": ["set"], "allowedValues": [["id": "2", "name": "High"], ["id": "3", "name": "Medium"]]],
                "components": ["operations": ["add", "remove"], "allowedValues": [["id": "1", "name": "FE"], ["id": "2", "name": "BE"]]]]],
            "transitions": [["id": "1", "name": "검수 요청", "to": ["name": "검수 중"]], ["id": "2", "name": "완료", "to": ["name": "완료"]]]]
        }
        return (try JSONSerialization.data(withJSONObject: answer),
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    private static let document = """
    {"type":"doc","content":[
    {"type":"heading","attrs":{"level":3},"content":[{"type":"text","text":"배경"}]},
    {"type":"paragraph","content":[{"type":"text","text":"첨부가 없으면 "},{"type":"text","text":"undefined","marks":[{"type":"code"}]},{"type":"text","text":"가 그대로 보입니다. "},{"type":"mention","attrs":{"text":"@이하늘"}},{"type":"text","text":" "},{"type":"status","attrs":{"text":"확인 필요","color":"yellow"}}]},
    {"type":"panel","attrs":{"panelType":"info"},"content":[{"type":"paragraph","content":[{"type":"text","text":"모바일 화면은 다른 이슈에서 다룹니다."}]}]},
    {"type":"heading","attrs":{"level":3},"content":[{"type":"text","text":"할 일"}]},
    {"type":"taskList","content":[{"type":"taskItem","attrs":{"state":"DONE"},"content":[{"type":"text","text":"문구 정하기"}]},{"type":"taskItem","attrs":{"state":"TODO"},"content":[{"type":"text","text":"빈 상태 화면 넣기"}]}]},
    {"type":"table","content":[{"type":"tableRow","content":[{"type":"tableHeader","content":[{"type":"paragraph","content":[{"type":"text","text":"상황"}]}]},{"type":"tableHeader","content":[{"type":"paragraph","content":[{"type":"text","text":"지금"}]}]},{"type":"tableHeader","content":[{"type":"paragraph","content":[{"type":"text","text":"바꿀 모습"}]}]}]},
    {"type":"tableRow","content":[{"type":"tableCell","content":[{"type":"paragraph","content":[{"type":"text","text":"첨부 없음"}]}]},{"type":"tableCell","attrs":{"background":"#ffebe6"},"content":[{"type":"paragraph","content":[{"type":"text","text":"undefined"}]}]},{"type":"tableCell","content":[{"type":"bulletList","content":[{"type":"listItem","content":[{"type":"paragraph","content":[{"type":"text","text":"「첨부 없음」"}]}]}]}]}]}]},
    {"type":"codeBlock","content":[{"type":"text","text":"if (!files.length)\\n  return <Empty />"}]},
    {"type":"expand","attrs":{"title":"참고"},"content":[{"type":"paragraph","content":[{"type":"text","text":"접힌 내용"}]}]},
    {"type":"blockquote","content":[{"type":"paragraph","content":[{"type":"text","text":"빈 칸보다 문구가 낫습니다."}]}]}]}
    """

    func image(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        guard request.url?.absoluteString == Self.avatar, let bitmap = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw URLError(.resourceUnavailable) }
        bitmap.setFillColor(CGColor(red: 0.2, green: 0.55, blue: 0.5, alpha: 1)); bitmap.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        bitmap.setFillColor(CGColor(red: 0.95, green: 0.85, blue: 0.7, alpha: 1)); bitmap.fillEllipse(in: CGRect(x: 14, y: 18, width: 20, height: 20)); bitmap.fillEllipse(in: CGRect(x: 6, y: -18, width: 36, height: 32))
        guard let picture = bitmap.makeImage(), let data = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) else { throw URLError(.resourceUnavailable) }
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!)
    }

    private static let avatar = "https://secure.gravatar.com/avatar/demo"

    private func comment(_ id: String, _ author: String, _ html: String, parent: Int? = nil) -> [String: Any] {
        ["id": id, "parentId": parent as Any? ?? NSNull(), "author": ["accountId": author == "이하늘" ? "1" : "2", "displayName": author, "avatarUrls": author == "박가람" ? ["48x48": Self.avatar] : [:]], "created": "2026-12-24T09:0\(id):00.000+0900", "updated": "2026-12-24T09:0\(id):00.000+0900", "renderedBody": html,
         "body": author == "이하늘" ? ["type": "doc", "content": [["type": "paragraph", "content": [["type": "mention", "attrs": ["id": "2", "text": "@박가람"]], ["type": "text", "text": " 네, 오늘 안에 반영하겠습니다."]]]]] as [String: Any] : NSNull() as Any]
    }

    private var inbox: [String: Any] {
        let rows = [("박가람", "댓글을 남겼습니다", "상담 목록에서 첨부가 없을 때 빈 상태를 보여 준다", "표 정렬이 깨져 보여요.", "unread"),
                    ("이하늘", "회원님을 멘션했습니다", "릴리즈 노트 정리", "@나 확인 부탁드려요", "unread"),
                    ("최바다", "상태를 변경했습니다", "로그인 화면 문구 수정", "", "read")]
        let nodes = rows.enumerated().map { index, row -> [String: Any] in
            let document = "{\"type\":\"doc\",\"content\":[{\"type\":\"text\",\"text\":\"\(row.3)\"}]}"
            return ["headNotification": ["notificationId": "\(index)", "timestamp": "2026-12-24T0\(3 - index):00:00.000Z", "readState": row.4,
                "content": ["message": row.1, "url": "https://demo.atlassian.net/browse/DEMO-\(index + 1)?focusedCommentId=1",
                    "bodyItems": [["document": ["format": "ADF", "data": document]]], "entity": ["title": row.2], "actor": ["displayName": row.0, "avatarURL": row.0 == "박가람" ? Self.avatar : ""]]]]
        }
        return ["data": ["notifications": ["recent": ["nodes": nodes], "unread": ["nodes": []], "markNotificationsByIdsAsRead": "ok"]]]
    }
}
