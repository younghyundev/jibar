import Foundation
import Testing
@testable import JiraCore

@Suite struct DraftTests {
    private func all(_ draft: Draft) -> NSRange { NSRange(location: 0, length: draft.length) }

    /// Typed a letter at a time, as in the field.
    private func typed(_ text: String, into start: Draft = Draft()) -> Draft {
        var draft = start, caret = draft.length, look: Draft.Look?
        for letter in text {
            draft.replace(NSRange(location: caret, length: 0), with: String(letter), look: look)
            caret += String(letter).utf16.count
            if let next = draft.turn(at: caret) { caret = next; look = .plain }
        }
        return draft
    }
    private func spans(_ draft: Draft) -> [String] { draft.spans.map { "\((draft.text as NSString).substring(with: $0.range)):\($0.look.style.rawValue)\($0.look.link ?? "")" } }

    @Test(arguments: [
        ("**굵게** 끝", "굵게 끝", ["굵게:1"]), ("**버전(2.4.0)**은", "버전(2.4.0)은", ["버전(2.4.0):1"]), ("_기울임_ 끝", "기울임 끝", ["기울임:2"]), ("~~취소~~함", "취소함", ["취소:4"]),
        ("`a*b_c` 끝", "a*b_c 끝", ["a*b_c:8"]), ("[문서](https://a.b/c)를", "문서를", ["문서:0https://a.b/c"]), ("**가 _나_ 다**", "가 나 다", ["가 :1", "나:3", " 다:1"]), ("가 **나** 다 **라**", "가 나 다 라", ["나:1", "라:1"]),
        ("👍 **굵게**", "👍 굵게", ["굵게:1"]), ("[문서](https://a.b/_v1_/c)", "문서", ["문서:0https://a.b/_v1_/c"]), ("https://a.b **가**", "https://a.b 가", ["가:1"]), ("[문서](https://a.b/c_(d))를", "문서를", ["문서:0https://a.b/c_(d)"]),
    ]) func signsTurnIntoWhatTheyMean(_ typedText: String, _ text: String, _ looks: [String]) {
        let draft = typed(typedText)
        #expect(draft.text == text && spans(draft) == looks)
    }

    @Test(arguments: ["2*3*4", "snake_case_name", "가_나_다", "** 가 **", "****", "a ~~ b ~~", "[가](javascript:x)", "[가](https://)", "``", "3~5일", "`**가**", "값-1", "a - b", "11. 가", "https://a.b/_v_/~~c~~", "https://a.b/**c**`d`"]) func whatOnlyLooksLikeASignStays(_ text: String) {
        let draft = typed(text)
        #expect(draft.text == text && draft.spans.isEmpty && draft.lines == [.plain])
    }

    @Test func signsInCodeStay() {
        #expect(typed("```**가** - `b`").text == "**가** - `b`")
        #expect(typed("`a **b** c`").text == "a **b** c" && typed("`a` **b**").text == "a b")
    }

    @Test func aSignAtTheStartBeginsAList() {
        #expect(typed("- 하나\n둘").lines == [.bullet(0), .bullet(0)] && typed("- 하나\n둘").text == "하나\n둘")
        #expect(typed("* 하나").lines == [.bullet(0)] && typed("1. 하나").lines == [.number(0)] && typed("> 말").lines == [.quote] && typed("```x").lines == [.code])
        #expect(typed("앞\n- 뒤").lines == [.plain, .bullet(0)])
        // Not again inside one.
        #expect(typed("- - 가").text == "- 가")
        #expect(!typed("- ").isEmpty && typed("- ").text.isEmpty && Draft().isEmpty)
    }

    @Test func listsGoInAndOutAndEnd() {
        var draft = typed("1. 가\n나\n다")
        func indent(_ line: Int, _ step: Int) -> Bool { draft.indent(line...line, by: step) }
        func leave(_ line: Int) -> Bool { draft.leave(line: line) }
        // The first has none it could belong to.
        var did = indent(0, 1)
        #expect(did && draft.lines[0] == .number(0))
        did = draft.indent(1...2, by: 1)
        #expect(did && draft.lines == [.number(0), .number(1), .number(1)])
        did = indent(2, -1)
        #expect(did && draft.lines == [.number(0), .number(1), .number(0)] && (0..<3).map(draft.number) == [1, 1, 2])
        did = leave(1)
        #expect(did && draft.lines[1] == .number(0))
        did = leave(1)
        #expect(did && draft.lines[1] == .plain && (0..<3).map(draft.number) == [1, 0, 1])
        did = leave(1)
        #expect(!did)
        did = indent(1, 1)
        #expect(!did)
        draft.toggle(.bullet(0), lines: 0...2)
        #expect(draft.lines == [.bullet(0), .bullet(0), .bullet(0)])
        draft.toggle(.bullet(0), lines: 0...2)
        #expect(draft.lines == [.plain, .plain, .plain])
    }

