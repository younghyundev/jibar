import Foundation

/// What Slack puts after the text of a message it hands to Jira: the app the message was written with, and its files.
/// Only the exact shapes Slack writes count, so nothing anyone typed is taken out of a comment.
struct SlackNote: Equatable, Sendable {
    struct File: Equatable, Sendable {
        let name: String
        let address: String
    }

    /// Empty when Slack gave Jira only an ID.
    var app: String?
    var files: [File] = []

    private typealias Node = [String: Any]

    /// The document without its note. One that would have nothing left to show stays whole.
    static func split(_ document: [String: Any]) -> (document: [String: Any], note: SlackNote) {
        var blocks = document["content"] as? [Node] ?? [], note = SlackNote()
        if blocks.count >= 2, isTitle(blocks[blocks.count - 2]), let files = files(in: blocks[blocks.count - 1]) {
            note.files = files
            blocks.removeLast(2)
        }
        if let last = blocks.last, let (rest, app) = takeApp(from: last) {
            note.app = app
            blocks.removeLast()
            if let rest { blocks.append(rest) }
        }
        guard note != SlackNote(), !blocks.isEmpty || !note.files.isEmpty else { return (document, SlackNote()) }
        return (document.merging(["content": blocks]) { $1 }, note)
    }

    /// "Attachments" in bold, alone in its paragraph.
    private static func isTitle(_ node: Node) -> Bool {
        guard node["type"] as? String == "paragraph", let content = node["content"] as? [Node], content.count == 1 else { return false }
        return isStrong(content[0]) && text(content[0]) == "Attachments"
    }

    /// Nil unless each item is one file on Slack.
    private static func files(in node: Node) -> [File]? {
        guard node["type"] as? String == "bulletList", let items = node["content"] as? [Node], !items.isEmpty else { return nil }
        let files = items.compactMap { item -> File? in
            guard let blocks = item["content"] as? [Node], blocks.count == 1, let inline = blocks[0]["content"] as? [Node], inline.count == 1, inline[0]["type"] as? String == "inlineCard",
                  let address = (inline[0]["attrs"] as? Node)?["url"] as? String, let url = slackURL(address), url.path().hasPrefix("/files/") else { return nil }
            // /files/<who>/<file>/<name>
            let parts = url.pathComponents, name = parts.count > 4 ? parts[4].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return File(name: name.isEmpty || name == "/" ? localized("Slack 파일") : name, address: address)
        }
        return files.count == items.count ? files : nil
    }

    /// "Sent using @Claude" at the end of a paragraph, and the paragraph without it; that is nil when nothing else was in it.
    private static func takeApp(from node: Node) -> (rest: Node?, app: String)? {
        guard node["type"] as? String == "paragraph", var content = node["content"] as? [Node] else { return nil }
        func dropBlank() { while let last = content.last, last["type"] as? String == "text", text(last).isEmpty { content.removeLast() } }
        dropBlank()
        guard let last = content.popLast(), content.last.map({ $0["type"] as? String == "text" && text($0).isEmpty }) == true else { return nil }
        let name = text(last), isID = name.wholeMatch(of: /@user-[UW][A-Z0-9]+/) != nil
        guard name.count > 1, name.hasPrefix("@"), !name.contains(where: \.isNewline), isOfTeam(last) || isID && isStrong(last) else { return nil }
        dropBlank()
        guard let words = content.last, isStrong(words), ["다음을 사용하여 보냄", "Sent using"].contains(text(words)) else { return nil }
        content.removeLast()
        dropBlank()
        if let last = content.last, let words = last["text"] as? String, let end = words.lastIndex(where: { !$0.isWhitespace }) {
            content[content.count - 1] = last.merging(["text": String(words[...end])]) { $1 }
        }
        return (content.isEmpty ? nil : node.merging(["content": content]) { $1 }, isID ? "" : String(name.dropFirst()))
    }

    private static func text(_ node: Node) -> String { (node["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func isStrong(_ node: Node) -> Bool { marks(node).contains { $0["type"] as? String == "strong" } }
    /// A link to a member, which an app is on Slack.
    private static func isOfTeam(_ node: Node) -> Bool { marks(node).contains { $0["type"] as? String == "link" && (($0["attrs"] as? Node)?["href"] as? String).flatMap(slackURL)?.path().hasPrefix("/team/") == true } }
    private static func marks(_ node: Node) -> [Node] { node["marks"] as? [Node] ?? [] }

    /// The address of a message. Other services may have their comments on Jira too.
    static func message(_ address: String) -> URL? { slackURL(address).flatMap { $0.path().wholeMatch(of: /\/archives\/[A-Za-z0-9]+\/p[0-9]+/) != nil ? $0 : nil } }

    private static func slackURL(_ address: String) -> URL? {
        guard let url = URL(string: address), url.scheme == "https", url.user() == nil, url.port == nil, let host = url.host()?.lowercased(), host == "slack.com" || host.hasSuffix(".slack.com") else { return nil }
        return url
    }
}
