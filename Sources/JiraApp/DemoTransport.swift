import AppKit
import JiraCore
import Synchronization

/// `--demo`: made-up data, no network and no Keychain, to look at the screens.
struct DemoTransport: Transport {
    static let site = Site("demo.atlassian.net")!

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let issue = url.deletingLastPathComponent().lastPathComponent
        DemoStore.shared.keepTitle(request, of: url.lastPathComponent)
        let answer: Any = switch url.lastPathComponent {
        case "search" where url.path().hasSuffix("project/search"): ["values": [["key": "DEMO"]]]
        case "bulk": ["values": Self.people]
        case "jql" where url.query()?.contains("fixVersion") == true: ["issues": Self.issues.dropLast().map { ["key": $0.key, "fields": ["summary": $0.summary, "status": $0.state, "assignee": Self.assignee(of: $0.key)]] as [String: Any] }]
        // Whoever isn't the one signed in has only their own.
        case "jql": ["issues": Self.issues.dropLast().filter { issue in url.query()?.contains("assignee%20%3D%20%222%22") != true || (Self.assignee(of: issue.key) as? [String: Any])?["accountId"] as? String == "2" }.map {
            ["key": $0.key, "fields": ["summary": $0.summary, "status": $0.state, "updated": "2026-12-23T10:00:00.000+0900", "duedate": $0.due as Any,
                                       "parent": $0.parent.map(Self.short) as Any]] as [String: Any]
        }]
        case "search" where url.path().contains("/user/"): Self.people
        case "label": ["values": ["web", "app"]]
        case "bulkfetch" where request.httpBody.map { String(decoding: $0, as: UTF8.self).contains("assignee") } == true: ["issues": Self.issues.map { ["key": $0.key, "fields": ["assignee": Self.assignee(of: $0.key)]] as [String: Any] }]
        case "bulkfetch": ["issues": Self.histories]
        case "tenant_info": ["cloudId": "demo"]
        case "graphql" where request.httpBody.map { String(decoding: $0, as: UTF8.self).contains("JiraAppReactors") } == true: Self.reactors
        case "graphql": inbox
        case "issueLinkType": ["issueLinkTypes": Self.linkTypes.map { ["id": $0.key, "name": $0.value.inward, "inward": $0.value.inward, "outward": $0.value.outward] }]
        case "issueLink": Self.link(request)
        case _ where url.path().contains("/issueLink/"): Self.linked.withLock { links in links.removeAll { $0.id == url.lastPathComponent }; return [:] as [String: Any] }
        case "myself": ["accountId": "1"]
        case _ where url.path().contains("/comment/"): comment("2", "이하늘", "")
        case "comment" where request.httpMethod == "POST": DemoStore.shared.keepComment(request, on: issue)
        case "changelog": ["values": DemoStore.log(day: Self.day), "total": 5]
        case _ where url.path().contains("/attachment/"): [:] as [String: Any]
        case "comment": ["total": 60 + DemoStore.shared.comments(on: issue).count, "comments": DemoStore.shared.comments(on: issue) + [
            comment("3", "박가람", "고맙습니다. 반영되면 다시 볼게요.", parent: 1),
            comment("4", "최바다", "배포는 다음 주입니다."),
            comment("2", "이하늘", "네, 오늘 안에 반영하겠습니다. <a href=\"https://demo.atlassian.net/browse/DEMO-7\">DEMO-7</a>도 함께 볼게요.", parent: 1),
            comment("1", "박가람", "<p>표 정렬이 깨져 보여요.</p><ul><li>Safari에서만 재현</li><li>폭 1024 이하</li></ul>")]]
        default: ["key": url.lastPathComponent, "id": "1", "fields": [
            "summary": DemoStore.shared.title(of: url.lastPathComponent) ?? Self.issue(url.lastPathComponent).summary, "creator": ["accountId": "2", "displayName": "박가람", "avatarUrls": ["48x48": Self.avatar]], "status": Self.issue(url.lastPathComponent).state,
            "issuetype": url.lastPathComponent == "DEMO-2" ? ["name": "에픽", "hierarchyLevel": 1] : ["name": "작업", "hierarchyLevel": 0],
            "subtasks": Self.below(url.lastPathComponent), "issuelinks": Self.links(url.lastPathComponent), "priority": ["id": "3", "name": "Medium"], "assignee": Self.assignee(of: url.lastPathComponent),
            "reporter": ["accountId": "2", "displayName": "박가람", "avatarUrls": ["48x48": Self.avatar]], "duedate": Self.issue(url.lastPathComponent).due as Any, "labels": ["web"],
            "customfield_1": JiraDay.text(.now.addingTimeInterval(-3 * 86400)), "customfield_2": [["name": "스프린트 12", "state": "active"]],
            "parent": url.lastPathComponent == "DEMO-2" ? NSNull() : Self.short("DEMO-2") as Any,
            "fixVersions": url.lastPathComponent == "DEMO-1" ? [Self.version] : [], "components": [["id": "1", "name": "FE"]], "created": "2026-12-20T10:00:00.000+0900", "updated": "2026-12-24T10:00:00.000+0900",
            "description": try JSONSerialization.jsonObject(with: Data(Self.document.utf8))],
            "editmeta": ["fields": ["summary": ["operations": ["set"]], "issuelinks": ["operations": ["add", "copy"]], "assignee": ["operations": ["set"]], "reporter": ["operations": ["set"]], "duedate": ["operations": ["set"]],
                "customfield_1": ["name": "시작 날짜", "schema": ["custom": "demo:datepicker"], "operations": ["set"]], "customfield_2": ["name": "스프린트", "schema": ["custom": "demo:gh-sprint"]],
                "fixVersions": ["operations": ["add", "remove"], "allowedValues": [Self.version, ["id": "2", "name": "2.5.0"]]], "labels": ["operations": ["add", "remove"]],
                "priority": ["operations": ["set"], "allowedValues": ["Urgent", "Highest", "High", "Medium", "Low", "Lowest", "No priority"].enumerated().map { ["id": "\($0.offset)", "name": $0.element] }],
                "components": ["operations": ["add", "remove"], "allowedValues": [["id": "1", "name": "FE"], ["id": "2", "name": "BE"]]]]],
            "transitions": Self.steps]
        }
        return (try JSONSerialization.data(withJSONObject: answer),
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    private static let document = """
    {"type":"doc","content":[
    {"type":"heading","attrs":{"level":3},"content":[{"type":"text","text":"배경"}]},
    {"type":"paragraph","content":[{"type":"text","text":"첨부가 없으면 "},{"type":"text","text":"undefined","marks":[{"type":"code"}]},{"type":"text","text":"가 그대로 보입니다. "},{"type":"mention","attrs":{"id":"1","text":"@이하늘"}},{"type":"text","text":" "},{"type":"status","attrs":{"text":"확인 필요","color":"yellow"}}]},
    {"type":"panel","attrs":{"panelType":"info"},"content":[{"type":"paragraph","content":[{"type":"text","text":"모바일 화면은 다른 티켓에서 다룹니다."}]}]},
    {"type":"heading","attrs":{"level":3},"content":[{"type":"text","text":"할 일"}]},
    {"type":"taskList","content":[{"type":"taskItem","attrs":{"state":"DONE"},"content":[{"type":"text","text":"문구 정하기"}]},{"type":"taskItem","attrs":{"state":"TODO"},"content":[{"type":"text","text":"빈 상태 화면 넣기"}]}]},
    {"type":"table","content":[{"type":"tableRow","content":[{"type":"tableHeader","content":[{"type":"paragraph","content":[{"type":"text","text":"상황"}]}]},{"type":"tableHeader","content":[{"type":"paragraph","content":[{"type":"text","text":"지금"}]}]},{"type":"tableHeader","content":[{"type":"paragraph","content":[{"type":"text","text":"바꿀 모습"}]}]}]},
    {"type":"tableRow","content":[{"type":"tableCell","content":[{"type":"paragraph","content":[{"type":"text","text":"첨부 없음"}]}]},{"type":"tableCell","attrs":{"background":"#ffebe6"},"content":[{"type":"paragraph","content":[{"type":"text","text":"undefined"}]}]},{"type":"tableCell","content":[{"type":"bulletList","content":[{"type":"listItem","content":[{"type":"paragraph","content":[{"type":"text","text":"「첨부 없음」"}]}]}]}]}]}]},
    {"type":"codeBlock","content":[{"type":"text","text":"if (!files.length)\\n  return <Empty />"}]},
    {"type":"expand","attrs":{"title":"참고"},"content":[{"type":"paragraph","content":[{"type":"text","text":"접힌 내용"}]}]},
    {"type":"blockquote","content":[{"type":"paragraph","content":[{"type":"text","text":"빈 칸보다 문구가 낫습니다."}]}]}]}
    """

    func upload(_ request: URLRequest, _ body: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, HTTPURLResponse) {
        for step in 1...4 { try await Task.sleep(for: .milliseconds(180)); progress(Double(step) / 4) }
        return (try JSONSerialization.data(withJSONObject: DemoStore.shared.keepFile(body)), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func head(of request: URLRequest) async throws -> HTTPURLResponse {
        let media = DemoStore.shared.media(of: request.url!.lastPathComponent)
        return HTTPURLResponse(url: request.url!, statusCode: media == nil ? 404 : 303, httpVersion: nil, headerFields: media.map { ["Location": "https://api.media.atlassian.com/file/\($0)/binary"] })!
    }

    func image(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        if let file = DemoStore.shared.file(request.url!.lastPathComponent) { return (file.data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": file.type])!) }
        guard request.url?.absoluteString == Self.avatar, let bitmap = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw URLError(.resourceUnavailable) }
        bitmap.setFillColor(CGColor(red: 0.2, green: 0.55, blue: 0.5, alpha: 1)); bitmap.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        bitmap.setFillColor(CGColor(red: 0.95, green: 0.85, blue: 0.7, alpha: 1)); bitmap.fillEllipse(in: CGRect(x: 14, y: 18, width: 20, height: 20)); bitmap.fillEllipse(in: CGRect(x: 6, y: -18, width: 36, height: 32))
        guard let picture = bitmap.makeImage(), let data = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) else { throw URLError(.resourceUnavailable) }
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!)
    }

    private static var people: [[String: Any]] { [["accountId": "1", "displayName": "이하늘"], ["accountId": "2", "displayName": "박가람", "avatarUrls": ["48x48": avatar]], ["accountId": "3", "displayName": "최바다"]] }
    private static let avatar = "https://secure.gravatar.com/avatar/demo"

    private func comment(_ id: String, _ author: String, _ html: String, parent: Int? = nil) -> [String: Any] {
        ["id": id, "parentId": parent as Any? ?? NSNull(), "author": ["accountId": ["이하늘": "1", "박가람": "2"][author] ?? "3", "displayName": author, "avatarUrls": author == "박가람" ? ["48x48": Self.avatar] : [:]], "created": "2026-12-24T09:0\(id):00.000+0900", "updated": "2026-12-24T09:0\(id):00.000+0900", "renderedBody": html,
         "body": author == "이하늘" ? ["type": "doc", "content": [["type": "paragraph", "content": [["type": "mention", "attrs": ["id": "2", "text": "@박가람"]], ["type": "text", "text": " 네, 오늘 안에 반영하겠습니다."]]]]] as [String: Any] : NSNull() as Any]
    }

    private struct DemoIssue {
        let key, summary, status, category: String
        var daysLeft: Double?
        var parent: String?
        var state: [String: Any] { ["name": status, "statusCategory": ["key": category]] }
        var due: String? { daysLeft.map { JiraDay.text(.now.addingTimeInterval($0 * 86400)) } }
    }

    private static let issues = [
        DemoIssue(key: "DEMO-7", summary: "첨부 목록 정렬", status: "완료", category: "done"),
        DemoIssue(key: "DEMO-1", summary: "상담 목록에서 첨부가 없을 때 빈 상태를 보여 준다", status: "작업 중", category: "indeterminate", daysLeft: 6, parent: "DEMO-2"),
        DemoIssue(key: "DEMO-4", summary: "알림 설정 화면", status: "작업 중", category: "indeterminate", daysLeft: -2),
        DemoIssue(key: "DEMO-3", summary: "로그인 화면 문구 수정", status: "대기 중", category: "new", parent: "DEMO-2"),
        DemoIssue(key: "DEMO-9", summary: "릴리즈 노트 정리", status: "대기 중", category: "new", daysLeft: 0),
        // The parent of the others.
        DemoIssue(key: "DEMO-2", summary: "상담 첨부 개선", status: "작업 중", category: "indeterminate")]
    private static var version: [String: Any] { ["id": "1", "name": "2.4.0", "released": false, "releaseDate": day(8)] }
    private static var steps: [[String: Any]] {
        [("할 일", "new"), ("보류", "new"), ("검수 중", "indeterminate"), ("완료", "done"), ("취소", "done")].map { name, category in
            ["id": name, "name": name, "to": ["name": name, "statusCategory": ["key": category]]]
        }
    }

    private static func short(_ key: String) -> [String: Any] { ["key": key, "fields": ["summary": issue(key).summary, "status": issue(key).state]] }
    private static func below(_ key: String) -> [[String: Any]] { key == "DEMO-1" ? ["DEMO-7", "DEMO-3"].map(short) : [] }
    private static func links(_ key: String) -> [[String: Any]] {
        linked.withLock { $0 }.filter { $0.inward == key || $0.outward == key }.map { link in
            let words = linkTypes[link.type]!, isInward = link.outward == key
            return ["id": link.id, "type": ["id": link.type, "inward": words.inward, "outward": words.outward], isInward ? "inwardIssue" : "outwardIssue": short(isInward ? link.inward : link.outward)]
        }
    }
    private static let linkTypes: [String: (inward: String, outward: String)] = ["1": (inward: "relates to", outward: "relates to"), "2": ("is blocked by", "blocks"), "3": ("is duplicated by", "duplicates"), "4": ("is cloned by", "clones"), "5": ("is caused by", "causes")]
    /// Changes until the app quits.
    private static let linked = Mutex([(id: "1", type: "1", inward: "DEMO-4", outward: "DEMO-1"), (id: "2", type: "2", inward: "DEMO-1", outward: "DEMO-9")])
    private static func link(_ request: URLRequest) -> [String: Any] {
        let asked = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: [String: String]] ?? [:]
        guard let type = asked["type"]?["id"], let inward = asked["inwardIssue"]?["key"], let outward = asked["outwardIssue"]?["key"] else { return [:] }
        linked.withLock { $0.append((id: "\(Int.random(in: 100...99999))", type: type, inward: inward, outward: outward)) }
        return [:]
    }
    private static func assignee(of key: String) -> Any {
        switch key {
        case "DEMO-3", "DEMO-4": ["accountId": "2", "displayName": "박가람", "avatarUrls": ["48x48": avatar]] as [String: Any]
        case "DEMO-9": NSNull()
        default: ["accountId": "1", "displayName": "이하늘"]
        }
    }
    private static func issue(_ key: String) -> DemoIssue { issues.first { $0.key == key } ?? issues[1] }

    private struct Update {
        let actor: String, issue: Int, state: String, minutes: Int
        /// Field, old and new.
        let changes: [(String, String?, String?)]
    }

    private static let updates = [
        Update(actor: "박가람", issue: 4, state: "unread", minutes: 190, changes: [("duedate", day(-6), day(-2)), ("status", "대기 중", "작업 중")]),
        Update(actor: "최바다", issue: 4, state: "unread", minutes: 240, changes: [("description", "전", "후")]),
        Update(actor: "최바다", issue: 3, state: "read", minutes: 1500, changes: [("assignee", "이하늘", "박가람")])]

    private static func day(_ days: Double) -> String { JiraDay.text(.now.addingTimeInterval(days * 86400)) }
    private static let start = Date.now
    private static func time(_ minutes: Int) -> String { start.addingTimeInterval(-60 * Double(minutes)).ISO8601Format() }

    private static var histories: [[String: Any]] {
        Dictionary(grouping: updates, by: \.issue).map { issue, updates in
            ["key": "DEMO-\(issue)", "changelog": ["histories": updates.map { update in
                ["id": "\(update.minutes)", "author": ["displayName": update.actor], "created": time(update.minutes), "items": update.changes.map { field, old, new in
                    let isDay = field == "duedate"
                    return ["field": field, "fieldId": field, "from": isDay ? old as Any : NSNull(), "to": isDay ? new as Any : NSNull(), "fromString": old as Any, "toString": new as Any] as [String: Any]
                }] as [String: Any]
            }]]
        }
    }

    private static var reactors: [String: Any] {
        func people(_ names: [String]) -> [String: Any] {
            ["edges": names.map { ["node": ["accountId": $0, "name": $0, "picture": $0 == "박가람" ? avatar : ""]] }]
        }
        return ["data": ["c0": people(["이하늘"]), "c1": people(["박가람", "최바다", "정가온"])]]
    }

    private var inbox: [String: Any] {
        // Without a text it is an update.
        let rows = [("박가람", "댓글을 남겼습니다", 1, "표 정렬이 깨져 보여요.", "unread", 10), ("이하늘", "댓글을 남겼습니다", 1, "저도 같은 증상이 있어요.", "unread", 32),
                    ("이하늘", "회원님을 멘션했습니다", 9, "@나 확인 부탁드려요", "unread", 150), ("최바다", "님이 회원님의 댓글에 반응했습니다", 9, "릴리즈 노트 초안을 올렸습니다.", "unread", 170)]
            + Self.updates.map { ($0.actor, "\($0.actor) 님이 작업을 업데이트했습니다", $0.issue, "", $0.state, $0.minutes) }
        let nodes = rows.enumerated().map { index, row -> [String: Any] in
            let document = "{\"type\":\"doc\",\"content\":[{\"type\":\"text\",\"text\":\"\(row.3)\"}]}"
            let isUpdate = row.3.isEmpty
            let type = isUpdate ? "updated" : row.1.contains("반응") ? "reacted" : "created"
            return ["headNotification": ["notificationId": "\(index)", "timestamp": Self.time(row.5), "readState": row.4,
                "content": ["type": type, "message": row.1, "url": "https://demo.atlassian.net/browse/DEMO-\(row.2)\(isUpdate ? "" : "?focusedCommentId=1")",
                    "bodyItems": isUpdate ? [] : [["document": ["format": "ADF", "data": document]]], "entity": ["title": Self.issue("DEMO-\(row.2)").summary], "actor": ["displayName": row.0, "avatarURL": row.0 == "박가람" ? Self.avatar : ""]]]]
        }
        return ["data": ["notifications": ["recent": ["nodes": nodes], "unread": ["nodes": []], "markNotificationsByIdsAsRead": "ok"]]]
    }
}