    @Test func looksKeepTheirPlaces() {
        var draft = typed("가 **나다** 라")
        draft.replace(NSRange(location: 0, length: 0), with: "👍")
        #expect(spans(draft) == ["나다:1"])
        draft.replace(NSRange(location: 5, length: 0), with: "x") // Inside: bold too.
        #expect(spans(draft) == ["나x다:1"])
        draft.replace(NSRange(location: 7, length: 0), with: "!") // Right after: goes on.
        #expect(spans(draft) == ["나x다!:1"])
        draft.replace(NSRange(location: 6, length: 4), with: "")
        #expect(draft.text == "👍가 나x" && spans(draft) == ["나x:1"])
        draft.replace(all(draft), with: "")
        #expect(draft.isEmpty)
    }

    @Test func aLinkDoesNotGoOn() {
        var draft = typed("[문서](https://a.b)")
        #expect(draft.lookForTyping(at: 2) == .plain && draft.lookForTyping(at: 1).link == "https://a.b" && draft.linkRange(at: 2) == all(draft) && draft.linkRange(at: 0) == all(draft))
        draft.link(all(draft), to: nil)
        #expect(draft.spans.isEmpty && draft.linkRange(at: 1) == nil)
    }

    @Test func linesChangeWithTheirBreaks() {
        var draft = typed("앞\n- 하나\n둘\n셋")
        draft.replace(NSRange(location: 4, length: 3), with: "") // Joins "하나" and "셋".
        #expect(draft.text == "앞\n하나셋" && draft.lines == [.plain, .bullet(0)])
        draft.replace(NSRange(location: 0, length: 0), with: "가\n나\n")
        #expect(draft.lines == [.plain, .plain, .plain, .bullet(0)])
        draft.replace(NSRange(location: 5, length: 1), with: "")
        #expect(draft.text == "가\n나\n앞하나셋" && draft.lines == [.plain, .plain, .plain])
    }

    @Test func togglingTakesOnlyWhatAllHave() {
        var draft = typed("**가**나")
        #expect(draft.style(in: NSRange(location: 0, length: 1)) == .bold && draft.style(in: all(draft)) == [])
        draft.toggle(.bold, in: all(draft))
        #expect(spans(draft) == ["가나:1"])
        draft.toggle(.italic, in: NSRange(location: 1, length: 1))
        #expect(spans(draft) == ["가:1", "나:3"] && draft.style(in: all(draft)) == .bold)
        draft.toggle(.code, in: NSRange(location: 1, length: 1))
        #expect(spans(draft) == ["가:1", "나:8"])
        draft.toggle(.bold, in: all(draft)); draft.toggle(.bold, in: all(draft))
        #expect(draft.spans.isEmpty)
        draft.toggle(.bold, in: all(draft)); draft.toggle(.code, lines: 0...0)
        #expect(draft.spans.isEmpty && draft.lines == [.code])
        draft.toggle(.bold, in: all(draft))
        #expect(draft.spans.isEmpty)
    }

    @Test func signsKeepMentions() {
        var draft = Draft("**@김철 봐요*")
        draft.mention(Choice(id: "u1", name: "김철"), at: 2)
        draft.replace(NSRange(location: draft.length, length: 0), with: "*")
        let caret = draft.turn(at: draft.length)
        #expect(caret == 6)
        #expect(draft.text == "@김철 봐요" && draft.mentionRanges == [NSRange(location: 0, length: 3)] && spans(draft) == [" 봐요:1"])
    }

    @Test func aNameHasNoLookAndIsTextInCode() {
        let person = Choice(id: "u1", name: "김철")
        var draft = Draft("@김철 봐요")
        draft.mention(person, at: 0)
        draft.link(NSRange(location: 0, length: 3), to: "https://a.b")
        #expect(draft.spans.isEmpty && !draft.canHaveLook(NSRange(location: 0, length: 3)) && draft.canHaveLook(all(draft)))
        draft.toggle(.bold, in: all(draft))
        #expect(spans(draft) == [" 봐요:1"] && draft.style(in: all(draft)) == .bold)
        #expect(json(draft.document).contains("mention"))
        draft.toggle(.code, lines: 0...0)
        #expect(draft.mentionRanges.isEmpty && !json(draft.document).contains("mention"))
        draft.toggle(.code, lines: 0...0)
        #expect(draft.mentionRanges.count == 1)
        // Behind a name goes on what was written before it.
        var bold = typed("**가**")
        bold.replace(NSRange(location: 1, length: 0), with: "@김철")
        bold.mention(person, at: 1)
        #expect(bold.lookForTyping(at: 4) == Draft.Look(.bold))
    }

