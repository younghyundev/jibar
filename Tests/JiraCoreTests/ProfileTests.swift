import Foundation
import Testing
import WebKit
@testable import JiraCore

@MainActor @Suite struct ProfileTests {
    private let transport = FakeTransport(), model = AppModel()
    private let search = "/rest/api/3/search/jql", bulk = "/rest/api/3/user/bulk"
    private let mention = #"{"type":"doc","content":[{"type":"paragraph","content":[{"type":"mention","attrs":{"id":"712020:c-3","text":"@최바다"}},{"type":"text","text":" 봐 주세요"}]}]}"#

    private func open(_ key: String = "AB-1") async {
        transport.on("/rest/api/3/issue/\(key)", #"{"key":"\#(key)","fields":{"summary":"요약","reporter":{"accountId":"p","displayName":"박가람","avatarUrls":{"48x48":"https://a.atl-paas.net/p/48"}},"description":\#(mention)}}"#)
        transport.on("/rest/api/3/issue/\(key)/comment", #"{"total":2,"comments":[{"id":"2","author":{"accountId":"p","displayName":"박가람"},"body":\#(mention)},{"id":"1","author":{"accountId":"l","displayName":"이하늘"},"body":{"type":"doc","content":[]}}]}"#)
        if model.client == nil { model.connect(client(transport)) }
        model.openIssue(IssueLink(key: key))
        #expect(await waitUntil { model.open?.isLoading == false })
    }

    private func jql(_ request: URLRequest) -> String? { URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "jql" }?.value }

    @Test func showsSomeoneUntilAnotherIssueIsOpened() async {
        transport.on(search, #"{"issues":[{"key":"AB-1","fields":{"summary":"이것"}},{"key":"AB-2","fields":{"summary":"다른 것"}}]}"#)
        await open()
        model.showProfile(of: "p")
        // What is known shows at once.
        #expect(model.profile?.person == Colleague(id: "p", name: "박가람", avatar: URL(string: "https://a.atl-paas.net/p/48")) && model.profile?.work == nil)
        #expect(await waitUntil { model.profile?.work != nil })
        #expect(model.profile?.others(than: "AB-1").map(\.key) == ["AB-2"])
        #expect(transport.requests(search).compactMap(jql).last == "assignee = \"p\" AND statusCategory != Done ORDER BY updated DESC")
        #expect(model.open?.issue?.roles(of: "p") == [localized("보고자")] && model.open?.issue?.roles(of: "l") == [])
        // The same issue read again keeps it.
        model.reloadIssue()
        #expect(await waitUntil { model.open?.isLoading == false } && model.profile != nil)
        await open("AB-2")
        #expect(model.profile == nil)
    }

    @Test func aLateAnswerDoesntShowUnderAnotherName() async {
        transport.on(search) { request in
            if request.url!.query()!.contains("%22p%22") { Thread.sleep(forTimeInterval: 0.15); return (200, #"{"issues":[{"key":"AB-8","fields":{}}]}"#) }
            return (200, #"{"issues":[{"key":"AB-9","fields":{}}]}"#)
        }
        await open()
        model.showProfile(of: "p"); model.showProfile(of: "l")
        #expect(await waitUntil { model.profile?.work != nil })
        try? await Task.sleep(for: .milliseconds(250))
        #expect(model.profile?.person.id == "l" && model.profile?.work?.map(\.key) == ["AB-9"])
        model.showProfile(of: "p"); model.closeAside()
        try? await Task.sleep(for: .milliseconds(250))
        #expect(model.profile == nil)
    }

    @Test func aFailureIsToldAndCanBeTriedAgain() async {
        transport.on(search, 500, "{}")
        await open()
        model.showProfile(of: "p")
        #expect(await waitUntil { model.profile?.error != nil })
        transport.on(search, #"{"issues":[]}"#)
        model.showProfile(of: "p")
        #expect(await waitUntil { model.profile?.work == [] } && model.profile?.error == nil)
        // Jira wants to be left alone: nothing more is asked.
        transport.on(search, 429, "{}")
        model.showProfile(of: "l")
        #expect(await waitUntil { model.profile?.error != nil })
        let count = transport.requests(search).count
        model.showProfile(of: "p")
        #expect(await waitUntil { model.profile?.error != nil } && transport.requests(search).count == count)
    }

    @Test func looksUpThoseOnlyMentioned() async {
        transport.on(bulk, #"{"values":[{"accountId":"712020:c-3","displayName":"최바다","avatarUrls":{"48x48":"https://a.atl-paas.net/c/48"}}]}"#)
        await open()
        #expect(await waitUntil { model.people["712020:c-3"]?.avatar != nil } && model.people["712020:c-3"]?.name == "최바다")
        // Once, and only for those who aren't known.
        #expect(transport.requests(bulk).map { $0.url!.query()! } == ["maxResults=50&accountId=712020:c-3"])
        model.reloadIssue()
        #expect(await waitUntil { model.open?.isLoading == false } && transport.requests(bulk).count == 1)
        #expect(model.open?.comments?.comments.map(\.excerpt) == [nil, "@최바다 봐 주세요"])
    }

    @Test func aPictureThatComesLaterIsShown() async {
        transport.on(search, #"{"issues":[]}"#)
        // The mention has the name. The picture is late, and nobody asks for it twice.
        transport.on(bulk) { [count = Counter()] _ in
            if count.next() > 1 { return (500, "{}") }
            Thread.sleep(forTimeInterval: 0.2)
            return (200, #"{"values":[{"accountId":"712020:c-3","displayName":"최바다","avatarUrls":{"48x48":"https://a.atl-paas.net/c/48"}}]}"#)
        }
        await open()
        model.showProfile(of: "712020:c-3")
        #expect(model.profile?.person == Colleague(id: "712020:c-3", name: "최바다"))
        #expect(await waitUntil { model.profile?.person.avatar != nil } && transport.requests(bulk).count == 1)
        // Only those the open issue names.
        await open("AB-7")
        #expect(model.people["712020:c-3"] != nil)
        transport.on("/rest/api/3/issue/AB-8", issueJSON); transport.on("/rest/api/3/issue/AB-8/comment", #"{"total":0,"comments":[]}"#)
        model.openIssue(IssueLink(key: "AB-8"))
        #expect(await waitUntil { model.open?.isLoading == false } && model.people.isEmpty)
    }

    @Test func aWaitForANameIsKept() async {
        transport.on(search, #"{"issues":[]}"#); transport.on(bulk, 429, "{}")
        await open()
        #expect(await waitUntil { transport.requests(bulk).count == 1 })
        try? await Task.sleep(for: .milliseconds(50))
        model.showProfile(of: "712020:c-3")
        _ = await waitUntil { model.profile?.error != nil }
        #expect(model.profile?.error != nil); #expect(transport.requests(bulk).count == 1); #expect(!transport.requests(search).compactMap(jql).contains { $0.contains("712020") }); #expect(model.profile?.person.id == "712020:c-3")
    }

    @Test func whoIsntThereIsAskedForOnce() async {
        transport.on(bulk, #"{"values":[]}"#)
        await open()
        #expect(await waitUntil { transport.requests(bulk).count == 1 })
        try? await Task.sleep(for: .milliseconds(50))
        model.reloadIssue()
        #expect(await waitUntil { model.open?.isLoading == false })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(transport.requests(bulk).count == 1)
    }

    @Test func asksForManyInParts() async throws {
        transport.on(bulk) { request in
            let ids = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!.filter { $0.name == "accountId" }.map { #"{"accountId":"\#($0.value!)","displayName":"이름"}"# }
            return ids.count > 50 ? (400, "{}") : (200, #"{"values":[\#(ids.joined(separator: ","))]}"#)
        }
        #expect(try await client(transport).colleagues((0..<120).map { "a\($0)" }).count == 120 && transport.requests(bulk).count == 3)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock(); private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
    }

    @Test func aCommentHasItsTextInOneLine() {
        #expect(HTML.line("<p>표가&nbsp;깨져요 &lt;b&gt;</p>\n<ul><li>하나</li><li>A &amp;amp; B</li></ul>") == "표가 깨져요 <b> 하나 A &amp; B")
        #expect(HTML.line("<p><img src=\"x\"></p>") == nil && HTML.line("") == nil)
    }

    @Test func nothingElseGetsIntoASearch() async throws {
        #expect(try await client(transport).work(of: "p\" OR assignee != \"").isEmpty && transport.requests(search).isEmpty)
        #expect(try await client(transport).colleagues(["a b", ""]).isEmpty && transport.requests(bulk).isEmpty)
        await open()
        model.showProfile(of: "p\" OR")
        #expect(model.profile == nil)
    }

    @Test func theMostUrgentComeFirst() {
        func hit(_ key: String, _ due: String?) -> Hit { Hit(key: key, summary: "", type: nil, status: "", statusCategory: nil, updated: nil, due: due) }
        let profile = Profile(person: Colleague(id: "p", name: ""), work: [hit("A", nil), hit("B", "2027-01-05"), hit("C", "2026-12-01"), hit("D", nil), hit("E", "2027-01-05"), hit("F", "2026-11-01")])
        #expect(profile.others(than: "F").map(\.key) == ["C", "B", "E", "A", "D"])
        #expect(Profile(person: profile.person).others(than: "").isEmpty)
    }

    @Test func goesToACommentAlsoTheSecondTime() async {
        await open()
        model.read("1"); model.read("1")
        #expect(model.open?.focus == "1" && model.visits == 2)
        model.read("99")
        #expect(model.open?.focus == "1" && model.visits == 2)
    }

    @Test func knowsJirasOwnLinksToPeople() {
        func account(_ text: String) -> String? { site.account(URL(string: text)!) }
        #expect(account("https://example.atlassian.net/secure/ViewProfile.jspa?accountId=712020%3Aab-1") == "712020:ab-1")
        #expect(account("https://other.atlassian.net/secure/ViewProfile.jspa?accountId=1") == nil && account("https://example.atlassian.net/secure/ViewProfile.jspa?accountId=a%22b") == nil)
        #expect(site.profileURL("712020:ab-1").absoluteString == "https://example.atlassian.net/jira/people/712020:ab-1")
        #expect(AvatarURL.large(URL(string: "https://a.atl-paas.net/x/48")!).absoluteString == "https://a.atl-paas.net/x/128")
        #expect(AvatarURL.large(URL(string: "https://secure.gravatar.com/avatar/x?d=48")!).absoluteString == "https://secure.gravatar.com/avatar/x?d=48")
    }

    // MARK: The page

    private final class Loader: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    @Test func aCardShowsWhoseNameItIs() async throws {
        // A text can have a panel for a tip.
        let mention = #"<p><a href="https://example.atlassian.net/secure/ViewProfile.jspa?accountId=c">@최바다</a> <a href="https://example.atlassian.net/browse/AB-2">AB-2</a> <i><a href="https://example.atlassian.net/jira/people/712020%3A0a1b2c3d-0000-4000-8000-00000000000d">@다른 이름</a></i> <s><a href="http://example.atlassian.net/jira/people/712020:0a1b2c3d-0000-4000-8000-00000000000d">@정노을</a></s> <u><a href="https://example.atlassian.net/jira/people/%73earch">사람</a></u></p>"#
        let comments = [Comment(id: "1", author: "박가람", created: nil, edited: false, body: .jira(mention), authorID: "p"), Comment(id: "2", author: "아무개", created: nil, edited: false, body: .jira("글"))]
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil, reporter: nil, updated: nil, description: RichText(html: "<div class=\"panel tip\">팁</div>", isBuilt: true))
        let page = IssuePage.page(issue: issue, comments: CommentPage(comments: comments, total: 2), focus: nil, site: site)
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 600, height: 600), configuration: configuration), loader = Loader()
        view.navigationDelegate = loader
        await withCheckedContinuation { loader.done = $0; view.loadHTMLString(page.html, baseURL: site.url) }
        func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> String? { try await view.callAsyncJavaScript(script, arguments: arguments, contentWorld: .defaultClient) as? String }
        _ = try await run(IssuePage.fillScript, ["bodies": page.bodies, "focus": NSNull()])
        let people = IssuePage.cards(of: ["p": Colleague(id: "p", name: "박가람"), "c": Colleague(id: "c", name: "최바다"), "712020:0a1b2c3d-0000-4000-8000-00000000000d": Colleague(id: "712020:0a1b2c3d-0000-4000-8000-00000000000d", name: "정노을"), "search": Colleague(id: "search", name: "아무개"), "x": Colleague(id: "x", name: "")])
        #expect(people.keys.sorted() == ["712020:0a1b2c3d-0000-4000-8000-00000000000d", "c", "p", "search"])
        for _ in 0..<2 { _ = try await run(IssuePage.peopleScript, ["people": people, "words": IssuePage.cardWords]) }
        func card(over selector: String) async throws -> String? {
            try await run("""
            document.querySelector(selector).dispatchEvent(new MouseEvent('mouseover', { bubbles: true, clientX: 60 }));
            await new Promise((done) => setTimeout(done, 400));
            const tips = document.querySelectorAll('#person-card'), box = tips[0].getBoundingClientRect();
            return [tips.length, tips[0].classList.contains('on') ? tips[0].lastChild.textContent : '-', box.left >= 0 && box.top >= 0 && box.right <= innerWidth && box.bottom <= innerHeight].join();
            """, ["selector": selector])
        }
        #expect(try await card(over: "a.face") == "1,박가람,true")
        #expect(try await card(over: "a.person") == "1,박가람,true")
        #expect(try await card(over: ".body a") == "1,최바다,true")
        #expect(try await card(over: ".body i a") == "1,정노을,true")
        // What a click wouldn't take there says where it leads instead.
        for (other, address) in [(".body s a", "712020:0a1b2c3d-0000-4000-8000-00000000000d"), (".body u a", "search")] { #expect(try await card(over: other) == "1,/jira/people/\(address),true") }
        #expect(try await card(over: ".body a + a")?.hasPrefix("1,-") == true)
        #expect(try await run("return getComputedStyle(document.querySelector('.panel.tip')).visibility") == "visible")
        // As round as those that lead nowhere.
        #expect(try await run("return [...document.querySelectorAll('.comment .avatar')].map((face) => face.offsetWidth + 'x' + face.offsetHeight).join()") == "28x28,28x28")
        // Without an account there is nobody to show.
        #expect(try await run("return String(document.querySelectorAll('a.face, a.person').length)") == "2")
        let link = try #require(try await run("return document.querySelector('a.person').getAttribute('href')"))
        #expect(IssuePage.action(URL(string: link)!) == .person("p"))
        // Who isn't known yet gets the card once they are, if the pointer is there still.
        _ = try await run(IssuePage.peopleScript, ["people": [String: String](), "words": IssuePage.cardWords]); _ = try await run("dispatchEvent(new Event('scroll')); return ''")
        #expect(try await card(over: "a.person")?.hasPrefix("1,-") == true)
        _ = try await run(IssuePage.peopleScript, ["people": people, "words": IssuePage.cardWords])
        #expect(try await run("return document.querySelector('#person-card.on')?.lastChild.textContent ?? '-'") == "박가람")
        // The focus of something on the page going elsewhere isn't the window's.
        #expect(try await run("const link = document.querySelector('.body a'); link.focus(); link.blur(); return String(document.getElementById('person-card').classList.contains('on'))") == "true")
        _ = try await run(IssuePage.peopleScript, ["people": people.filter { $0.key == "p" }, "words": IssuePage.cardWords]); _ = try await run("dispatchEvent(new Event('scroll')); return ''")
        #expect(try await card(over: ".body i a")?.hasPrefix("1,-") == true)
        _ = try await run(IssuePage.peopleScript, ["people": people, "words": IssuePage.cardWords])
        #expect(try await run("return document.querySelector('#person-card.on')?.lastChild.textContent ?? '-'") == "정노을")
        // Scrolling lets it go.
        _ = try await card(over: "a.person")
        #expect(try await run("dispatchEvent(new Event('scroll')); return String(document.getElementById('person-card').classList.contains('on'))") == "false")
    }

    /// Comments that come from Slack have a link to the person's page instead of a mention.
    @Test func aLinkToSomeonesPageIsAMention() throws {
        func document(_ text: String, _ address: String) -> [String: Any] {
            ["type": "doc", "content": [["type": "paragraph", "content": [["type": "text", "text": text, "marks": [["type": "link", "attrs": ["href": address]]]]]]]]
        }
        let page = "https://example.atlassian.net/jira/people/712020:0a1b2c3d-0000-4000-8000-00000000000d"
        for address in [page, page + "/", page + "?ref=x", "https://EXAMPLE.atlassian.net/jira/people/712020%3A0a1b2c3d-0000-4000-8000-00000000000d"] {
            let link = try #require(RichText.make(document: document("@최바다", address), rendered: nil, site: site).html.firstMatch(of: /<a class="mention" href="([^"]+)">@최바다<\/a>/), "\(address)")
            #expect(IssuePage.action(URL(string: String(link.1))!) == .person("712020:0a1b2c3d-0000-4000-8000-00000000000d"))
            // The words may be someone else's name.
            #expect(ADF.mentions(document("@최바다", address), site: site) == ["712020:0a1b2c3d-0000-4000-8000-00000000000d": ""])
        }
        // Under other words it leads there too.
        let other = RichText.make(document: document(page, page), rendered: nil, site: site).html
        #expect(other.contains("person/712020:0a1b2c3d-0000-4000-8000-00000000000d\">https://") && !other.contains("class=\"mention\""))
        for address in ["https://evil.com/jira/people/712020:0a1b2c3d-0000-4000-8000-00000000000d", "https://example.atlassian.net/jira/people", "https://example.atlassian.net/jira/people/a/b", "\(page)%22", "\(page)/settings", "https://example.atlassian.net/jira/people/123", "https://example.atlassian.net/jira/people/%73earch-for-people", "http://example.atlassian.net/jira/people/712020:0a1b2c3d-0000-4000-8000-00000000000d", "https://example.atlassian.net:8443/jira/people/712020:0a1b2c3d-0000-4000-8000-00000000000d", "https://example.atlassian.net/jira/people/search", "https://example.atlassian.net/jira/people/me"] {
            #expect(ADF.mentions(document("@x", address), site: site).isEmpty && !RichText.make(document: document("@x", address), rendered: nil, site: site).html.contains("mention"), "\(address)")
        }
        // Being named in a link isn't being mentioned in Jira.
        #expect(ADF.mentioned(document("@최바다", page)).isEmpty)
    }

    /// A link from Slack has no name to trust, so the name comes later.
    @Test func aNameThatComesLaterIsWaitedFor() async {
        let id = "712020:0a1b2c3d-0000-4000-8000-00000000000d", link = #"{"type":"doc","content":[{"type":"paragraph","content":[{"type":"text","text":"@다른 이름","marks":[{"type":"link","attrs":{"href":"https://example.atlassian.net/jira/people/\#(id)"}}]}]}]}"#
        transport.on(search, #"{"issues":[]}"#)
        transport.on(bulk) { _ in Thread.sleep(forTimeInterval: 0.2); return (200, #"{"values":[{"accountId":"\#(id)","displayName":"정노을"}]}"#) }
        transport.on("/rest/api/3/issue/AB-9", issueJSON); transport.on("/rest/api/3/issue/AB-9/comment", #"{"total":1,"comments":[{"id":"1","author":{"accountId":"l","displayName":"이하늘"},"body":\#(link)}]}"#)
        model.connect(client(transport)); model.openIssue(IssueLink(key: "AB-9"))
        #expect(await waitUntil { model.open?.isLoading == false })
        model.showProfile(of: id)
        #expect(model.profile?.person.name == "" && model.profile?.isNaming == true)
        #expect(await waitUntil { model.profile?.isNaming == false } && model.profile?.person.name == "정노을")
        #expect(transport.requests(bulk).count == 1)
        // Who isn't there is told at once the next time.
        transport.on(bulk, #"{"values":[]}"#); model.showProfile(of: "712020:e")
        #expect(model.profile?.isNaming == true); #expect(await waitUntil { model.profile?.isNaming == false } && model.profile?.person.name == "")
        model.showProfile(of: "712020:e")
        #expect(model.profile?.isNaming == false)
    }

    @Test func aMentionLeadsToThePerson() throws {
        func html(_ attrs: String) -> String { RichText.make(document: try! JSONSerialization.jsonObject(with: Data(#"{"type":"doc","content":[{"type":"paragraph","content":[{"type":"mention","attrs":\#(attrs)}]}]}"#.utf8)), rendered: nil, site: site).html }
        let link = try #require(html(#"{"id":"712020:c-3","text":"@최바다"}"#).firstMatch(of: /<a class="mention" href="([^"]+)">@최바다<\/a>/))
        #expect(IssuePage.action(URL(string: String(link.1))!) == .person("712020:c-3"))
        #expect(html(#"{"id":"a\"b","text":"@x"}"#).contains("<span class=\"mention\">@x</span>") && html(#"{"text":"@x"}"#).contains("<span class=\"mention\">"))
    }
}
