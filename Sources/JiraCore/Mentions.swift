import Foundation

/// The name being typed after "@", from the text and the place of the caret.
public struct MentionQuery: Equatable, Sendable {
    /// From the "@" to the caret, in UTF-16 as text views count.
    public let range: NSRange
    public let name: String

    static let limit = 20

    public init?(in text: String, caret: Int) {
        let all = text as NSString
        guard caret <= all.length else { return nil }
        let before = all.substring(to: caret)
        // Only after a space or bracket, so an e-mail address doesn't open the list.
        guard let match = before.firstMatch(of: /(?:^|[\s(\[「])(@[^\s@]*)$/), match.output.1.count <= Self.limit + 1 else { return nil }
        let typed = String(match.output.1), length = (typed as NSString).length
        range = NSRange(location: caret - length, length: length)
        name = String(typed.dropFirst())
    }
}

/// People mentioned in one draft, each at the place where the name was put. A name typed by hand mentions nobody.
public struct Mentions: Equatable, Sendable {
    enum Piece { case text(String), person(Choice) }
    private struct Item: Equatable { var range: NSRange; let person: Choice }
    private var items: [Item] = []

    public init() {}

    public static func token(_ person: Choice) -> String { "@\(person.name)" }

    /// Call after the name was put into the text at `location`, in UTF-16.
    mutating func add(_ person: Choice, at location: Int) {
        let range = NSRange(location: location, length: (Self.token(person) as NSString).length)
        items = (items.filter { NSIntersectionRange($0.range, range).length == 0 } + [Item(range: range, person: person)])
            .sorted { $0.range.location < $1.range.location }
    }

    /// `old` was replaced by `length` new units: names after it move, one it touches is plain text from now on.
    mutating func edit(_ old: NSRange, length: Int) {
        items = items.compactMap { item in
            if NSMaxRange(item.range) <= old.location { return item }
            guard NSMaxRange(old) <= item.range.location else { return nil }
            var item = item
            item.range.location += length - old.length
            return item
        }
    }

    private func valid(in text: NSString) -> [Item] {
        items.filter { NSMaxRange($0.range) <= text.length && text.substring(with: $0.range) == Self.token($0.person) }
    }

    /// Without those the text no longer has.
    func current(in text: String) -> Mentions {
        var mentions = Mentions()
        mentions.items = valid(in: text as NSString)
        return mentions
    }

    func ranges(in text: String) -> [NSRange] { valid(in: text as NSString).map(\.range) }

    func pieces(of text: String) -> [Piece] {
        let all = text as NSString
        var pieces: [Piece] = [], start = 0
        for item in valid(in: all) {
            if start < item.range.location { pieces.append(.text(all.substring(with: NSRange(location: start, length: item.range.location - start)))) }
            pieces.append(.person(item.person))
            start = NSMaxRange(item.range)
        }
        if start < all.length { pieces.append(.text(all.substring(from: start))) }
        return pieces
    }
}

/// Which mentions a text had, so undo and redo bring them back. A text that had different ones brings back none:
/// nobody is told by mistake.
struct MentionHistory {
    static let limit = 500
    private var known: [String: Mentions?] = [:]

    mutating func remember(_ mentions: Mentions, for text: String) {
        if known.count >= Self.limit, known[text] == nil { known = [:] }
        if let old = known[text], old != mentions { known[text] = .some(nil) } else { known[text] = mentions }
    }

    func mentions(for text: String) -> Mentions? { known[text] ?? nil }
}
