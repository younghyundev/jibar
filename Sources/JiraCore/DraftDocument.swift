import Foundation

/// A draft as Atlassian's document and back.
extension Draft {
    /// Nil when there is nothing but white space.
    var document: [String: Any]? {
        guard !text.allSatisfy(\.isWhitespace) else { return nil }
        let ranges = lineRanges
        var blocks: [[String: Any]] = [], index = 0
        while index < lines.count {
            let kind = lines[index], isList = kind.level != nil
            let end = lines[index...].firstIndex { isList ? $0.level == nil : $0 != kind } ?? lines.count
            let run = Array(index..<end)
            switch kind {
            case .plain: blocks += paragraphs(run.map { ranges[$0] })
            case .quote:
                let inner = paragraphs(run.map { ranges[$0] })
                if !inner.isEmpty { blocks.append(["type": "blockquote", "content": inner]) }
            case .code:
                let code = run.map { (text as NSString).substring(with: ranges[$0]).filter { $0 != "\r" } }.joined(separator: "\n")
                if !code.allSatisfy(\.isWhitespace) { blocks.append(["type": "codeBlock", "content": [["type": "text", "text": code]]]) }
            case .bullet, .number:
                // The item return has just begun is empty and isn't sent.
                let last = run.last { !isEmpty(ranges[$0]) }
                if let last { blocks += lists(run.filter { $0 <= last }.map { (lines[$0], nodes(ranges[$0])) }[...]) }
            }
            index = end
        }
        return ["type": "doc", "version": 1, "content": blocks]
    }

    private func isEmpty(_ range: NSRange) -> Bool { (text as NSString).substring(with: range).allSatisfy(\.isWhitespace) }

    /// A blank line starts a paragraph, a line break stays one.
    private func paragraphs(_ ranges: [NSRange]) -> [[String: Any]] {
        ranges.split(whereSeparator: isEmpty).map { lines in
            ["type": "paragraph", "content": lines.enumerated().flatMap { index, line in (index == 0 ? [] : [["type": "hardBreak"]]) + nodes(line) }]
        }
    }

    private func lists(_ items: ArraySlice<(line: Line, nodes: [[String: Any]])>) -> [[String: Any]] {
        guard let level = items.first?.line.level else { return [] }
        var lists: [(kind: Line, items: [[String: Any]])] = [], index = items.startIndex
        while index < items.endIndex {
            let item = items[index]
            var content: [[String: Any]] = [item.nodes.isEmpty ? ["type": "paragraph"] : ["type": "paragraph", "content": item.nodes]]
            let next = items[(index + 1)...].firstIndex { ($0.line.level ?? 0) <= level } ?? items.endIndex
            content += self.lists(items[(index + 1)..<next])
            let node: [String: Any] = ["type": "listItem", "content": content]
            if let last = lists.last, last.kind.isSameKind(as: item.line) { lists[lists.count - 1].items.append(node) } else { lists.append((item.line, [node])) }
            index = next
        }
        return lists.map { ["type": $0.kind.isSameKind(as: .bullet(0)) ? "bulletList" : "orderedList", "content": $0.items] }
    }

    private func nodes(_ range: NSRange) -> [[String: Any]] {
        let people = Dictionary(people.map { ($0.range.location, $0) }) { first, _ in first }, addresses = addresses(in: range)
        let edges = (spans.map(\.range) + addresses).flatMap { [$0.location, NSMaxRange($0)] } + Array(people.keys) + [NSMaxRange(range)]
        var nodes: [[String: Any]] = [], place = range.location
        while place < NSMaxRange(range) {
            if let person = people[place], NSMaxRange(person.range) <= NSMaxRange(range) {
                nodes.append(["type": "mention", "attrs": ["id": person.person.id, "text": Mentions.token(person.person)]]); place = NSMaxRange(person.range)
                continue
            }
            let look = look(at: place), address = addresses.first { NSLocationInRange(place, $0) }
            let link = look.link ?? address.map { (text as NSString).substring(with: $0) }
            let end = edges.filter { $0 > place }.min() ?? NSMaxRange(range)
            let part = (text as NSString).substring(with: NSRange(location: place, length: end - place)).replacingOccurrences(of: "\r", with: "")
            for (index, piece) in part.components(separatedBy: Self.softBreak).enumerated() {
                if index > 0 { nodes.append(["type": "hardBreak"]) }
                if !piece.isEmpty { nodes.append(Self.textNode(piece, look.style, link)) }
            }
            place = end
        }
        return nodes
    }

