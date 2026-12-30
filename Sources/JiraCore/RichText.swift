import Foundation

/// A description or comment, ready for the issue page.
public struct RichText: Equatable, Sendable {
    public let html: String
    /// Built here, tag by tag, from the document Jira stores. Otherwise it is Jira's own HTML, which
    /// lacks things (checkboxes, colors, widths) and which the page cleans before showing.
    let isBuilt: Bool
    /// Taken out of a comment's text, to be shown beside it.
    var slack = SlackNote()

    static func jira(_ html: String) -> RichText { RichText(html: html, isBuilt: false) }

    /// `document` is Atlassian Document Format; `rendered` is Jira's HTML of the same text. The HTML is what
    /// knows the attachments' addresses and the linked issues' titles, and stands in for a document with
    /// parts we can't show. `inSections` is for a description.
    static func make(document: Any?, rendered: String?, site: Site, inSections: Bool = false) -> RichText {
        let rendered = rendered ?? ""
        guard let document = document as? [String: Any] else { return .jira(rendered) }
        // A comment from Slack ends with what Slack adds.
        let (text, note) = inSections ? (document, SlackNote()) : SlackNote.split(document)
        var writer = DocumentWriter(site: site, attachments: Attachment.list(in: rendered), cards: IssueCard.map(in: rendered, site: site))
        return writer.write(text, inSections: inSections).map { RichText(html: $0, isBuilt: true, slack: note) } ?? .jira(rendered)
    }
}

/// A file in Jira's HTML. The document names files by an ID of another service, but both have them in the same order.
struct Attachment: Equatable {
    let path: String
    let name: String
    var isImage: Bool

    static func list(in html: String) -> [Attachment] {
        var found: [Attachment] = []
        /// The last file was a link whose own picture hasn't come yet.
        var awaitsPicture = false
        for match in html.matches(of: /<(img|a|jira-attachment-thumbnail)\b[^>]*>/.ignoresCase()) {
            let tag = String(match.output.0), kind = match.output.1.lowercased()
            if kind == "jira-attachment-thumbnail" {
                if !found.isEmpty { found[found.count - 1].isImage = true }
                continue
            }
            let address = HTML.attribute(kind == "img" ? "src" : "href", in: tag) ?? ""
            guard let path = address.firstMatch(of: /\/rest\/api\/[23]\/attachment\/(?:content|thumbnail)\/([0-9]+)/) else { continue }
            let content = "rest/api/3/attachment/content/\(path.1)"
            // An image inside a link to itself is one file.
            if kind == "img", awaitsPicture, found.last?.path == content { found[found.count - 1].isImage = true; awaitsPicture = false; continue }
            awaitsPicture = kind == "a"
            let name = HTML.attribute("data-attachment-name", in: tag) ?? HTML.attribute("title", in: tag) ?? HTML.attribute("alt", in: tag)
            found.append(Attachment(path: content, name: name ?? "", isImage: kind == "img"))
        }
        return found
    }
}

/// What Jira's HTML tells about an issue linked in the text.
struct IssueCard: Equatable {
    let title: String?
    let icon: String?
    let status: String?
    /// "neutral", "blue" or "green", as for a status in the text.
    let color: String

    static func map(in html: String, site: Site) -> [String: IssueCard] {
        var cards: [String: IssueCard] = [:]
        for rest in html.components(separatedBy: "<span class=\"jira-issue-macro").dropFirst() {
            let part = inside(rest)
            guard let key = part.firstMatch(of: /data-jira-key="([^"]+)"/)?.1 else { continue }
            let link = part.firstMatch(of: /<a\b[^>]*>/).map { String($0.output) }
            let image = part.firstMatch(of: /<img\b[^>]*>/).map { String($0.output) }
            let status = part.firstMatch(of: /<span class="aui-lozenge([^"]*)"[^>]*>([^<]*)/)
            let kind = status?.output.1 ?? ""
            cards[String(key)] = IssueCard(
                title: link.flatMap { HTML.attribute("title", in: $0) }, icon: image.flatMap { HTML.attribute("src", in: $0) },
                status: status.map { HTML.unescape(String($0.output.2)).trimmingCharacters(in: .whitespacesAndNewlines) },
                color: kind.contains("success") ? "green" : kind.contains("current") ? "blue" : "neutral")
        }
        return cards
    }

    /// Up to where the span that `text` starts in ends, so that what follows a card isn't taken for its part.
    private static func inside(_ text: String) -> Substring {
        var depth = 1
        for tag in text.matches(of: /<(\/?)span\b/) {
            depth += tag.output.1.isEmpty ? 1 : -1
            if depth == 0 { return text[..<tag.range.lowerBound] }
        }
        return text[...]
    }
}

enum HTML {
    /// The text without its tags, in one line. Nil when nothing is left.
    static func line(_ html: String) -> String? {
        let line = unescape(html.replacing(/<[^>]*>/, with: " ")).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : line
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func unescape(_ text: String) -> String {
        [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&nbsp;", " "), ("&amp;", "&")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    /// The unescaped value of a tag's attribute.
    static func attribute(_ name: String, in tag: String) -> String? {
        guard let start = tag.range(of: " \(name)=\"", options: .caseInsensitive), let end = tag[start.upperBound...].firstIndex(of: "\"") else { return nil }
        return unescape(String(tag[start.upperBound..<end]))
    }
}
