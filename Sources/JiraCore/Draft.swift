import Foundation

/// A comment as it stands in the text field: the letters, how they look, what each line is and whom it mentions.
/// Signs such as "**" are gone as soon as they have done their work, so what is seen is what is sent.
public struct Draft: Equatable, Sendable, ExpressibleByStringLiteral {
    public struct Style: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let bold = Style(rawValue: 1), italic = Style(rawValue: 2), strike = Style(rawValue: 4), code = Style(rawValue: 8)
    }

    /// How letters look.
    public struct Look: Equatable, Sendable {
        public var style: Style
        public var link: String?
        public init(_ style: Style = [], link: String? = nil) { self.style = style; self.link = link }
        public static let plain = Look()
    }

    public struct Span: Equatable, Sendable {
        public var range: NSRange
        public var look: Look
    }

    /// What a line is; lists have a level from 0.
    public enum Line: Equatable, Sendable {
        case plain, bullet(Int), number(Int), quote, code

        public var isList: Bool { level != nil }
        var level: Int? { switch self { case .bullet(let level), .number(let level): level; default: nil } }
        func at(_ level: Int) -> Line { switch self { case .bullet: .bullet(level); case .number: .number(level); default: self } }
        func isSameKind(as other: Line) -> Bool { at(0) == other.at(0) }
    }

    /// Breaks a line without ending it: a second line of a list's item.
    static let softBreak = "\u{2028}"
    static let deepest = 5

    public private(set) var text = ""
    public private(set) var mentions = Mentions()
    /// Only where the look isn't plain, in order, none touching another of the same look.
    public private(set) var spans: [Span] = []
    /// One for each line of the text; there is always one.
    public internal(set) var lines: [Line] = [.plain]

    public init() {}
    public init(_ text: String, mentions: Mentions = Mentions()) {
        self.text = text; self.mentions = mentions
        lines = Array(repeating: .plain, count: Self.breaks(in: text) + 1)
    }
    public init(stringLiteral text: String) { self.init(text) }

    /// Nothing is written and no list or block is begun.
    public var isEmpty: Bool { text.isEmpty && lines == [.plain] }

    private static func breaks(in text: String) -> Int { text.utf16.count { $0 == 10 } }

    // MARK: Places, in UTF-16 as text views count

    private var units: NSString { text as NSString }
    var length: Int { units.length }

    /// Without the line breaks.
    public var lineRanges: [NSRange] {
        var ranges: [NSRange] = [], start = 0
        for (index, unit) in text.utf16.enumerated() where unit == 10 { ranges.append(NSRange(location: start, length: index - start)); start = index + 1 }
        return ranges + [NSRange(location: start, length: length - start)]
    }

    public func line(at location: Int) -> Int { text.utf16.prefix(location).count { $0 == 10 } }

    /// The lines with something selected: not the one a selection ends right before.
    public func lines(in range: NSRange) -> ClosedRange<Int> { line(at: range.location)...line(at: max(range.location, NSMaxRange(range) - 1)) }

    public func look(at location: Int) -> Look { spans.first { NSLocationInRange(location, $0.range) }?.look ?? .plain }

    /// How letters typed here look: as the one before them. A link ends where its last letter ends.
    public func lookForTyping(at location: Int) -> Look {
        // A name has no look; what was written before it goes on behind it.
        if let name = mentionRanges.first(where: { NSMaxRange($0) == location }) { return Look(lookForTyping(at: name.location).style) }
        guard location > 0, location <= length, units.character(at: location - 1) != 10, lines[line(at: location)] != .code else { return .plain }
        let before = look(at: location - 1)
        return Look(before.style, link: before.link.flatMap { look(at: location).link == $0 ? $0 : nil })
    }

    /// The styles all of these letters have, but for those that can't have one.
    public func style(in range: NSRange) -> Style {
        parts(of: range).map(common).reduce(nil) { all, next in all?.intersection(next) ?? next } ?? []
    }

    private func common(in range: NSRange) -> Style {
        var common: Style = [.bold, .italic, .strike, .code], place = range.location
        while place < NSMaxRange(range) {
            let span = spans.first { NSMaxRange($0.range) > place }
            guard let span, span.range.location <= place else { return [] }
            common.formIntersection(span.look.style); place = NSMaxRange(span.range)
        }
        return common
    }

    /// The number before a line of a numbered list.
    public func number(ofLine index: Int) -> Int {
        guard case .number(let level) = lines[index] else { return 0 }
        var number = 1
        for line in lines[..<index].reversed() {
            guard let other = line.level, other >= level else { break }
            if other > level { continue }
            guard line == lines[index] else { break }
            number += 1
        }
        return number
    }

    // MARK: Changes

    /// Puts letters in the place of others. New lines go on as the one they come from.
    public mutating func replace(_ old: NSRange, with new: String, look: Look? = nil) {
        let touched = line(at: old.location)...line(at: NSMaxRange(old)), first = lines[touched.lowerBound]
        let look = first == .code ? .plain : look ?? lookInPlace(of: old)
        let added = (new as NSString).length, shift = added - old.length
        spans = spans.flatMap { span -> [Span] in
            if NSMaxRange(span.range) <= old.location { return [span] }
            if span.range.location >= NSMaxRange(old) { return [Span(range: NSRange(location: span.range.location + shift, length: span.range.length), look: span.look)] }
            let before = NSRange(location: span.range.location, length: max(0, old.location - span.range.location))
            let after = NSRange(location: old.location + added, length: max(0, NSMaxRange(span.range) - NSMaxRange(old)))
            return [Span(range: before, look: span.look), Span(range: after, look: span.look)]
        } + [Span(range: NSRange(location: old.location, length: added), look: look)]
        mentions.edit(old, length: added)
        text = units.replacingCharacters(in: old, with: new)
        lines.replaceSubrange(touched, with: Array(repeating: first, count: Self.breaks(in: new) + 1))
        settle(); tidy()
    }

    /// What stands in the place of letters looks as they did, but a link that is gone as a whole is gone.
    private func lookInPlace(of old: NSRange) -> Look {
        guard old.length > 0 else { return lookForTyping(at: old.location) }
        let look = look(at: old.location), link = look.link.flatMap { _ in linkRange(at: old.location) }
        return link.map { NSUnionRange($0, old) == old } == true ? Look(look.style) : look
    }

    /// Reading a comment: a line or some letters more at the end, which is at `place`. Ends with `finish`.
    mutating func begin(_ line: Line, isFirst: Bool) {
        if isFirst { lines = [line] } else { text += "\n"; lines.append(line) }
    }
    mutating func append(_ letters: String, _ look: Look, at place: Int) {
        text += letters
        lines += Array(repeating: lines[lines.count - 1], count: Self.breaks(in: letters))
        spans.append(Span(range: NSRange(location: place, length: letters.utf16.count), look: look))
    }
    mutating func append(_ person: Choice, at place: Int) { text += Mentions.token(person); mentions.add(person, at: place) }
    mutating func finish() { settle(); tidy() }

    /// A line of a list is at most one level below the one above it, as Jira's lists are.
    private mutating func settle() {
        var highest = 0
        for (index, line) in lines.enumerated() {
            if let level = line.level, level > highest { lines[index] = line.at(highest) }
            highest = (lines[index].level ?? -1) + 1
        }
    }

    private static func without(_ taken: [NSRange], _ range: NSRange) -> [NSRange] {
        taken.filter { NSIntersectionRange($0, range).length > 0 }.reduce([range]) { parts, taken in
            parts.flatMap { part -> [NSRange] in
                guard NSIntersectionRange(part, taken).length > 0 else { return [part] }
                return [NSRange(location: part.location, length: max(0, taken.location - part.location)), NSRange(location: NSMaxRange(taken), length: max(0, NSMaxRange(part) - NSMaxRange(taken)))].filter { $0.length > 0 }
            }
        }
    }

    /// Jira's names, code blocks and ends of lines have no look, so none is shown.
    private mutating func tidy() {
        let bare = mentionRanges + zip(lineRanges, lines).map { $1 == .code ? NSRange(location: $0.location, length: $0.length + 1) : NSRange(location: NSMaxRange($0), length: 1) }
        spans = spans.flatMap { span in Self.without(bare, span.range).map { Span(range: $0, look: span.look) } }.filter { $0.range.length > 0 && $0.look != .plain }.sorted { $0.range.location < $1.range.location }.reduce(into: []) { all, span in
            if let last = all.last, last.look == span.look, NSMaxRange(last.range) == span.range.location { all[all.count - 1].range.length += span.range.length } else { all.append(span) }
        }
    }

    private mutating func change(_ range: NSRange, _ change: (inout Look) -> Void) {
        var pieces: [Span] = [], place = range.location
        while place < NSMaxRange(range) {
            let next = spans.first { NSMaxRange($0.range) > place }
            let isIn = next.map { $0.range.location <= place } ?? false
            let end = min(NSMaxRange(range), next.map { isIn ? NSMaxRange($0.range) : $0.range.location } ?? NSMaxRange(range))
            var look = isIn ? next?.look ?? .plain : .plain
            change(&look)
            pieces.append(Span(range: NSRange(location: place, length: end - place), look: look)); place = end
        }
        spans = spans.flatMap { span -> [Span] in
            let left = NSRange(location: span.range.location, length: max(0, min(NSMaxRange(span.range), range.location) - span.range.location))
            let start = max(span.range.location, NSMaxRange(range))
            return [Span(range: left, look: span.look), Span(range: NSRange(location: start, length: max(0, NSMaxRange(span.range) - start)), look: span.look)]
        } + pieces
        tidy()
    }

    /// The parts of a selection that can have a look: no code block and no name.
    private func parts(of range: NSRange) -> [NSRange] {
        let names = mentionRanges
        return zip(lineRanges, lines).compactMap { $1 == .code ? nil : NSIntersectionRange($0, range) }.filter { $0.length > 0 }.flatMap { Self.without(names, $0) }
    }

    public func isLinked(_ range: NSRange) -> Bool {
        let parts = parts(of: range)
        return !parts.isEmpty && parts.allSatisfy { part in Self.without(spans.filter { $0.look.link != nil }.map(\.range), part).isEmpty }
    }

    public func canHaveLook(_ range: NSRange) -> Bool { !parts(of: range).isEmpty }

    /// Gives letters a style, or takes it when all have it. Jira's code has no other style.
    public mutating func toggle(_ style: Style, in range: NSRange) {
        let parts = parts(of: range), isOn = self.style(in: range).contains(style)
        for part in parts { change(part) { $0.style = Self.toggled(style, in: $0.style, isOn: isOn) } }
    }

    public static func toggled(_ style: Style, in all: Style, isOn: Bool) -> Style {
        if isOn { return all.subtracting(style) }
        return style == .code ? .code : all.union(style).subtracting(.code)
    }

    /// What was typed as an address, ready for a link. Nil for one Jira would refuse.
    public static func address(_ typed: String) -> String? {
        // "a.b:80" has no scheme, "mailto:a@b.c" has one.
        let text = typed.contains(/^[A-Za-z][A-Za-z0-9+.\-]*:(?!\d)/) ? typed : "https://" + typed
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text) else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https": guard url.host()?.isEmpty == false else { return nil }
        case "mailto": guard text.contains("@") else { return nil }
        default: return nil
        }
        // Hangul in it is written in signs.
        return url.absoluteString
    }

    public mutating func link(_ range: NSRange, to address: String?) {
        for part in parts(of: range) { change(part) { $0.link = address } }
    }

    /// The whole of the link a place is in or right behind.
    public func linkRange(at location: Int) -> NSRange? {
        let parts = spans.filter { $0.look.link != nil }
        guard var index = parts.firstIndex(where: { NSLocationInRange(location, $0.range) }) ?? parts.firstIndex(where: { NSMaxRange($0.range) == location }) else { return nil }
        func goesOn(_ next: Int) -> Bool { parts[next].look.link == parts[next + 1].look.link && NSMaxRange(parts[next].range) == parts[next + 1].range.location }
        while index > 0, goesOn(index - 1) { index -= 1 }
        var range = parts[index].range
        while index + 1 < parts.count, goesOn(index) { index += 1; range.length += parts[index].range.length }
        return range
    }

    private mutating func set(_ line: Line, at index: Int) {
        lines[index] = line
        tidy()
    }

    /// Makes lines a list, a quote or a code block, or plain when all are that already.
    public mutating func toggle(_ kind: Line, lines range: ClosedRange<Int>) {
        let isOn = lines[range].allSatisfy { $0.isSameKind(as: kind) }
        for index in range { set(isOn ? .plain : kind.at(lines[index].level ?? 0), at: index) }
        settle()
    }

    /// Moves lines of a list in or out. False when none is one.
    public mutating func indent(_ range: ClosedRange<Int>, by step: Int) -> Bool {
        guard lines[range].contains(where: { $0.level != nil }) else { return false }
        for index in range {
            guard let level = lines[index].level else { continue }
            // Only below a line it can belong to.
            let highest = index > 0 ? (lines[index - 1].level ?? -1) + 1 : 0
            lines[index] = lines[index].at(max(0, min(level + step, highest, Self.deepest)))
        }
        settle()
        return true
    }

    /// Return on an empty line, or delete at the start of one: a list's line goes out a level, then all end.
    public mutating func leave(line index: Int) -> Bool {
        guard lines[index] != .plain else { return false }
        if let level = lines[index].level, level > 0 { lines[index] = lines[index].at(level - 1) } else { lines[index] = .plain }
        settle()
        return true
    }

    public mutating func mention(_ person: Choice, at location: Int) { mentions.add(person, at: location); tidy() }
    public var mentionRanges: [NSRange] { people.map(\.range) }
    /// In a code block a name is text.
    var people: [(range: NSRange, person: Choice)] { mentions.people(in: text).filter { lines[line(at: $0.range.location)] != .code } }

    /// Addresses that become links by themselves.
    public var addressRanges: [NSRange] { zip(lineRanges, lines).flatMap { $1 == .code ? [] : addresses(in: $0) } }

    /// The addresses in some letters, each as a whole however its parts look. Links, code and names have none.
    func addresses(in range: NSRange) -> [NSRange] {
        let taken = mentionRanges + spans.filter { $0.look.link != nil || $0.look.style.contains(.code) }.map(\.range)
        return Self.without(taken, range).flatMap { part -> [NSRange] in
            var place = part.location
            return ADF.addresses(in: units.substring(with: part)).compactMap { piece in
                defer { place += piece.text.utf16.count }
                return piece.isAddress ? NSRange(location: place, length: piece.text.utf16.count) : nil
            }
        }
    }

    // MARK: Signs that turn into what they mean

    /// Call when a letter was typed before `caret`. Returns where the caret belongs when something was turned.
    public mutating func turn(at caret: Int) -> Int? {
        let index = line(at: caret), range = lineRanges[index]
        guard lines[index] != .code else { return nil }
        let before = units.substring(with: NSRange(location: range.location, length: caret - range.location))
        if lines[index] == .plain, let kind = Self.signs[before] {
            replace(NSRange(location: range.location, length: caret - range.location), with: "", look: .plain)
            set(kind, at: index)
            return range.location
        }
        return turnInline(before, start: range.location, caret: caret)
    }

    private static let signs: [String: Line] = ["- ": .bullet(0), "* ": .bullet(0), "1. ": .number(0), "> ": .quote, "```": .code]

    private mutating func turnInline(_ before: String, start: Int, caret: Int) -> Int? {
        func count(_ text: Substring) -> Int { text.utf16.count }
        /// The letters stay; the signs around them go, the later one first.
        /// Nil also when nothing between them could have the look: the signs would be gone for nothing.
        func strip(_ all: Substring, _ head: Int, _ tail: Int, inCode: Bool = false) -> NSRange? {
            let from = caret - count(all)
            guard ![from, caret - 1].contains(where: { look(at: $0).style.contains(.code) }) else { return nil }
            let inner = parts(of: NSRange(location: from + head, length: count(all) - head - tail))
            guard !inner.isEmpty, inCode || !inner.allSatisfy({ common(in: $0).contains(.code) }) else { return nil }
            replace(NSRange(location: caret - tail, length: tail), with: "", look: .plain)
            replace(NSRange(location: from, length: head), with: "", look: .plain)
            return NSRange(location: from, length: count(all) - head - tail)
        }
        func comesAfterWord(_ all: Substring) -> Bool { before[..<all.startIndex].last.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false }
        var turned: NSRange?
        /// Code is being written: its closing sign will turn all of it.
        func isInCode(_ all: Substring) -> Bool { before[..<all.startIndex].count { $0 == "`" } % 2 == 1 }
        /// Signs in an address belong to it.
        func isInAddress(_ all: Substring) -> Bool { before[..<all.startIndex].split(whereSeparator: \.isWhitespace).last.map { $0.endIndex == all.startIndex && $0.contains("://") } ?? false }
        func stays(_ all: Substring) -> Bool { isInCode(all) || isInAddress(all) }
        if let match = before.firstMatch(of: /`([^`]+)`$/) {
            guard !isInAddress(match.output.0) else { return nil }
            turned = strip(match.output.0, 1, 1, inCode: true)
            if let turned { change(turned) { $0 = Look(.code, link: $0.link) } }
        } else if let match = before.firstMatch(of: /\*\*([^\s*](?:[^*]*[^\s*])?)\*\*$/), before[..<match.output.0.startIndex].last != "*", !stays(match.output.0) {
            turned = strip(match.output.0, 2, 2)
            if let turned { change(turned) { if !$0.style.contains(.code) { $0.style.insert(.bold) } } }
        } else if let match = before.firstMatch(of: /~~([^\s~](?:[^~]*[^\s~])?)~~$/), !stays(match.output.0) {
            turned = strip(match.output.0, 2, 2)
            if let turned { change(turned) { if !$0.style.contains(.code) { $0.style.insert(.strike) } } }
        } else if let match = before.firstMatch(of: /_([^\s_](?:[^_]*[^\s_])?)_$/), !comesAfterWord(match.output.0), !stays(match.output.0) {
            turned = strip(match.output.0, 1, 1)
            if let turned { change(turned) { if !$0.style.contains(.code) { $0.style.insert(.italic) } } }
        } else if let match = before.firstMatch(of: /\[([^\]\[]+)\]\((https?:\/\/(?:[^\s()]|\([^\s()]*\))+)\)$/), !isInCode(match.output.0), let address = Self.address(String(match.output.2)) {
            turned = strip(match.output.0, 1, count(match.output.2) + 3, inCode: true)
            if let turned { change(turned) { $0.link = address } }
        }
        return turned.map(NSMaxRange)
    }
}