    private static func textNode(_ text: String, _ style: Style, _ link: String?) -> [String: Any] {
        let names: [(Style, String)] = [(.bold, "strong"), (.italic, "em"), (.strike, "strike"), (.code, "code")]
        let marks: [[String: Any]] = names.filter { style.contains($0.0) }.map { ["type": $0.1] } + (link.map { [["type": "link", "attrs": ["href": $0]]] } ?? [])
        return marks.isEmpty ? ["type": "text", "text": text] : ["type": "text", "text": text, "marks": marks]
    }

    // MARK: Reading

    /// Nil when the field couldn't give the same document back: saving would lose a table, an image or a colour.
    init?(document: Any?) {
        let document = (document as? [String: Any]).map(Self.breaking)
        guard let original = Canon(document: document) else { return nil }
        // An address that is its own link needs no look of its own, unless the field would end it elsewhere.
        for keepsAddresses in [false, true] {
            var reader = Reader(keepsAddresses: keepsAddresses)
            var blocks = document?["content"] as? [[String: Any]] ?? []
            while let last = blocks.last, last["type"] as? String == "paragraph", (last["content"] as? [Any] ?? []).isEmpty { blocks.removeLast() }
            guard reader.read(blocks) else { return nil }
            reader.draft.finish()
            let draft = reader.draft
            if let written = draft.document, Canon(document: written) == original { self = draft; return }
        }
        return nil
    }

    /// Tools that write comments put line breaks into the letters. They are shown as breaks, so that is what they become.
    private static func breaking(_ node: [String: Any]) -> [String: Any] {
        guard node["type"] as? String != "codeBlock", let content = node["content"] as? [[String: Any]] else { return node }
        let parts = content.flatMap { child -> [[String: Any]] in
            guard child["type"] as? String == "text", let text = child["text"] as? String, text.contains("\n") else { return [breaking(child)] }
            return text.components(separatedBy: "\n").enumerated().flatMap { index, piece in
                (index > 0 ? [["type": "hardBreak"]] : []) + (piece.isEmpty ? [] : [child.merging(["text": piece]) { $1 }])
            }
        }
        let holdsParagraphs = ["doc", "blockquote"].contains(node["type"] as? String)
        return node.merging(["content": holdsParagraphs ? parts.flatMap(paragraphs) : parts]) { $1 }
    }

    /// Two breaks leave a blank line, which the field writes as the end of a paragraph.
    private static func paragraphs(_ block: [String: Any]) -> [[String: Any]] {
        guard block["type"] as? String == "paragraph", let content = block["content"] as? [[String: Any]] else { return [block] }
        var parts: [[[String: Any]]] = [[]], breaks: [[String: Any]] = []
        for node in content {
            if node["type"] as? String == "hardBreak" { breaks.append(node); continue }
            if breaks.count == 2, !parts[parts.count - 1].isEmpty { parts.append([]) } else { parts[parts.count - 1] += breaks }
            breaks = []; parts[parts.count - 1].append(node)
        }
        parts[parts.count - 1] += breaks
        return parts.map { block.merging(["content": $0]) { $1 } }
    }

    private struct Reader {
        let keepsAddresses: Bool
        var draft = Draft()
        private var isFirst = true, place = 0

        init(keepsAddresses: Bool) { self.keepsAddresses = keepsAddresses }

        private mutating func begin(_ line: Line) {
            draft.begin(line, isFirst: isFirst)
            if !isFirst { place += 1 }
            isFirst = false
        }

        private mutating func add(_ text: String, _ look: Look = .plain) { draft.append(text, look, at: place); place += text.utf16.count }

        mutating func read(_ blocks: [[String: Any]], in line: Line = .plain) -> Bool {
            var last: String?
            for block in blocks {
                let type = block["type"] as? String, content = block["content"] as? [[String: Any]] ?? []
                switch type {
                case "paragraph":
                    if last == type { begin(line) }
                    begin(line)
                    guard inline(content, in: line) else { return false }
                case "blockquote" where line == .plain:
                    guard read(content, in: .quote) else { return false }
                case "codeBlock" where line == .plain:
                    for part in content.compactMap({ $0["text"] as? String }).joined().components(separatedBy: "\n") { begin(.code); add(part) }
                case "bulletList" where line == .plain, "orderedList" where line == .plain:
                    guard list(block, level: 0) else { return false }
                default: return false
                }
                last = type
            }
            return true
        }

