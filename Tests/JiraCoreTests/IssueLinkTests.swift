import AppKit
import Foundation
import Testing
import WebKit
@testable import JiraCore

@MainActor @Suite struct IssueLinkTests {
    let transport = FakeTransport()
    let model = AppModel()

    private static let types = """
    {"issueLinkTypes":[{"id":"9","name":"Polaris work item link","inward":"is implemented by","outward":"implements"},{"id":"8","name":"Review","inward":"검토 대상","outward":"검토"},
    {"id":"4","name":"Cloners","inward":"is cloned by","outward":"clones"},{"id":"1","name":"Blocks","inward":"is blocked by","outward":"blocks"},{"id":"2","name":"Relates","inward":"relates to","outward":"relates to"}]}
    """
    nonisolated private static func short(_ key: String) -> String { #"{"key":"\#(key)","fields":{"summary":"\#(key) 제목","status":{"name":"상태","statusCategory":{"key":"new"}}}}"# }
    nonisolated private static func related(_ id: String, _ key: String, isInward: Bool = false) -> String {
        #"{"id":"\#(id)","type":{"id":"2","inward":"relates to","outward":"relates to"},"\#(isInward ? "inwardIssue" : "outwardIssue")":\#(short(key))}"#
    }

    private func answer(_ links: [String], canLink: Bool = true) {
        let meta = canLink ? #","editmeta":{"fields":{"issuelinks":{"operations":["add","copy"]}}}"# : ""
        transport.on("/rest/api/3/issue/AB-1", #"{"key":"AB-1","fields":{"summary":"요약","status":{"name":"작업 중"},"issuelinks":[\#(links.joined(separator: ","))]}\#(meta)}"#)
    }

    private func open(_ links: [String] = [], canLink: Bool = true) async {
        answer(links, canLink: canLink)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        transport.on("/rest/api/3/issueLinkType", Self.types)
        if model.phase != .ready { model.connect(client(transport)) }
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false && model.open?.issue != nil })
    }

    private var account: String { model.client!.account }
    private var html: String { IssuePage.page(issue: model.open!.issue!, comments: CommentPage(comments: [], total: 0), focus: nil, site: site).html }
    private func finder() async -> LinkFinder { let finder = LinkFinder(model, key: "AB-1"); await finder.start(); return finder }

    @Test func offersBothEndsOfEveryTypeOnce() async throws {
        await open()
        let relations = try await model.relations()
        #expect(relations.map(\.name) == ["관련된 일", "이 작업을 막는 일", "이 작업을 기다리는 일", "복제본", "복제 원본"].map { localized(.init($0)) } + ["검토", "검토 대상"])
        #expect(relations.map(\.isCommon) == [true, true, true, false, false, false, false])
        #expect(relations.map(\.sign) == [.related, .blockedBy, .blocks, .copy, .copy, .other, .other])
        _ = try await model.relations()
        #expect(transport.requests("/rest/api/3/issueLinkType").count == 1)
    }

    /// As in Jira's own answers: an issue that is told "blocks" is the inward one of the link.
    @Test func eachEndIsOnTheRightSide() async throws {
        await open()
        transport.on("POST /rest/api/3/issueLink", 201, "")
        for relation in try await model.relations().prefix(3) { try await model.link("AB-1", to: "AB-2", as: relation, account: account) }
        let bodies = transport.requests("POST /rest/api/3/issueLink").map(FakeTransport.body)
        #expect(bodies.map { ($0["type"] as? [String: String])?["id"] } == ["2", "1", "1"])
        #expect(bodies.map { ($0["inwardIssue"] as? [String: String])?["key"] } == ["AB-1", "AB-2", "AB-1"])
        #expect(bodies.map { ($0["outwardIssue"] as? [String: String])?["key"] } == ["AB-2", "AB-1", "AB-2"])
    }

