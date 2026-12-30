import Foundation

/// Atlassian Document Format, the JSON tree Jira stores comments in.
public enum ADF {
    /// Plain text as a document: a blank line starts a paragraph, a line break stays one, URLs become links.
    /// Nil when there is nothing but white space.
    public static func document(from text: String, mentions: Mentions = Mentions()) -> [String: Any]? {
        var lines: [[Mentions.Piece]] = [[]]
        for piece in mentions.pieces(of: text) {
            guard case .text(let text) = piece else { lines[lines.count - 1].append(piece); continue }
            for (index, part) in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").enumerated() {
                if index > 0 { lines.append([]) }
                if !part.isEmpty { lines[lines.count - 1].append(.text(part)) }
            }
        }
        let paragraphs = lines.split { $0.allSatisfy { if case .text(let text) = $0 { text.allSatisfy(\.isWhitespace) } else { false } } }
        guard !paragraphs.isEmpty else { return nil }
        let content = paragraphs.map { lines -> [String: Any] in
            let inline = lines.enumerated().flatMap { index, line in
                (index == 0 ? [] : [["type": "hardBreak"]]) + line.flatMap(nodes)
            }
            return ["type": "paragraph", "content": inline]
        }
        return ["type": "doc", "version": 1, "content": content]
    }

    private static func nodes(_ piece: Mentions.Piece) -> [[String: Any]] {
        switch piece {
        case .text(let text): inlineNodes(text)
        case .person(let person): [["type": "mention", "attrs": ["id": person.id, "text": Mentions.token(person)]]]
        }
    }

    private static func inlineNodes(_ line: String) -> [[String: Any]] {
        var nodes: [[String: Any]] = []
        var rest = line[...]
        // Hangul ends a URL: Korean particles are written right after it.
        while let match = rest.firstMatch(of: /https?:\/\/[^\s<>"'\p{Hangul}]+/) {
            var url = match.output
            while let last = url.last, ".,;:!?".contains(last) || (last == ")" && !url.contains("(")) { url.removeLast() }
            if URLComponents(string: String(url))?.host?.isEmpty == false {
                append(text: rest[..<url.startIndex], to: &nodes)
                nodes.append(["type": "text", "text": String(url),
                              "marks": [["type": "link", "attrs": ["href": String(url)]]]])
            } else {
                append(text: rest[..<url.endIndex], to: &nodes)
            }
            rest = rest[url.endIndex...]
        }
        append(text: rest, to: &nodes)
        return nodes
    }

    private static func append(text: Substring, to nodes: inout [[String: Any]]) {
        if !text.isEmpty { nodes.append(["type": "text", "text": String(text)]) }
    }

    /// One line of a comment's text, for a preview.
    public static func plainText(json: String) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return nil }
        return line(ofComment: root)
    }

    /// Without what Slack added, unless that is all there is.
    static func line(ofComment document: Any) -> String? {
        guard let (rest, note) = (document as? [String: Any]).map(SlackNote.split) else { return nil }
        return line(rest) ?? (note.files.isEmpty ? nil : note.files.map(\.name).joined(separator: ", "))
    }

    static func line(_ document: Any) -> String? {
        let text = plainText(document).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    /// The accounts a document mentions.
    static func mentioned(json: String) -> Set<String> {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return [] }
        return mentioned(root)
    }

    static func mentioned(_ value: Any) -> Set<String> { Set(mentions(value).keys) }

    /// The accounts a document mentions, with the names it has for them. A name may be empty. With a site, links to someone's page there count too.
    static func mentions(_ value: Any, site: Site? = nil, depth: Int = 0) -> [String: String] {
        guard depth < 24, let node = value as? [String: Any] else { return [:] }
        if node["type"] as? String == "mention", let attributes = node["attrs"] as? [String: Any], let id = attributes["id"] as? String {
            let text = (attributes["text"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            return [id: text.hasPrefix("@") ? String(text.dropFirst()) : text]
        }
        if let site, let marks = node["marks"] as? [[String: Any]] {
            let links = marks.lazy.filter { $0["type"] as? String == "link" }.compactMap { ($0["attrs"] as? [String: Any])?["href"] as? String }
            // Anyone can put any words on a link: the name has to come from Jira.
            if let id = links.compactMap(URL.init(string:)).compactMap(site.account).first { return [id: ""] }
        }
        return (node["content"] as? [Any] ?? []).reduce(into: [:]) { $0.merge(mentions($1, site: site, depth: depth + 1)) { $0.isEmpty ? $1 : $0 } }
    }

    /// Text nested deeper than people nest it is left out, so a crafted document can't exhaust the stack.
    private static func plainText(_ value: Any, depth: Int = 0) -> String {
        guard depth < 24, let node = value as? [String: Any] else { return "" }
        let attributes = node["attrs"] as? [String: Any]
        switch node["type"] as? String {
        case "text": return node["text"] as? String ?? ""
        case "hardBreak": return " "
        case "mention", "emoji", "status": return attributes?["text"] as? String ?? ""
        case "inlineCard": return attributes?["url"] as? String ?? ""
        case let type:
            let inner = (node["content"] as? [Any] ?? []).map { plainText($0, depth: depth + 1) }.joined()
            return ["paragraph", "heading", "listItem", "codeBlock", "tableCell"].contains(type) ? inner + " " : inner
        }
    }
}