        private mutating func list(_ list: [String: Any], level: Int) -> Bool {
            guard level <= Draft.deepest else { return false }
            let line: Line = list["type"] as? String == "bulletList" ? .bullet(level) : .number(level)
            for item in list["content"] as? [[String: Any]] ?? [] {
                guard var parts = item["content"] as? [[String: Any]], parts.first?["type"] as? String == "paragraph" else { return false }
                begin(line)
                guard inline(parts.removeFirst()["content"] as? [[String: Any]] ?? [], in: line) else { return false }
                for part in parts {
                    guard ["bulletList", "orderedList"].contains(part["type"] as? String), self.list(part, level: level + 1) else { return false }
                }
            }
            return true
        }

        private mutating func inline(_ nodes: [[String: Any]], in line: Line) -> Bool {
            for node in nodes {
                let attributes = node["attrs"] as? [String: Any]
                switch node["type"] as? String {
                case "hardBreak": if line.level == nil { begin(line) } else { add(Draft.softBreak) }
                case "mention":
                    guard let id = attributes?["id"] as? String, let token = attributes?["text"] as? String, token.hasPrefix("@") else { return false }
                    draft.append(Choice(id: id, name: String(token.dropFirst())), at: place); place += token.utf16.count
                case "text":
                    guard let text = node["text"] as? String else { return false }
                    var look = Look()
                    for mark in node["marks"] as? [[String: Any]] ?? [] {
                        switch mark["type"] as? String {
                        case "strong": look.style.insert(.bold)
                        case "em": look.style.insert(.italic)
                        case "strike": look.style.insert(.strike)
                        case "code": look.style.insert(.code)
                        case "link": look.link = (mark["attrs"] as? [String: Any])?["href"] as? String
                        default: return false
                        }
                    }
                    if !keepsAddresses, look.link == text { look.link = nil }
                    add(text, look)
                default: return false
                }
            }
            return true
        }
    }

    /// What two documents must share to be the same comment. Nil for one that has anything the field has no way to write.
    private struct Canon: Equatable {
        let type: String, text: String, marks: [String], attributes: [String: String]
        var content: [Canon] = []

        init?(document: Any?) {
            guard let document = document as? [String: Any], let canon = Canon(document) else { return nil }
            self = canon
            while let last = content.last, last.type == "paragraph", last.content.isEmpty { content.removeLast() }
            if content.isEmpty { return nil }
        }

        private init(type: String, text: String, marks: [String], attributes: [String: String]) {
            self.type = type; self.text = text; self.marks = marks; self.attributes = attributes
        }

        /// What Jira adds by itself, and what would be lost.
        private static let known: [String: (added: Set<String>, kept: Set<String>)] = [
            "doc": ([], []), "paragraph": (["localId"], []), "blockquote": (["localId"], []), "bulletList": (["localId"], []), "listItem": (["localId"], []),
            "orderedList": (["localId"], ["order"]), "codeBlock": (["localId", "uniqueId"], ["language"]), "hardBreak": (["localId", "text"], []), "text": ([], []),
            "mention": (["localId", "accessLevel"], ["id", "text"]),
        ]

        private init?(_ node: [String: Any], depth: Int = 0) {
            guard depth < 24, let type = node["type"] as? String, let known = Self.known[type] else { return nil }
            var marks: [String] = []
            for mark in node["marks"] as? [[String: Any]] ?? [] {
                guard type == "text", let name = mark["type"] as? String else { return nil }
                let attributes = mark["attrs"] as? [String: Any] ?? [:]
                if name == "link" {
                    guard attributes.count == 1, let address = attributes["href"] as? String else { return nil }
                    marks.append("link " + address)
                } else {
                    guard attributes.isEmpty, ["strong", "em", "strike", "code"].contains(name) else { return nil }
                    marks.append(name)
                }
            }
            var kept: [String: String] = [:]
            for (name, value) in node["attrs"] as? [String: Any] ?? [:] where !known.added.contains(name) && !(value is NSNull) {
                guard known.kept.contains(name) else { return nil }
                // A list that starts at 1 and a block of no language are what the field writes.
                if (name == "order" && (value as? Int) == 1) || (name == "language" && (value as? String) == "") { continue }
                kept[name] = "\(value)"
            }
            self.init(type: type, text: node["text"] as? String ?? "", marks: marks.sorted(), attributes: kept)
            for child in node["content"] as? [Any] ?? [] {
                guard let child = child as? [String: Any], let canon = Canon(child, depth: depth + 1) else { return nil }
                if canon.type == "text", let last = content.last, last.type == "text", last.marks == canon.marks {
                    content[content.count - 1] = Canon(type: "text", text: last.text + canon.text, marks: last.marks, attributes: [:])
                } else { content.append(canon) }
            }
        }
    }
}
