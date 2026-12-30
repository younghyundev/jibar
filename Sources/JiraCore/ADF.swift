import Foundation

/// Atlassian Document Format, the JSON tree Jira stores comments in.
public enum ADF {
    /// Plain text as a document. Nil when there is nothing but white space.
    public static func document(from text: String, mentions: Mentions = Mentions()) -> [String: Any]? {
        Draft(text, mentions: mentions).document
    }

    /// The text in pieces, with the addresses in it apart. Hangul ends one: Korean particles are written right after it.
    static func addresses(in line: String) -> [(text: Substring, isAddress: Bool)] {
        var pieces: [(text: Substring, isAddress: Bool)] = [], rest = line[...]
        while let match = rest.firstMatch(of: /https?:\/\/[^\s<>"'\p{Hangul}]+/) {
            var url = match.output
            while let last = url.last, ".,;:!?".contains(last) || (last == ")" && !url.contains("(")) { url.removeLast() }
            if URLComponents(string: String(url))?.host?.isEmpty == false { pieces += [(rest[..<url.startIndex], false), (url, true)] } else { pieces.append((rest[..<url.endIndex], false)) }
            rest = rest[url.endIndex...]
        }
        return (pieces + [(rest, false)]).filter { !$0.text.isEmpty }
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
