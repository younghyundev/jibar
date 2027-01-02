import JiraCore
import SwiftUI
import WebKit

/// Shows an issue page. The page itself can't run scripts, load remote content or navigate.
struct IssueWebView: NSViewRepresentable {
    let page: IssuePage.Page
    let focus: String?
    var reactors: [String: [Reactor]] = [:]
    /// A list that came after the page; empty when the page has them itself.
    var children = ""
    /// Of the issues below and those linked, by key.
    var assignees: [String: Assigned] = [:]
    /// Whom the page names, by account.
    var people: [String: Colleague] = [:]
    /// How much of the view's lower end the comment field stands over.
    let room: FieldRoom
    /// Goes up when the page should go to `focus` again.
    var visits = 0
    let client: JiraClient
    let zoom: Double
    /// Of the issue on the page.
    let key: String
    let titles: TitleDesk
    let openIssue: (IssueLink) -> Void
    let finder: PageFinder
    /// What the menu of a comment offers.
    let menu: (String) -> [IssuePage.Action]
    let act: (IssuePage.Action) -> Void
    /// What opens in a small window at the button that asks for it. It gets the way to close that.
    let window: (IssuePage.Action, @escaping () -> Void) -> AnyView?
    /// What the card of a link tells.
    let preview: (String) async -> IssuePreview?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        // Without Option, as in the rest of the window.
        configuration.preferences.tabFocusesLinks = true
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(context.coordinator, forURLScheme: IssuePage.imageScheme)
        configuration.setURLSchemeHandler(context.coordinator, forURLScheme: AvatarURL.scheme)
        // Only the app's own scripts can ask it.
        configuration.userContentController.addScriptMessageHandler(CardAnswer(of: context.coordinator), contentWorld: .defaultClient, name: IssuePage.cardHandler)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.underPageBackgroundColor = .textBackgroundColor
        context.coordinator.cover = PageCover(over: view) { [weak view, weak coordinator = context.coordinator] in
            coordinator?.recovery = PageRecovery()
            if let view { coordinator?.load(in: view) }
        }
        finder.view = view
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if view.pageZoom != zoom { view.pageZoom = zoom }
        room.changed = { [weak coordinator, weak view] in if let coordinator, let view { coordinator.makeRoom(in: view) } }
        coordinator.makeRoom(in: view)
        guard coordinator.shown != page else { return coordinator.showLate(in: view) }
        coordinator.shown = page
        coordinator.recovery = PageRecovery()
        coordinator.show(in: view)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) { coordinator.popover?.close(); coordinator.parent?.titles.isWriting(false) }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKURLSchemeHandler, NSPopoverDelegate {
        var parent: IssueWebView?
        var shown: IssuePage.Page?
        var recovery = PageRecovery()
        var cover: PageCover?
        /// The load that counts. Word of an earlier one is passed over.
        private var current: WKNavigation?
        /// Whose names the page has; nil until it is filled.
        private var shownReactors: [String: [Reactor]]?
        private var shownChildren: String?
        private var shownAssignees: [String: Assigned]?
        private var shownPeople: [String: Colleague]?
        private var shownVisits = 0
        /// Nil until the page is there.
        private var shownRoom: Double?
        /// The comment the page last went to.
        private var reached: String?
        private var images: [ObjectIdentifier: Task<Void, Never>] = [:]
        fileprivate var popover: NSPopover?
        /// What the last window was for, and when it closed.
        private var closed: (link: String, at: Date)?
        private var opened = ""

        /// A page that is there and filled becomes the new one in place, so that nothing flashes and what is read stays.
        func show(in webView: WKWebView) {
            guard let shown, let parent, shownReactors != nil else { return load(in: webView) }
            let page = current, goes = parent.focus != reached && has(parent.focus)
            let arguments: [String: Any] = ["html": shown.html, "bodies": shown.bodies, "focus": parent.focus ?? NSNull(), "goes": goes, "isLate": !parent.children.isEmpty]
            if goes { reached = parent.focus }
            if parent.children.isEmpty { shownChildren = "" }
            webView.callAsyncJavaScript(IssuePage.updateScript, arguments: arguments, in: nil, in: .defaultClient) { [weak self] result in
                guard let self, page === current else { return }
                if case .failure = result { return load(in: webView) }
                self.parent?.finder.pageChanged()
                showLate(in: webView)
            }
        }

        private func has(_ comment: String?) -> Bool { comment.map { shown?.has(comment: $0) == true } ?? false }

        func load(in webView: WKWebView) {
            guard let shown, let parent else { return }
            // Gone with the page.
            parent.titles.isWriting(false)
            shownReactors = nil; shownChildren = nil; shownAssignees = nil; shownPeople = nil; shownRoom = nil; shownVisits = parent.visits
            // In place of the note. A page that is there stays until the next one is.
            if cover?.isHidden == false { cover?.showProgress() }
            current = webView.loadHTMLString(shown.html, baseURL: parent.client.site.url)
        }

        /// WebKit leaves the view empty then, also when the system only wanted the memory back.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if recovery.triesAgain() { cover?.showProgress(); load(in: webView) } else { fail() }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { stopped(navigation, error) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { stopped(navigation, error) }

        private func stopped(_ navigation: WKNavigation?, _ error: any Error) {
            // The end of the process is told on its own, before or after this.
            if navigation === current, (error as? WKError)?.code != .webContentProcessTerminated { fail() }
        }

        private func fail() {
            current = nil
            cover?.showNote()
            parent?.finder.pageChanged()
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated else {
                return action.navigationType == .other && action.request.url == parent?.client.site.url ? .allow : .cancel
            }
            if let url = action.request.url {
                if case .menu(let id) = IssuePage.action(url) { showMenu(of: id, in: webView) } else if case .showAll(let list) = IssuePage.action(url) { webView.callAsyncJavaScript(IssuePage.showAllScript, arguments: ["id": list], in: nil, in: .defaultClient) } else if let action = IssuePage.action(url) {
                    switch action {
                    case .link, .unlink: showWindow(action, at: url.absoluteString, in: webView)
                    case .title:
                        webView.window?.makeFirstResponder(webView)
                        writeTitle(nil, in: webView)
                    default: parent?.act(action)
                    }
                } else if let person = parent?.client.site.account(url) { parent?.act(.person(person)) } else if let link = parent?.client.site.issueLink(url) { open(link, in: webView) } else { openInBrowser(url) }
            }
            return .cancel
        }

        private func writeTitle(_ draft: TitleDraft?, in view: WKWebView) {
            let draft: Any = draft.map { ["text": $0.text, "was": $0.was] } ?? NSNull()
            view.callAsyncJavaScript(IssuePage.titleScript, arguments: ["words": IssuePage.titleWords, "draft": draft], in: nil, in: .defaultClient)
        }

        /// The issue on the page is there already. A comment that isn't is looked for.
        private func open(_ link: IssueLink, in view: WKWebView) {
            guard let parent, link.key == parent.key else { parent?.openIssue(link); return }
            view.callAsyncJavaScript(IssuePage.ownScript, arguments: ["id": link.commentID ?? NSNull()], in: nil, in: .defaultClient) { [weak self] result in
                // Another issue may have been opened meanwhile.
                if (try? result.get() as? Bool) != true, let parent = self?.parent, parent.key == link.key { parent.openIssue(link) }
            }
        }

        /// At the link that asks for it. A click on that link while its window is open only closes it.
        private func showWindow(_ action: IssuePage.Action, at link: String, in view: WKWebView) {
            // The click may have closed it already.
            if let closed, closed.link == link, Date.now.timeIntervalSince(closed.at) < 0.4 { return }
            if let popover, popover.isShown {
                popover.close()
                if opened == link { return }
                // It may take a moment to go; the next one doesn't wait for that.
                self.popover = nil
            }
            let script = "const r = [...document.querySelectorAll('a')].find((node) => node.href === link)?.getBoundingClientRect(); return r ? [r.left, r.top, r.width, r.height] : null"
            view.callAsyncJavaScript(script, arguments: ["link": link], in: nil, in: .defaultClient) { [weak self, weak view] result in
                guard let self, let view, view.window != nil, popover == nil, let place = (try? result.get() as? [Double])?.map({ $0 * view.pageZoom }), place.count == 4 else { return }
                let popover = NSPopover()
                guard let content = parent?.window(action, { [weak popover] in popover?.close() }) else { return }
                let controller = NSHostingController(rootView: content)
                controller.sizingOptions = .preferredContentSize
                popover.contentViewController = controller; popover.behavior = .transient; popover.delegate = self; popover.animates = !Motion.isReduced
                self.popover = popover; opened = link
                popover.show(relativeTo: NSRect(x: place[0], y: place[1], width: place[2], height: place[3]), of: view, preferredEdge: .maxY)
                controller.view.window?.makeKey()
            }
        }

        func popoverDidClose(_ notification: Notification) {
            if notification.object as? NSPopover === popover { popover = nil; closed = (opened, .now) }
        }

        /// Under the button that was pressed, also when that was done with the keyboard.
        private func showMenu(of id: String, in view: WKWebView) {
            let menu = NSMenu(), page = shown
            for action in parent?.menu(id) ?? [] {
                let item = NSMenuItem(title: action.title, action: #selector(choose), keyEquivalent: "")
                item.target = self; item.representedObject = action
                if case .editOnWeb = action { item.toolTip = localized("앱에서 고치면 서식이 사라지는 댓글입니다") }
                if case .delete = action { menu.addItem(.separator()) }
                menu.addItem(item)
            }
            let script = "const r = document.getElementById('comment-' + id)?.querySelector('.more')?.getBoundingClientRect(); return r ? [r.left, r.bottom] : null"
            view.callAsyncJavaScript(script, arguments: ["id": id], in: nil, in: .defaultClient) { [weak self, weak view] result in
                guard let view, view.window != nil, self?.shown == page, !menu.items.isEmpty, let place = try? result.get() as? [Double], place.count == 2 else { return }
                menu.popUp(positioning: nil, at: NSPoint(x: place[0] * view.pageZoom, y: place[1] * view.pageZoom + 4), in: view)
            }
        }

        @objc private func choose(_ item: NSMenuItem) {
            if let action = item.representedObject as? IssuePage.Action { parent?.act(action) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let shown, let parent, navigation === current else { return }
            shownRoom = -1
            // First, so that the page goes to a comment where it can be seen.
            makeRoom(in: webView)
            let arguments: [String: Any] = ["bodies": shown.bodies, "focus": parent.focus ?? NSNull()]
            webView.callAsyncJavaScript(IssuePage.fillScript, arguments: arguments, in: nil, in: .defaultClient) { [weak self] result in
                guard let self, navigation === current else { return }
                if case .failure(let error) = result { return stopped(navigation, error) }
                cover?.hide()
                parent.finder.pageChanged()
                shownReactors = [:]; shownChildren = ""; shownAssignees = [:]
                if has(parent.focus) { reached = parent.focus }
                if let draft = parent.titles.draft() { writeTitle(draft, in: webView) }
                showLate(in: webView)
            }
        }

        /// The page can be read to its end above the comment field.
        func makeRoom(in webView: WKWebView) {
            guard let known = shownRoom, let parent, webView.pageZoom > 0 else { return }
            let room = parent.room.height / webView.pageZoom
            guard room != known else { return }
            shownRoom = room
            webView.callAsyncJavaScript(IssuePage.roomScript, arguments: ["room": room, "follows": known >= 0, "seconds": parent.room.seconds], in: nil, in: .defaultClient)
        }

        /// What came after the page, once that is filled.
        func showLate(in webView: WKWebView) {
            if let known = shownChildren, let children = parent?.children, known != children {
                shownChildren = children; shownAssignees = [:]
                webView.callAsyncJavaScript(IssuePage.childrenScript, arguments: ["html": children, "focus": parent?.focus ?? NSNull()], in: nil, in: .defaultClient) { [weak self] _ in self?.parent?.finder.pageChanged() }
            }
            if let known = shownAssignees, let assignees = parent?.assignees, known != assignees {
                shownAssignees = assignees
                webView.callAsyncJavaScript(IssuePage.assigneesScript, arguments: ["people": IssuePage.assignees(assignees)], in: nil, in: .defaultClient) { [weak self] _ in self?.parent?.finder.pageChanged() }
            }
            if shownReactors != nil, let people = parent?.people, shownPeople != people {
                shownPeople = people
                webView.callAsyncJavaScript(IssuePage.peopleScript, arguments: ["people": IssuePage.cards(of: people), "words": IssuePage.cardWords], in: nil, in: .defaultClient)
            }
            if shownReactors != nil, let parent, shownVisits != parent.visits {
                shownVisits = parent.visits
                webView.callAsyncJavaScript(IssuePage.visitScript, arguments: ["id": parent.focus ?? ""], in: nil, in: .defaultClient)
            }
            guard let known = shownReactors, let reactors = parent?.reactors, known != reactors else { return }
            shownReactors = reactors
            webView.callAsyncJavaScript(IssuePage.reactorsScript, arguments: ["lines": IssuePage.reactorLines(reactors)], in: nil, in: .defaultClient)
        }

        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            guard let client = parent?.client, let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
            let id = ObjectIdentifier(task)
            images[id] = Task {
                do {
                    let (data, type): (Data, String)
                    if url.scheme == AvatarURL.scheme {
                        guard let real = AvatarURL.real(url), let picture = await AvatarStore.shared.picture(real) else { throw URLError(.resourceUnavailable) }
                        (data, type) = (picture.data, picture.type)
                    } else {
                        (data, type) = try await client.image(url)
                    }
                    // WebKit throws if a stopped task is answered.
                    guard images.removeValue(forKey: id) != nil else { return }
                    task.didReceive(URLResponse(url: url, mimeType: type, expectedContentLength: data.count, textEncodingName: nil))
                    task.didReceive(data)
                    task.didFinish()
                } catch {
                    guard images.removeValue(forKey: id) != nil else { return }
                    task.didFailWithError(error)
                }
            }
        }

        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
            images.removeValue(forKey: ObjectIdentifier(task))?.cancel()
        }
    }
}