    @Test func aChosenIssueIsLinkedAndShown() async throws {
        await open([Self.related("11", "AB-3")])
        transport.on("/rest/api/3/search/jql", #"{"issues":[\#(["AB-1", "AB-3", "AB-4", "AB-5"].map(Self.short).joined(separator: ","))]}"#)
        transport.on("POST /rest/api/3/issueLink") { [transport] _ in
            transport.on("/rest/api/3/issue/AB-1", #"{"key":"AB-1","fields":{"summary":"요약","issuelinks":[\#(Self.related("11", "AB-3")),\#(Self.related("12", "AB-4"))]}}"#)
            return (201, "")
        }
        let finder = await finder()
        finder.text = "제목"
        #expect(finder.isWaiting)
        await finder.search()
        // Not itself; what is linked already is passed over.
        #expect(finder.shown.map(\.key) == ["AB-3", "AB-4", "AB-5"] && finder.place == 1)
        finder.move(by: -1); #expect(finder.place == 1)
        finder.move(by: 1); finder.move(by: 1); #expect(finder.place == 2)
        finder.point(at: 0); #expect(finder.place == 2)
        finder.point(at: 1)
        #expect(await finder.link())
        #expect(model.links(of: "AB-1").flatMap(\.issues).map(\.key) == ["AB-3", "AB-4"])
        // In another relation it can be linked once more.
        finder.relation = finder.relations[1]
        #expect(finder.place == 0 && !finder.isLinked(finder.shown[0]))
    }

    @Test func returnBeforeTheAnswerLinksTheFirstOne() async {
        await open()
        transport.on("/rest/api/3/search/jql") { _ in Thread.sleep(forTimeInterval: 0.1); return (200, #"{"issues":[\#(Self.short("AB-4"))]}"#) }
        transport.on("POST /rest/api/3/issueLink", 201, "")
        let finder = await finder()
        finder.text = "제목"
        #expect(await finder.link())
        #expect(transport.requests("POST /rest/api/3/issueLink").count == 1)
        finder.text = "다른 말"
        let task = Task { await finder.link() }
        #expect(await waitUntil { transport.requests("/rest/api/3/search/jql").contains { $0.url!.query(percentEncoded: false)!.contains("다른") } })
        finder.text = "또 다른"
        #expect(await task.value == false)
        #expect(transport.requests("POST /rest/api/3/issueLink").count == 1)
        // Nor when the window was closed or the relation changed before the answer.
        let wasThere = { let text = finder.text; finder.text = "잠깐"; finder.text = text }
        for change in [{ finder.relation = finder.relations[1] }, wasThere, { finder.isSeen = false }] {
            finder.text += " 더"
            let count = transport.requests("/rest/api/3/search/jql").count, task = Task { await finder.link() }
            #expect(await waitUntil { transport.requests("/rest/api/3/search/jql").count > count })
            change()
            #expect(await task.value == false)
        }
        #expect(transport.requests("POST /rest/api/3/issueLink").count == 1)
    }

    @Test func recentIssuesComeFirstWithTheirStatus() async {
        transport.on("/rest/api/3/issue/AB-7", #"{"key":"AB-7","fields":{"summary":"본 것"}}"#)
        transport.on("/rest/api/3/issue/AB-7/comment", commentsJSON)
        await open()
        model.openIssue(IssueLink(key: "AB-7"))
        #expect(await waitUntil { model.open?.isLoading == false })
        await open()
        transport.on("/rest/api/3/search/jql", #"{"issues":[\#(Self.short("AB-7"))]}"#)
        let finder = await finder()
        #expect(finder.shown.map(\.key) == ["AB-7"] && finder.shown.first?.status == "상태" && finder.place == 0)
    }

    @Test func aFailureIsToldInTheWindowOrAfterIt() async {
        await open()
        transport.on("/rest/api/3/search/jql", #"{"issues":[\#(Self.short("AB-4"))]}"#)
        transport.on("POST /rest/api/3/issueLink", 403, "{}")
        let finder = await finder()
        finder.text = "제목"
        #expect(await finder.link() == false)
        let refused = localized("이 티켓의 연결을 바꿀 권한이 없습니다.")
        #expect(finder.error == refused && !finder.isLinking && model.editError("AB-1") == nil)
        finder.isSeen = false
        #expect(await finder.link() == false)
        #expect(model.editError("AB-1") == refused)
        transport.on("POST /rest/api/3/issueLink", 502, "")
        finder.isSeen = true
        _ = await finder.link()
        // The next try ends what was told of the last one.
        #expect(model.editError("AB-1") == nil)
        #expect(finder.error == JiraError.unconfirmed.localizedDescription)
    }

    @Test func relationsCanBeAskedForAgain() async {
        await open()
        transport.on("/rest/api/3/issueLinkType", 500, "{}")
        let finder = await finder()
        #expect(finder.relations.isEmpty && finder.relationError != nil)
        // A search in between leaves that as it is.
        transport.on("/rest/api/3/search/jql", #"{"issues":[\#(Self.short("AB-4"))]}"#)
        finder.text = "제목"
        await finder.search()
        #expect(finder.shown.count == 1 && finder.relationError != nil)
        #expect(await finder.link() == false)
        transport.on("/rest/api/3/issueLinkType", Self.types)
        await finder.loadRelations()
        #expect(finder.relationError == nil && finder.relation?.name == localized("관련된 일"))
    }

    /// An answer that comes after what was typed has changed and changed back is an old one.
    @Test func anOldAnswerDoesNotReplaceTheNewOne() async {
        await open()
        let finder = await finder(), slow = DispatchSemaphore(value: 0)
        func asked() -> Int { transport.requests("/rest/api/3/search/jql").count }
        transport.on("/rest/api/3/search/jql") { _ in _ = slow.wait(timeout: .now() + 5); return (200, #"{"issues":[\#(Self.short("AB-4"))]}"#) }
        finder.text = "제목"
        let count = asked(), first = Task { await finder.search() }
        #expect(await waitUntil { asked() > count })
        transport.on("/rest/api/3/search/jql", #"{"issues":[\#(Self.short("AB-5"))]}"#)
        finder.text = "다른"; await finder.search()
        finder.text = "제목"; await finder.search()
        #expect(finder.shown.map(\.key) == ["AB-5"])
        slow.signal(); await first.value
        #expect(finder.shown.map(\.key) == ["AB-5"])
    }

    @Test func aSiteWithoutRelationsSaysSo() async {
        await open()
        transport.on("/rest/api/3/issueLinkType", #"{"issueLinkTypes":[]}"#)
        #expect(await finder().relationError == localized("이 사이트에는 고를 수 있는 관계가 없습니다."))
    }

    /// The issue is asked for once more while the answer after a removal is awaited.
    @Test func theLastAnswerTellsWhetherALinkIsGone() async throws {
        await open([Self.related("11", "AB-3")])
        transport.on("DELETE /rest/api/3/issueLink/11") { [transport] _ in
            transport.on("/rest/api/3/issue/AB-1") { _ in Thread.sleep(forTimeInterval: 0.2); return (200, #"{"key":"AB-1","fields":{"summary":"요약"}}"#) }
            return (404, "{}")
        }
        let count = transport.requests("/rest/api/3/issue/AB-1").count
        let removal = Task { try await model.unlink(["11"], of: "AB-1", account: account) }
        #expect(await waitUntil { transport.requests("/rest/api/3/issue/AB-1").count > count })
        model.reloadIssue()
        try await removal.value
        #expect(model.links(of: "AB-1").isEmpty)
    }

    @Test func removingALineRemovesAllItsLinks() async throws {
        // Linked from both ends, which is one line.
        await open([Self.related("11", "AB-3"), Self.related("12", "AB-3", isInward: true), Self.related("13", "AB-4")])
        #expect(LinkRemover(model, link: "12", key: "AB-1").title == "AB-3 제목")
        for id in ["11", "12"] { transport.on("DELETE /rest/api/3/issueLink/\(id)", 204, "") }
        answer([Self.related("13", "AB-4")])
        #expect(await LinkRemover(model, link: "12", key: "AB-1").remove())
        #expect(["11", "12", "13"].map { transport.requests("DELETE /rest/api/3/issueLink/\($0)").count } == [1, 1, 0])
        #expect(model.links(of: "AB-1").flatMap(\.issues).map(\.key) == ["AB-4"])
    }

    /// Jira answers the same when someone else was faster and when it isn't allowed.
    @Test func aLinkThatIsGoneIsNoFailure() async throws {
        await open([Self.related("11", "AB-3")])
        transport.on("DELETE /rest/api/3/issueLink/11", 404, "{}")
        await #expect(throws: JiraError.link(localized("이 티켓의 연결을 바꿀 권한이 없습니다."))) { try await model.unlink(["11"], of: "AB-1", account: account) }
        answer([])
        try await model.unlink(["11"], of: "AB-1", account: account)
        #expect(model.links(of: "AB-1").isEmpty)
    }

    @Test func eachOfTheMissingLinksIsLookedAt() async throws {
        await open([Self.related("11", "AB-3"), Self.related("12", "AB-3", isInward: true)])
        transport.on("DELETE /rest/api/3/issueLink/11", 204, ""); transport.on("DELETE /rest/api/3/issueLink/12", 404, "{}")
        answer([Self.related("12", "AB-3", isInward: true)])
        let remover = LinkRemover(model, link: "11", key: "AB-1")
        #expect(await remover.remove() == false)
        #expect(remover.error == localized("이 티켓의 연결을 바꿀 권한이 없습니다."))
        // Asked again, it goes on with the one that is left.
        #expect(await remover.remove() == false)
        #expect(["11", "12"].map { transport.requests("DELETE /rest/api/3/issueLink/\($0)").count } == [1, 2])
        // Nobody knows when the issue can't be read.
        transport.on("/rest/api/3/issue/AB-1", 500, "{}")
        await #expect(throws: JiraError.unconfirmed) { try await model.unlink(["12"], of: "AB-1", account: account) }
    }

    @Test func aFailedRemovalIsToldInTheWindowOrAfterIt() async {
        await open([Self.related("11", "AB-3")])
        transport.on("DELETE /rest/api/3/issueLink/11", 403, "{}")
        let remover = LinkRemover(model, link: "11", key: "AB-1"), refused = localized("이 티켓의 연결을 바꿀 권한이 없습니다.")
        #expect(await remover.remove() == false)
        #expect(remover.error == refused && !remover.isRemoving && model.editError("AB-1") == nil)
        remover.isSeen = false
        #expect(await remover.remove() == false)
        #expect(model.editError("AB-1") == refused)
    }

    /// In Korean a relation a site made may have the name the app gives one of Jira's.
    @Test func typesOfTheSameNameStayApart() async throws {
        let own = #"{"id":"21","type":{"id":"7","name":"Own","inward":"\#(localized("관련된 일"))","outward":"\#(localized("관련된 일"))"},"outwardIssue":\#(Self.short("AB-3"))}"#
        await open([Self.related("11", "AB-3"), own])
        #expect(model.links(of: "AB-1").map(\.name) == [localized("관련된 일"), localized("관련된 일") + " (Own)"])
        #expect(LinkRemover(model, link: "21", key: "AB-1").relation == localized("관련된 일") + " (Own)")
        transport.on("DELETE /rest/api/3/issueLink/21", 204, "")
        try await model.unlink(["21"], of: "AB-1", account: account)
        #expect(transport.requests("DELETE /rest/api/3/issueLink/11").isEmpty)
        let types = [LinkType(id: "2", name: "Relates", inward: "relates to", outward: "relates to"), LinkType(id: "7", name: "Own", inward: localized("관련된 일"), outward: localized("관련된 일"))]
        #expect(Relation.all(of: types).map(\.type) == ["2", "7"] && Relation.all(of: types).map(\.name) == ["Relates", "Own"].map { "\(localized("관련된 일")) (\($0))" })
    }

    @Test func anotherAccountChangesNothing() async throws {
        await open([Self.related("11", "AB-3")])
        await #expect(throws: CancellationError.self) { try await model.unlink(["11"], of: "AB-1", account: "other") }
        #expect(transport.requests("DELETE /rest/api/3/issueLink/11").isEmpty)
    }

    @Test func theButtonsAreThereForThoseWhoMayLink() async {
        await open([Self.related("11", "AB-3")])
        #expect(html.contains("href=\"\(IssuePage.actionPrefix)link\"") && html.contains("href=\"\(IssuePage.actionPrefix)unlink/11\"") && html.contains("class=\"relation related\""))
        await open([Self.related("11", "AB-3")], canLink: false)
        #expect(!html.contains("class=\"adder\"") && !html.contains("class=\"drop\"") && html.contains("class=\"relation related\""))
        await open()
        #expect(html.contains("class=\"adder\"") && !html.contains("id=\"link-list\""))
        await open(canLink: false)
        #expect(!html.contains("class=\"adder\""))
        #expect(IssuePage.action(URL(string: IssuePage.actionPrefix + "link")!) == .link && IssuePage.action(URL(string: IssuePage.actionPrefix + "unlink/11")!) == .unlink("11"))
        #expect(IssuePage.action(URL(string: IssuePage.actionPrefix + "unlink/a")!) == nil)
    }

    private final class Loader: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    @Test func aNewLineIsToldAlsoPastTheEndOfTheList() async throws {
        func many(_ count: Int) -> [String] { (0..<count).map { Self.related("\($0 + 20)", "AB-\($0 + 20)") } }
        await open(many(7))
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 800, height: 600)), loader = Loader()
        view.navigationDelegate = loader
        await withCheckedContinuation { loader.done = $0; view.loadHTMLString(html, baseURL: site.url) }
        func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> String? { try await view.callAsyncJavaScript(script, arguments: arguments, contentWorld: .defaultClient) as? String }
        _ = try await run(IssuePage.fillScript, ["bodies": [""], "focus": NSNull()])
        let state = "return ['.fresh', 'ul.all', '#link-list li:not(.more-links)'].map((name) => document.querySelectorAll(name).length).join()"
        #expect(try await run(state) == "0,0,7")
        await open(many(8))
        _ = try await run(IssuePage.updateScript, ["html": html, "bodies": [""], "focus": NSNull(), "goes": false, "isLate": false])
        #expect(try await run(state) == "1,1,8")
        #expect(try await run("return document.querySelector('.fresh a').dataset.key") == "AB-27")
        // The heading with the plus shows without children above; its line has room beside the box.
        #expect(try await run("return getComputedStyle(document.querySelector('.list-name')).display + ',' + (document.querySelector('.drop').getBoundingClientRect().left >= document.querySelector('#link-list').getBoundingClientRect().right - 1) + ',' + (document.documentElement.scrollWidth <= innerWidth)") == "flex,true,true")
    }
}