    @Test func anAddressIsOneJiraTakes() {
        #expect(Draft.address("a.b/c?d=1") == "https://a.b/c?d=1" && Draft.address("http://a.b") == "http://a.b")
        #expect(Draft.address("https://a.b/지라") == "https://a.b/%EC%A7%80%EB%9D%BC")
        #expect(Draft.address("a.b:80/c") == "https://a.b:80/c" && Draft.address("mailto:a@b.c") == "mailto:a@b.c")
        for wrong in ["https://", "javascript:x", "file:x", "mailto:x", "javascript://x", "a b.c", "ftp://a.b"] { #expect(Draft.address(wrong) == nil) }
    }

    @Test func aLineJoinedToCodeIsCode() {
        var draft = typed("```가\n나")
        draft.lines = [.code, .plain]
        draft.toggle(.bold, in: NSRange(location: 2, length: 1))
        #expect(!draft.spans.isEmpty)
        draft.replace(NSRange(location: 1, length: 1), with: "")
        #expect(draft.text == "가나" && draft.lines == [.code] && draft.spans.isEmpty)
        #expect(draft.lookForTyping(at: 99) == .plain)
    }

    @Test func whatReplacesAWholeLinkIsNone() {
        var draft = typed("[문서](https://a.b)")
        draft.replace(all(draft), with: "https://c.d")
        #expect(draft.spans.isEmpty && draft.addressRanges == [all(draft)])
        var part = typed("[문서들](https://a.b)")
        part.replace(NSRange(location: 1, length: 1), with: "x")
        #expect(spans(part) == ["문x들:0https://a.b"])
        #expect(typed("```https://a.b").addressRanges.isEmpty)
    }

    @Test func aLongCommentIsReadAtOnce() throws {
        let looks = (0..<200).map { ["type": "text", "text": "가\($0)", "marks": $0 % 2 == 0 ? [["type": "strong"]] : []] as [String: Any] }
        let code = ["type": "text", "text": (0..<2000).map { "let a\($0) = 1" }.joined(separator: "\n")]
        let document = ["type": "doc", "version": 1, "content": [["type": "paragraph", "content": looks], ["type": "codeBlock", "content": [code]]]] as [String: Any]
        var draft: Draft?
        let time = ContinuousClock().measure { draft = Draft(document: document) }
        #expect(try #require(draft).lines.count == 2001 && time < .seconds(2))
    }

    @Test func signsAroundWhatHasNoLookStay() {
        for text in ["[@김철](https://a.b", "**@김철*", "`@김철"] {
            var draft = Draft(text)
            draft.mention(Choice(id: "u1", name: "김철"), at: (text as NSString).range(of: "@").location)
            draft.replace(NSRange(location: draft.length, length: 0), with: String(text.first == "[" ? ")" : text.first!))
            let caret = draft.turn(at: draft.length)
            #expect(caret == nil && draft.mentionRanges.count == 1 && draft.length == text.utf16.count + 1)
        }
        #expect(typed("**`a`**").text == "**a**")
    }

    @Test func aLinkInTwoLinesIsTwo() {
        var draft = typed("[hello](https://a.b)")
        draft.replace(NSRange(location: 2, length: 0), with: "\n")
        #expect(draft.linkRange(at: 0) == NSRange(location: 0, length: 2) && draft.isLinked(all(draft)))
        draft.replace(NSRange(location: 3, length: 3), with: ""); draft.replace(NSRange(location: 0, length: 2), with: "")
        #expect(draft.text == "\n" && draft.spans.isEmpty && !draft.isLinked(all(draft)))
    }

    @Test func aSelectionOfLinesIsWhatIsSelected() {
        var draft = typed("하나\n둘\n셋")
        #expect(draft.lines(in: NSRange(location: 0, length: 3)) == 0...0 && draft.lines(in: NSRange(location: 0, length: 4)) == 0...1 && draft.lines(in: NSRange(location: 3, length: 0)) == 1...1 && draft.lines(in: NSRange(location: 2, length: 1)) == 0...0)
        // A line break has no look and doesn't count.
        draft.toggle(.bold, in: NSRange(location: 0, length: 4))
        #expect(draft.style(in: NSRange(location: 0, length: 4)) == .bold)
        draft.toggle(.bold, in: NSRange(location: 0, length: 4))
        #expect(draft.spans.isEmpty)
    }

    @Test func aListKeepsItsStepsWhenALineLeaves() {
        var draft = typed("- A\nB\nC\nD")
        draft.lines = [.bullet(0), .bullet(1), .bullet(0), .bullet(1)]
        _ = draft.leave(line: 0)
        #expect(draft.lines == [.plain, .bullet(0), .bullet(0), .bullet(1)])
    }

    // MARK: Documents

    @Test func anAddressStaysOneHoweverItsPartsLook() throws {
        var draft = Draft("https://a.b/docs 참고")
        draft.toggle(.bold, in: NSRange(location: 12, length: 4))
        let written = json(draft.document)
        #expect(written.components(separatedBy: #""href":"https:\/\/a.b\/docs""#).count == 3 && written.contains(#""text":"docs""#))
        #expect(json(try #require(Draft(document: draft.document)).document) == written)
    }

    @Test func breaksInTheLettersAreBreaks() throws {
        let text = ["type": "text", "text": "가\n\n나\n다", "marks": [["type": "strong"]]] as [String: Any]
        let draft = try #require(Draft(document: ["type": "doc", "version": 1, "content": [["type": "paragraph", "content": [text]]]] as [String: Any]))
        #expect(draft.text == "가\n\n나\n다")
        #expect(json(draft.document).contains("hardBreak"))
    }

    private func json(_ value: Any?) -> String {
        guard let value, let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return "nil" }
        return String(decoding: data, as: UTF8.self)
    }

