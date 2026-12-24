import Foundation

/// A comment as the text field writes it.
public struct CommentDraft: Equatable, Sendable {
    public let text: String
    public let mentions: Mentions

    /// Nil when the field couldn't give the same document back: saving would lose a table, an image or bold text.
    init?(document: Any?) {
        guard let original = Self.shape(document) else { return nil }
        var text = "", mentions = Mentions()
        for (index, paragraph) in original.enumerated() {
            if index > 0 { text += "\n\n" }
            for piece in paragraph {
                switch piece {
                case .text(let part), .link(let part): text += part
                case .lineBreak: text += "\n"
                case .person(let id, let token):
                    mentions.add(Choice(id: id, name: String(token.dropFirst())), at: (text as NSString).length)
                    text += token
                }
            }
        }
        guard Self.shape(ADF.document(from: text, mentions: mentions)) == original else { return nil }
        self.text = text; self.mentions = mentions
    }

    private enum Piece: Equatable { case text(String), link(String), lineBreak, person(id: String, token: String) }

    /// The paragraphs, but for empty ones at the end. Nil for anything the field has no way to write.
    private static func shape(_ document: Any?) -> [[Piece]]? {
        guard let document = document as? [String: Any], let blocks = document["content"] as? [[String: Any]] else { return nil }
        var paragraphs: [[Piece]] = []
        for block in blocks {
            guard block["type"] as? String == "paragraph", block["marks"] == nil, has(block, only: ["localId"]) else { return nil }
            var pieces: [Piece] = []
            for node in block["content"] as? [[String: Any]] ?? [] {
                guard let piece = piece(node) else { return nil }
                if case .text(let more) = piece, case .text(let text)? = pieces.last { pieces[pieces.count - 1] = .text(text + more) } else { pieces.append(piece) }
            }
            paragraphs.append(pieces)
        }
        while paragraphs.last?.isEmpty == true { paragraphs.removeLast() }
        return paragraphs.isEmpty || paragraphs.contains { $0.isEmpty } ? nil : paragraphs
    }

    private static func has(_ node: [String: Any], only names: Set<String>) -> Bool {
        (node["attrs"] as? [String: Any] ?? [:]).keys.allSatisfy(names.contains)
    }

    private static func piece(_ node: [String: Any]) -> Piece? {
        let attributes = node["attrs"] as? [String: Any], marks = node["marks"] as? [[String: Any]] ?? []
        switch node["type"] as? String {
        case "hardBreak": return .lineBreak
        case "mention":
            guard marks.isEmpty, has(node, only: ["id", "text", "localId", "accessLevel"]), let id = attributes?["id"] as? String, let token = attributes?["text"] as? String, token.hasPrefix("@") else { return nil }
            return .person(id: id, token: token)
        case "text":
            guard let text = node["text"] as? String else { return nil }
            if marks.isEmpty { return .text(text) }
            guard marks.count == 1, marks[0]["type"] as? String == "link", has(marks[0], only: ["href"]), (marks[0]["attrs"] as? [String: Any])?["href"] as? String == text else { return nil }
            return .link(text)
        default: return nil
        }
    }
}
