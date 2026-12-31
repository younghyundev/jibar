import Foundation
import JiraCore
import Synchronization

/// What is written in the demo. Kept until the app quits.
final class DemoStore: Sendable {
    static let shared = DemoStore()

    private struct File { let id: String, media: String, type: String, data: Data }
    private struct Comment { let id: String, issue: String, parent: Any?, body: [String: Any], time: Date }
    private struct Content: @unchecked Sendable {
        var titles: [String: String] = [:]
        var files: [File] = []
        var comments: [Comment] = []
    }
    private let content = Mutex(Content())

    func title(of key: String) -> String? { content.withLock { $0.titles[key] } }

    /// A new title, when the request has one.
    func keepTitle(_ request: URLRequest, of key: String) {
        guard request.httpMethod == "PUT", let title = (Self.object(request)["fields"] as? [String: Any])?["summary"] as? String else { return }
        content.withLock { $0.titles[key] = title }
    }

    func keepComment(_ request: URLRequest, on issue: String) -> [String: Any] {
        let id = content.withLock { content in
            let asked = Self.object(request), id = "\(100 + content.comments.count)"
            content.comments.append(Comment(id: id, issue: issue, parent: asked["parentId"], body: asked["body"] as? [String: Any] ?? [:], time: .now))
            return id
        }
        return ["id": id, "parentId": Self.object(request)["parentId"] as Any? ?? NSNull()]
    }

    func comments(on issue: String) -> [[String: Any]] {
        let content = content.withLock { $0 }
        return content.comments.filter { $0.issue == issue }.reversed().map { comment in
            let images = (comment.body["content"] as? [[String: Any]] ?? []).compactMap { node -> String? in
                let attributes = (node["content"] as? [[String: Any]])?.first?["attrs"] as? [String: Any], id = attributes?["id"] as? String
                return content.files.first { $0.media == id }.map { "<img src=\"/rest/api/3/attachment/content/\($0.id)\" alt=\"\(attributes?["alt"] as? String ?? "")\">" }
            }
            let time = comment.time.ISO8601Format()
            return ["id": comment.id, "parentId": comment.parent as Any? ?? NSNull(), "author": ["accountId": "1", "displayName": "이하늘"], "created": time, "updated": time,
                    "renderedBody": images.joined(), "body": comment.body]
        }
    }

    /// The file in a form of one part.
    func keepFile(_ form: Data) -> [[String: Any]] {
        let blank = Data("\r\n\r\n".utf8)
        guard let start = form.range(of: blank)?.upperBound, let end = form.range(of: Data("\r\n--".utf8), options: .backwards)?.lowerBound, start < end else { return [] }
        let head = String(decoding: form[..<start], as: UTF8.self), type = head.firstMatch(of: /Content-Type: (\S+)/).map { String($0.output.1) } ?? "image/png"
        let id = content.withLock { content in
            let id = "\(500 + content.files.count)"
            content.files.append(File(id: id, media: UUID().uuidString.lowercased(), type: type, data: form[start..<end]))
            return id
        }
        return [["id": id]]
    }

    func media(of file: String) -> String? { content.withLock { $0.files.first { $0.id == file }?.media } }
    func file(_ id: String) -> (type: String, data: Data)? { content.withLock { $0.files.first { $0.id == id }.map { ($0.type, $0.data) } } }

    private static func object(_ request: URLRequest) -> [String: Any] {
        request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
    }

    static func log(day: (Double) -> String) -> [[String: Any]] {
        func item(_ field: String, _ old: String?, _ new: String?) -> [String: Any] {
            let isDay = field == "duedate"
            return ["field": field, "fieldId": field, "from": isDay ? old as Any : NSNull(), "to": isDay ? new as Any : NSNull(), "fromString": old as Any, "toString": new as Any]
        }
        let steps: [(String, String, Double, [[String: Any]])] = [
            ("최바다", "3", 71, [item("priority", "Low", "Medium"), item("fixVersions", nil, "2.4.0")]), ("박가람", "2", 52, [item("assignee", nil, "이하늘"), item("duedate", day(2), day(6))]),
            ("이하늘", "1", 47, [item("summary", "첨부 빈 상태", "상담 목록에서 첨부가 없을 때 빈 상태를 보여 준다")]), ("박가람", "2", 23, [item("description", "전", "후")]),
            ("이하늘", "1", 3, [item("status", "대기 중", "작업 중")])]
        return steps.enumerated().map { index, step in
            ["id": "\(index)", "author": ["accountId": step.1, "displayName": step.0], "created": Date.now.addingTimeInterval(-3600 * step.2).ISO8601Format(), "items": step.3]
        }
    }
}