    @Test func writesWhatJiraReads() {
        let draft = typed("**가** 나\n둘째\n- `a`\n안\n\n끝\n\n말\n\n밖")
        // Return on an empty line is the view's to handle; here the lines are set.
        var set = draft
        set.lines = [.plain, .plain, .bullet(0), .bullet(1), .plain, .plain, .plain, .quote, .plain, .plain]
        #expect(json((set.document?["content"] as? [Any])) == #"[{"content":[{"marks":[{"type":"strong"}],"text":"가","type":"text"},{"text":" 나","type":"text"},{"type":"hardBreak"},{"text":"둘째","type":"text"}],"type":"paragraph"},{"content":[{"content":[{"content":[{"marks":[{"type":"code"}],"text":"a","type":"text"}],"type":"paragraph"},{"content":[{"content":[{"content":[{"text":"안","type":"text"}],"type":"paragraph"}],"type":"listItem"}],"type":"bulletList"}],"type":"listItem"}],"type":"bulletList"},{"content":[{"text":"끝","type":"text"}],"type":"paragraph"},{"content":[{"content":[{"text":"말","type":"text"}],"type":"paragraph"}],"type":"blockquote"},{"content":[{"text":"밖","type":"text"}],"type":"paragraph"}]"#)
    }

    @Test func theItemJustBegunIsNotSent() {
        #expect(json(typed("- 하나\n").document) == json(typed("- 하나").document))
        #expect(typed("- ").document == nil && typed("```\n").document == nil && typed("> \n").document == nil)
        // One in the middle was meant.
        #expect(json(typed("- 하나\n\n셋").document).contains(#"{"content":[{"type":"paragraph"}],"type":"listItem"}"#))
    }

    @Test func codeIsSentAsItIs() {
        #expect(json(typed("```let a = 1\n\n  b https://a.b").document?["content"]) == #"[{"content":[{"text":"let a = 1\n\n  b https:\/\/a.b","type":"text"}],"type":"codeBlock"}]"#)
    }

    @Test(arguments: [
        "가 나", "**굵게** _기울임_ ~~취소~~ `코드` [문서](https://a.b/c) https://a.b", "- 하나\n둘", "1. 하나\n둘", "앞\n- 하나", "> 말\n둘째", "```a\n\nb", "- 하나\n**둘** 셋", "[https://a.b/c](https://a.b/d) 가", "가\n\n나\n다",
    ]) func whatWasWrittenComesBack(_ text: String) throws {
        let draft = typed(text), document = try #require(draft.document)
        let back = try #require(Draft(document: document))
        #expect(back == draft && json(back.document) == json(document))
    }

    @Test func nestedListsAndSoftBreaksComeBack() throws {
        var draft = typed("- 하나\n둘\n셋\n넷")
        draft.lines = [.bullet(0), .number(1), .number(1), .bullet(0)]
        draft.replace(NSRange(location: 2, length: 0), with: "\u{2028}더")
        #expect(json(draft.document).contains("hardBreak"))
        #expect(try #require(Draft(document: draft.document)) == draft)
        // One that lost the line above it is still a list.
        draft.lines = [.plain, .number(1), .bullet(0), .bullet(2)]
        #expect(json(draft.document).contains("orderedList"))
    }
}