/// What becomes of the title that is written on the page.
struct TitleDesk {
    let isWriting: (Bool) -> Void
    /// One that was left before it was saved.
    let draft: () -> TitleDraft?
    let keep: (TitleDraft?) -> Void
    /// Puts a new title in place of the one that was there. False when it isn't saved.
    let save: (_ title: String, _ was: String) async -> Bool
}

/// Answers the page's cards. WebKit keeps this one, and with it nothing else.
private final class CardAnswer: NSObject, WKScriptMessageHandlerWithReply {
    private weak var coordinator: IssueWebView.Coordinator?
    init(of coordinator: IssueWebView.Coordinator) { self.coordinator = coordinator }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let parent = coordinator?.parent, let asked = message.body as? [String: String] else { return (NSNull(), nil) }
        if let isWriting = asked["writing"] {
            parent.titles.isWriting(!isWriting.isEmpty)
            return (true, nil)
        }
        if asked["done"] != nil { parent.titles.isWriting(false); parent.titles.keep(nil); return (true, nil) }
        if let text = asked["text"], let was = asked["was"] { parent.titles.keep(TitleDraft(text: text, was: was)); return (true, nil) }
        if let title = asked["title"], let was = asked["was"] { return (await parent.titles.save(title, was), nil) }
        guard asked.count == 1, let (kind, address) = asked.first,
              let link = URL(string: address).flatMap(parent.client.site.issueLink) else { return (NSNull(), nil) }
        switch kind {
        case "issue": return (await parent.preview(link.key)?.card(site: parent.client.site) ?? NSNull(), nil)
        case "copy": return (putOnPasteboard(parent.client.site.issueURL(link.key)), nil)
        default: return (NSNull(), nil)
        }
    }
}

private extension IssuePage.Action {
    /// In the menu.
    var title: String {
        switch self {
        case .reply: localized("답글")
        case .menu, .showAll: localized("더 보기")
        case .react: localized("웹에서 이모지 달기")
        case .edit: localized("수정")
        case .editOnWeb: localized("웹에서 수정")
        case .delete: localized("삭제…")
        case .showOnWeb: localized("브라우저에서 열기")
        case .person: localized("프로필 보기")
        case .title: localized("제목 바꾸기")
        case .link: localized("티켓 연결")
        case .unlink: localized("연결 해제")
        }
    }
}
