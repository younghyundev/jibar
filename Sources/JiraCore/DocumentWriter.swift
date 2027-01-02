import Foundation

/// Writes a Jira document (ADF) as HTML that `IssuePage`'s styles make look as on Jira's own page.
/// Everything a colleague typed goes through `HTML.escape` or a check of its own, and every tag opened is closed.
struct DocumentWriter {
    private typealias Node = [String: Any]
    private struct Unsupported: Error {}
    /// A background thread's stack holds about 35 levels in a debug build; people nest about ten.
    private static let depthLimit = 24

    let site: Site
    let attachments: [Attachment]
    let cards: [String: IssueCard]
    private var filesUsed = 0

    init(site: Site, attachments: [Attachment], cards: [String: IssueCard]) {
        self.site = site
        self.attachments = attachments
        self.cards = cards
    }

    /// Nil when the document has something this can't show, or its files can't be told apart.
    mutating func write(_ document: [String: Any], inSections: Bool = false) -> String? {
        filesUsed = 0
        guard let html = try? inSections ? sections(document) : children(document, 0), filesUsed == attachments.count else { return nil }
        return html
    }

    /// Each heading of the document's highest level and what follows it. `IssuePage.fillScript` does the same with Jira's own HTML.
    private mutating func sections(_ document: Node) throws -> String {
        func level(_ node: Node) -> Int? { node["type"] as? String == "heading" ? Self.headingLevel(node) : nil }
        let nodes = document["content"] as? [Node] ?? [], highest = nodes.compactMap(level).min()
        var parts: [(title: Node?, content: [Node])] = [(nil, [])]
        for node in nodes {
            if let highest, level(node) == highest { parts.append((node, [])) } else { parts[parts.count - 1].content.append(node) }
        }
        var html = ""
        for part in parts {
            // Beside "linked tickets" and "comments" for VoiceOver, whatever level was written.
            let title = try part.title.map { try write($0, 1, isSection: true) } ?? ""
            let inner = try part.content.trimmingBlank().map { try write($0, 1) }.joined()
            if title.isEmpty, inner.isEmpty { continue }
            html += "<div class=\"sec\">\(title)\(inner.isEmpty ? "" : "<div class=\"in\">\(inner)</div>")</div>"
        }
        return html
    }

    private static func headingLevel(_ node: Node) -> Int {
        let level = ((node["attrs"] as? Node)?["level"] as? NSNumber)?.doubleValue ?? 3
        return Int(min(max(level, 1), 6))
    }

    private mutating func children(_ node: Node, _ depth: Int) throws -> String {
        guard depth < Self.depthLimit else { throw Unsupported() }
        var html = ""
        for child in node["content"] as? [Node] ?? [] { html += try write(child, depth + 1) }
        return html
    }

    private mutating func write(_ node: Node, _ depth: Int, isSection: Bool = false) throws -> String {
        let attrs = node["attrs"] as? Node ?? [:]
        func text(_ key: String) -> String { HTML.escape(attrs[key] as? String ?? "") }
        func number(_ key: String) -> Double? { (attrs[key] as? NSNumber)?.doubleValue }

        switch node["type"] as? String {
        // Text
        case "text": return marked(HTML.escape(node["text"] as? String ?? ""), node)
        case "hardBreak": return "<br>"
        // Without the name or address only Jira's HTML knows what to show.
        case "mention":
            guard attrs["text"] as? String ?? "" != "" else { throw Unsupported() }
            return IssuePage.link(to: attrs["id"] as? String).map { "<a class=\"mention\" href=\"\($0)\">\(text("text"))</a>" } ?? "<span class=\"mention\">\(text("text"))</span>"
        case "emoji": return attrs["text"] is String ? text("text") : text("shortName")
        case "status": return Self.lozenge(text("text"), attrs["color"] as? String ?? "neutral")
        case "date":
            let stamp = ((attrs["timestamp"] as? String).flatMap(Double.init) ?? number("timestamp")).flatMap { abs($0) < 1e14 ? $0 : nil }
            return "<span class=\"date\">\(stamp.map { Self.day(Date(timeIntervalSince1970: $0 / 1000)) } ?? "")</span>"
        case "inlineCard": return try card(attrs)
        case "blockCard", "embedCard": return "<p>\(try card(attrs))</p>"
        case "mediaInline": return file(try nextFile(), inline: true)

        // Blocks
        case "paragraph":
            let inner = try children(node, depth)
            let hasLines = (node["content"] as? [Node] ?? []).contains { ($0["text"] as? String)?.contains(where: \.isNewline) == true }
            return "<p\(hasLines ? " class=\"lines\"" : "")\(Self.layout(node))>\(inner.isEmpty ? "<br>" : inner)</p>"
        case "heading":
            let level = Self.headingLevel(node)
            return "<h\(level)\(isSection && level != 2 ? " aria-level=\"2\"" : "")\(Self.layout(node))>\(try children(node, depth))</h\(level)>"
        case "bulletList": return "<ul\(Self.isLinks(node) ? " class=\"links\" role=\"list\"" : "")>\(try children(node, depth))</ul>"
        case "orderedList": return "<ol start=\"\(Int(exactly: number("order") ?? 1) ?? 1)\">\(try children(node, depth))</ol>"
        case "listItem": return "<li>\(try children(node, depth))</li>"
        case "taskList": return "<div class=\"tasks\">\(try children(node, depth))</div>"
        case "taskItem", "blockTaskItem":
            let isDone = attrs["state"] as? String == "DONE"
            return "<div class=\"task\(isDone ? " done" : "")\"><span class=\"box\" role=\"img\" aria-label=\"\(isDone ? localized("완료") : localized("미완료"))\"></span><div>\(try children(node, depth))</div></div>"
        case "decisionList": return try children(node, depth)
        case "decisionItem": return "<div class=\"decision\"><span class=\"mark\">⤷</span><div>\(try children(node, depth))</div></div>"
        case "blockquote": return "<blockquote>\(try children(node, depth))</blockquote>"
        case "rule": return "<hr>"
        case "codeBlock":
            let code = (node["content"] as? [Node] ?? []).compactMap { $0["text"] as? String }.joined()
            let lines = code.components(separatedBy: "\n").map { "<span class=\"line\">\(HTML.escape($0))\n</span>" }
            return "<pre class=\"code\"><code>\(lines.joined())</code></pre>"
        case "panel":
            let kinds = ["info": "i", "note": "✎", "success": "✓", "warning": "!", "error": "✕", "tip": "✓"]
            let kind = attrs["panelType"] as? String ?? ""
            let color = Self.color(attrs["panelColor"]).map { " style=\"background:\(Self.tint($0))\"" } ?? ""
            let icon = kinds[kind].map { "<span class=\"mark\">\($0)</span>" } ?? (attrs["panelIconText"] is String ? "<span class=\"emoji\">\(text("panelIconText"))</span>" : "")
            return "<div class=\"panel \(kinds[kind] == nil ? "custom" : kind)\"\(color)>\(icon)<div>\(try children(node, depth))</div></div>"
        case "expand", "nestedExpand":
            return "<details><summary>\(attrs["title"] as? String == "" || attrs["title"] == nil ? localized("펼쳐 보기") : text("title"))</summary><div>\(try children(node, depth))</div></details>"
        case "layoutSection": return "<div class=\"columns\">\(try children(node, depth))</div>"
        case "layoutColumn": return "<div style=\"flex:\(min(max(number("width") ?? 50, 1), 100)) 1 0\">\(try children(node, depth))</div>"

        // Tables
        case "table":
            let isNumbered = attrs["isNumberColumnEnabled"] as? Bool == true
            return "<div class=\"table\"><table\(isNumbered ? " class=\"numbered\"" : "")>\(Self.columns(node, isNumbered: isNumbered))<tbody>\(try children(node, depth))</tbody></table></div>"
        case "tableRow": return "<tr>\(try children(node, depth))</tr>"
        case "tableHeader", "tableCell":
            let tag = node["type"] as? String == "tableHeader" ? "th" : "td"
            let spans = ["colspan", "rowspan"].map { name in
                number(name).flatMap { $0 > 1 && $0 <= 100 ? " \(name)=\"\(Int($0))\"" : nil } ?? ""
            }.joined()
            let color = Self.color(attrs["background"]).map { " style=\"background:\(Self.tint($0))\"" } ?? ""
            return "<\(tag)\(spans)\(color)>\(try children(node, depth))</\(tag)>"

        // Files
        case "mediaSingle":
            let align = ["align-start": "start", "align-end": "end", "wrap-left": "left", "wrap-right": "right"][attrs["layout"] as? String ?? ""] ?? "center"
            let width = number("width").map { attrs["widthType"] as? String == "pixel" ? "\(min(max($0, 1), 4000))px" : "\(min(max($0, 1), 100))%" }
            return "<figure class=\"\(align)\"\(width.map { " style=\"width:\($0)\"" } ?? "")>\(try children(node, depth))</figure>"
        case "caption": return "<figcaption>\(try children(node, depth))</figcaption>"
        case "mediaGroup": return "<div class=\"files\">\(try children(node, depth))</div>"
        case "media":
            // An image from another site isn't loaded: it would tell that site who reads this.
            if attrs["type"] as? String == "external" { return link(attrs["url"] as? String ?? "") }
            // With its size the page keeps room for it, and nothing moves when it comes.
            let size = ["width", "height"].compactMap { name in number(name).flatMap { (1...20000).contains($0) ? " \(name)=\"\(Int($0))\"" : nil } }
            return file(try nextFile(), inline: false, size: size.count == 2 ? size.joined() : "")
        default: throw Unsupported()
        }
    }

    // MARK: Parts

    private mutating func nextFile() throws -> Attachment {
        guard filesUsed < attachments.count else { throw Unsupported() }
        defer { filesUsed += 1 }
        return attachments[filesUsed]
    }

    private func file(_ file: Attachment, inline: Bool, size: String = "") -> String {
        let name = HTML.escape(file.name)
        if file.isImage, !inline { return "<img alt=\"\(name)\" src=\"\(IssuePage.imageScheme)://\(site.host)/\(file.path)\"\(size)>" }
        return "<a class=\"file\" href=\"https://\(site.host)/\(file.path)\">\(name.isEmpty ? localized("첨부 파일") : name)</a>"
    }

    private func card(_ attrs: Node) throws -> String {
        guard let address = attrs["url"] as? String, !address.isEmpty else { throw Unsupported() }
        guard let url = URL(string: address), let key = site.issueLink(url)?.key else { return link(address) }
        let card = cards[key]
        let icon = card?.icon.map { IssuePage.prepare("<img class=\"icon\" alt=\"\" src=\"\(HTML.escape($0))\">", site: site) } ?? ""
        let title = card?.title.map { $0.isEmpty ? key : $0.hasPrefix(key) ? $0 : "\(key): \($0)" } ?? key
        let status = card?.status.map { Self.lozenge(HTML.escape($0), card?.color ?? "neutral") } ?? ""
        return "<a class=\"card\" href=\"\(HTML.escape(address))\">\(icon)\(HTML.escape(title))\(status)</a>"
    }

    private func link(_ address: String) -> String {
        Self.webAddress(address).map { "<a href=\"\($0)\">\(HTML.escape(address))</a>" } ?? HTML.escape(address)
    }

    private static func lozenge(_ text: String, _ color: String) -> String {
        "<span class=\"status \(["blue", "green", "yellow", "red", "purple"].contains(color) ? color : "neutral")\">\(text)</span>"
    }

    private func marked(_ text: String, _ node: Node) -> String {
        (node["marks"] as? [Node] ?? []).reversed().reduce(text) { inner, mark in
            let attrs = mark["attrs"] as? Node ?? [:]
            switch mark["type"] as? String {
            case "strong": return "<strong>\(inner)</strong>"
            case "em": return "<em>\(inner)</em>"
            case "strike": return "<s>\(inner)</s>"
            case "underline": return "<u>\(inner)</u>"
            case "code": return "<code>\(inner)</code>"
            case "subsup": return attrs["type"] as? String == "sub" ? "<sub>\(inner)</sub>" : "<sup>\(inner)</sup>"
            case "link":
                let account = (attrs["href"] as? String).flatMap(URL.init(string:)).flatMap(site.account)
                // From Slack a mention comes as a link.
                if let address = IssuePage.link(to: account) { return "<a\((node["text"] as? String)?.hasPrefix("@") == true ? " class=\"mention\"" : "") href=\"\(address)\">\(inner)</a>" }
                return Self.webAddress(attrs["href"] as? String ?? "").map { "<a href=\"\($0)\">\(inner)</a>" } ?? inner
            case "textColor": return Self.color(attrs["color"]).map { "<span style=\"color:light-dark(\($0),color-mix(in srgb,\($0) 55%,white))\">\(inner)</span>" } ?? inner
            case "backgroundColor": return Self.color(attrs["color"]).map { "<span style=\"background:\(Self.tint($0))\">\(inner)</span>" } ?? inner
            default: return inner
            }
        }
    }

    // MARK: Checks

    /// Escaped, or nil for an address a click shouldn't follow.
    private static func webAddress(_ text: String) -> String? {
        guard let scheme = URLComponents(string: text)?.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
        return HTML.escape(text)
    }

    private static func color(_ value: Any?) -> String? {
        guard let text = value as? String, text.wholeMatch(of: /#[0-9a-fA-F]{6}/) != nil else { return nil }
        return text
    }

    /// Jira stores the light theme's color.
    private static func tint(_ color: String) -> String { "light-dark(\(color),color-mix(in srgb,\(color) 25%,var(--surface)))" }

    private static func layout(_ node: Node) -> String {
        let styles = (node["marks"] as? [Node] ?? []).compactMap { mark -> String? in
            let attrs = mark["attrs"] as? Node ?? [:]
            switch mark["type"] as? String {
            case "alignment": return ["center": "text-align:center", "end": "text-align:right"][attrs["align"] as? String ?? ""]
            case "indentation": return (attrs["level"] as? NSNumber).map { "margin-left:\(min(max($0.intValue, 0), 6) * 24)px" }
            default: return nil
            }
        }
        return styles.isEmpty ? "" : " style=\"\(styles.joined(separator: ";"))\""
    }

    /// Column widths from the first row, as shares of the table's width: Jira scales a table to fit too.
    private static func columns(_ table: Node, isNumbered: Bool) -> String {
        let cells = (table["content"] as? [Node])?.first?["content"] as? [Node] ?? []
        let widths = cells.flatMap { ($0["attrs"] as? Node)?["colwidth"] as? [NSNumber] ?? [] }.map { min(max($0.doubleValue, 0), 4000) }
        let count = cells.reduce(0) { $0 + min(max((($1["attrs"] as? Node)?["colspan"] as? NSNumber)?.intValue ?? 1, 1), 100) }
        let total = widths.reduce(0, +)
        guard widths.count == count, !widths.contains(0), total > 0 else { return "" }
        let first = isNumbered ? "<col style=\"width:42px\">" : ""
        return "<colgroup>\(first)\(widths.map { "<col style=\"width:\(($0 / total * 1000).rounded() / 10)%\">" }.joined())</colgroup>"
    }

    /// Every item is a link and nothing else.
    private static func isLinks(_ list: Node) -> Bool {
        (list["content"] as? [Node] ?? []).allSatisfy { item in
            guard let blocks = item["content"] as? [Node], blocks.count == 1, blocks[0]["type"] as? String == "paragraph" else { return false }
            let words = (blocks[0]["content"] as? [Node] ?? []).filter { $0["type"] as? String != "text" || !($0["text"] as? String ?? "").allSatisfy(\.isWhitespace) }
            guard words.count == 1 else { return false }
            return words[0]["type"] as? String == "inlineCard" || (words[0]["marks"] as? [Node] ?? []).contains { $0["type"] as? String == "link" }
        }
    }

    private static func day(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .long, time: .omitted, locale: AppLanguage.locale)
        style.timeZone = .gmt
        return date.formatted(style)
    }
}

private extension [[String: Any]] {
    /// Without the empty lines and rules people leave at the ends.
    func trimmingBlank() -> Self {
        func isBlank(_ node: [String: Any]) -> Bool {
            node["type"] as? String == "rule" || node["type"] as? String == "paragraph" && (node["content"] as? [[String: Any]] ?? []).allSatisfy {
                $0["type"] as? String == "hardBreak" || $0["type"] as? String == "text" && ($0["text"] as? String ?? "").allSatisfy(\.isWhitespace)
            }
        }
        return Self(drop(while: isBlank).reversed().drop(while: isBlank).reversed())
    }
}
