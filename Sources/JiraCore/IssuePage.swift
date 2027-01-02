import CryptoKit
import Foundation

/// The HTML page that shows an issue's description and comments. Colleagues write the bodies. Those that
/// `DocumentWriter` built are part of the page; Jira's own HTML isn't: the app parses each on its own and
/// puts what `fillScript` lets through into its place. One body can't swallow, cover or imitate another. The page runs no scripts
/// and loads nothing but this site's images, which the app fetches with the token.
public enum IssuePage {
    public static let imageScheme = "jira-image"
    /// Has a secret in it, so a link in a colleague's text can't ask for anything, such as deleting a comment.
    static let actionPrefix = "jira-app:\(UUID().uuidString.lowercased())/"

    private static let personPrefix = "person/"
    /// Where a name leads. Nil when nobody can be behind it.
    static func link(to account: String?) -> String? { account.flatMap { Colleague.isAccount($0) ? HTML.escape(actionPrefix + personPrefix + $0) : nil } }

    /// What the page's own links and the menu of a comment ask for.
    public enum Action: Equatable, Sendable { case reply(String), menu(String), react(String), edit(String), editOnWeb(String), delete(String), showOnWeb, showAll(String), person(String), title, link, unlink(String) }

    /// What the menu of a comment offers. Only one's own can be changed. A change already begun in the app goes on there.
    public static func menu(for comment: Comment, me: String?, hasChange: Bool = false) -> [Action] {
        guard let me, comment.authorID == me else { return [.react(comment.id)] }
        return [comment.draft != nil || hasChange ? .edit(comment.id) : .editOnWeb(comment.id), .react(comment.id), .delete(comment.id)]
    }

    public static func action(_ url: URL) -> Action? {
        guard url.absoluteString.hasPrefix(actionPrefix) else { return nil }
        let request = url.absoluteString.dropFirst(actionPrefix.count)
        if request == "issue" { return .showOnWeb }
        if request == "link" { return .link }
        if request == "title" { return .title }
        if ["child-list", "link-list"].contains(request) { return .showAll(String(request)) }
        if request.hasPrefix(personPrefix) { return Colleague.isAccount(String(request.dropFirst(personPrefix.count))) ? .person(String(request.dropFirst(personPrefix.count))) : nil }
        guard let match = request.wholeMatch(of: /([a-z]+)\/([0-9]+)/) else { return nil }
        let id = String(match.output.2)
        return switch match.output.1 {
        case "reply": .reply(id)
        case "menu": .menu(id)
        case "unlink": .unlink(id)
        default: nil
        }
    }

    public struct Page: Equatable, Sendable {
        public let html: String
        /// Jira's own HTML, for `fillScript`, in the order of the page's `.raw` elements.
        public let bodies: [String]

        public func has(comment id: String) -> Bool { html.contains("id=\"comment-\(HTML.escape(id))\"") }
    }

    /// `children` are those known by now; later ones go in with `childrenScript`.
    public static func page(issue: Issue, children: [Hit] = [], comments: CommentPage, focus: String?, me: String? = nil, site: Site, now: Date = .now) -> Page {
        let threads = CommentThread.threads(comments.comments)
        // In the order they have on the page.
        let shown = threads.flatMap { ($0.first.map { [$0] } ?? []) + $0.replies }
        let bodies = ([issue.description] + shown.map(\.body)).filter { !$0.isBuilt }.map { prepare($0.html, site: site) }
        func body(_ text: RichText) -> String { "<div class=\"body\(text.isBuilt ? "" : " raw")\">\(text.isBuilt ? text.html : "")</div>" }
        let description = issue.description.html.isEmpty ? "<p class=\"empty\">\(localized("설명이 없습니다."))</p>" : ""
        let older = comments.olderCount > 0
            ? "<a href=\"\(actionPrefix)issue\">\(localized("이전 댓글 \(comments.olderCount)개 웹에서 보기"))</a>" : ""
        func name(_ comment: Comment) -> String {
            let name = HTML.escape(comment.author)
            return link(to: comment.authorID).map { "<a class=\"person\" href=\"\($0)\" aria-label=\"\(HTML.escape(localized("\(comment.author) 프로필 보기")))\">\(name)</a>" } ?? name
        }
        // The name beside it is the same link, so the keyboard and VoiceOver pass over this one.
        func avatar(_ comment: Comment) -> String {
            link(to: comment.authorID).map { "<a class=\"face\" href=\"\($0)\" tabindex=\"-1\" aria-hidden=\"true\">\(face(comment))</a>" } ?? face(comment)
        }
        func face(_ comment: Comment) -> String {
            if let source = comment.avatar.flatMap(AvatarURL.onPage) { return "<img class=\"avatar\" alt=\"\" src=\"\(HTML.escape(source))\">" }
            return "<span class=\"avatar\" aria-hidden=\"true\">\(HTML.escape(String(comment.author.prefix(1))))</span>"
        }
        // Threads stand under the day they began on; a reply of another day says its own.
        var day: Date?
        func time(_ comment: Comment) -> String {
            guard let date = comment.created else { return "" }
            let shown = day.map { Calendar.current.isDate($0, inSameDayAs: date) } == true ? format(date, .init(date: .omitted, time: .shortened)) : dayWord(date, now).map { "\($0) \(format(date, .init(date: .omitted, time: .shortened)))" } ?? format(date, dayStyle(date, now).hour().minute())
            return "<time title=\"\(HTML.escape(format(date, .init(date: .long, time: .shortened))))\">\(HTML.escape(shown))\(comment.edited ? " · " + localized("수정됨") : "")</time>"
        }
        func article(_ comment: Comment) -> String {
            let more = HTML.escape(localized("더 보기"))
            let slack = comment.body.slack
            let app = slack.app.map { $0.isEmpty ? localized("앱") : $0 }.map { "<span class=\"via\" title=\"\(HTML.escape(slack.app == "" ? localized("앱으로 보냄") : localized("\($0) 앱으로 보냄")))\">\(HTML.escape($0))</span>" } ?? ""
            let files = slack.files.map { "<a class=\"sent-file\" href=\"\(HTML.escape($0.address))\">\(clipIcon)<span>\(HTML.escape($0.name))</span><small>\(HTML.escape(localized("Slack에서 열기")))</small></a>" }.joined()
            let id = HTML.escape(comment.id), isMine = me != nil && comment.authorID == me
            let acts = "<span class=\"acts\"><a href=\"\(actionPrefix)reply/\(id)\">\(replyIcon)\(localized("답글"))</a><a class=\"more\" href=\"\(actionPrefix)menu/\(id)\" title=\"\(more)\" aria-label=\"\(more)\">\(moreIcon)</a></span>"
            let when = comment.origin.map { "<span class=\"when\">\(time(comment))<a class=\"origin\" href=\"\(HTML.escape($0.absoluteString))\" title=\"\(HTML.escape(localized("Slack에서 열기")))\">Slack</a>\(acts)</span>" } ?? time(comment) + acts
            return """
            <article id="comment-\(id)" class="comment\(comment.id == focus ? " focus" : "")\(isMine ? " mine" : "")">\(avatar(comment))<div class="main">
            <header><b>\(name(comment))</b>\(app)\(when)</header>
            \(comment.body.html.isEmpty && !files.isEmpty ? "" : body(comment.body))\(files)
            </div></article>
            """
        }
        let list = threads.map { thread in
            var divider = ""
            if let date = (thread.first ?? thread.replies.first)?.created, day.map({ !Calendar.current.isDate($0, inSameDayAs: date) }) ?? true {
                day = date
                divider = "<h3 class=\"day\">\(HTML.escape([dayWord(date, now), format(date, dayStyle(date, now).weekday(.wide))].compactMap(\.self).joined(separator: " · ")))</h3>"
            }
            let replies = thread.replies.isEmpty ? "" : "<div class=\"replies\">\(thread.replies.map(article).joined())</div>"
            return "\(divider)<div class=\"thread\">\(thread.first.map(article) ?? "<p class=\"empty\">\(localized("이전 댓글에 달린 답글"))</p>")\(replies)</div>"
        }.joined()
        let html = """
        <!doctype html><html lang="\(AppLanguage.running.rawValue)"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src \(imageScheme): \(AvatarURL.scheme): data:; style-src '\(cssHash)'; style-src-attr 'unsafe-inline'">
        <style>\(css)</style></head><body>
        <section class="description" data-key="\(HTML.escape(issue.key))">\(above(issue.details.parent, site: site))\(title(of: issue))<div id="children">\(childList(children, site: site))</div>\(links(issue.details.links, canLink: issue.details.canLink, site: site))\(description)\(body(issue.description))<a class="edit" href="\(actionPrefix)issue">\(editIcon)\(localized("웹에서 본문 수정"))</a></section>
        <div class="part"><h2>\(localized("댓글")) <span>\(comments.total)</span></h2>\(older)</div>\(list.isEmpty ? "<p class=\"empty alone\">\(localized("아직 댓글이 없습니다."))</p>" : list)
        </body></html>
        """
        return Page(html: html, bodies: bodies)
    }

    /// With the right to change it, a button for that.
    private static func title(of issue: Issue) -> String {
        let text = HTML.escape(issue.summary), change = HTML.escape(localized("제목 바꾸기"))
        guard issue.details.editable.contains(.title) else { return "<h1 class=\"title\">\(text)</h1>" }
        return "<h1 class=\"title\"><span class=\"words\">\(text)</span><a class=\"pen\" href=\"\(actionPrefix)title\" title=\"\(change)\" aria-label=\"\(change)\">\(editIcon)</a></h1>"
    }

    private static let lineLimit = 5

    /// The issue this one belongs to, over the title, which hangs from it.
    private static func above(_ parent: Hit?, site: Site) -> String {
        guard let parent else { return "" }
        let title = parent.summary.isEmpty ? parent.key : parent.summary, key = parent.summary.isEmpty ? "" : "<small>\(HTML.escape(parent.key))</small>"
        let label = [localized("상위 항목 \(parent.key) \(parent.summary)"), parent.status].filter { !$0.isEmpty }.joined(separator: ", ")
        return """
        <a class="above" href="\(HTML.escape(site.issueURL(parent.key).absoluteString))" title="\(HTML.escape("\(parent.key) \(parent.summary)"))" aria-label="\(HTML.escape(label))"><b>\(HTML.escape(title))</b>\(key)\(status(of: parent))</a>
        """
    }

    static func color(of category: String?) -> String { switch category { case "done": "green"; case "indeterminate": "blue"; default: "neutral" } }

    private static func status(of issue: Hit) -> String {
        issue.status.isEmpty ? "" : "<span class=\"status \(color(of: issue.statusCategory))\">\(HTML.escape(issue.status))</span>"
    }

    /// The issues below this one with how many are done, for the page's `#children`. `isCut` when more may be there; then nobody knows how many are done.
    public static func childList(_ issues: [Hit], isCut: Bool = false, site: Site) -> String {
        guard !issues.isEmpty else { return "" }
        let name = localized("하위 항목"), done = issues.count { $0.statusCategory == "done" }
        let share = isCut ? "" : """
        <span>\(HTML.escape(localized("\(done)/\(issues.count) 완료")))</span><i class="share" aria-hidden="true"><i style="width:\(100 * done / issues.count)%"></i></i>
        """
        let note = isCut ? "<li class=\"cut\">\(HTML.escape(localized("먼저 만든 \(issues.count)개만 보여 줍니다.")))</li>" : ""
        return "<h2 class=\"list-name\">\(HTML.escape(name)) \(share)</h2>" + list(issues.openFirst.map { ("", nil, $0, nil) }, id: "child-list", classes: "linked plain", name: name, note: note, site: site)
    }

    /// The issues linked to this one, under their relations. With the right to, a button for more, and one on each line to remove it.
    private static func links(_ groups: [LinkGroup], canLink: Bool, site: Site) -> String {
        let lines = groups.flatMap { group in group.issues.openFirst.enumerated().map { (group.name, $0.offset == 0 ? group.sign : nil, $0.element, canLink ? group.links[$0.element.key]?.first : nil) } }
        guard canLink || !lines.isEmpty else { return "" }
        let name = localized("연결된 티켓"), add = HTML.escape(localized("티켓 연결"))
        let button = canLink ? "<a class=\"adder\" href=\"\(actionPrefix)link\" title=\"\(add)\" aria-label=\"\(add)\">\(plusIcon)</a>" : ""
        let heading = "<h2 class=\"list-name\">\(HTML.escape(name))\(lines.isEmpty ? "" : " <span>\(lines.count)</span>")\(button)</h2>"
        return lines.isEmpty ? heading : heading + list(lines, id: "link-list", classes: "linked", name: name, site: site)
    }

    /// A line for each issue. Those past the limit wait for `showAllScript`.
    private static func list(_ lines: [(relation: String, first: LinkSign?, issue: Hit, link: String?)], id: String, classes: String, name: String, note: String = "", site: Site) -> String {
        // A line that says one more is there takes the room of that one.
        let limit = lines.count == lineLimit + 1 ? lines.count : lineLimit
        let items = lines.enumerated().map { place, line in
            let (relation, first, issue, link) = line, title = issue.summary.isEmpty ? issue.key : issue.summary
            let classes = [first == nil ? nil : "first", issue.statusCategory == "done" ? "over" : nil, place >= limit ? "rest" : nil].compactMap(\.self).joined(separator: " ")
            let label = [relation, issue.summary, issue.key, issue.status].filter { !$0.isEmpty }.joined(separator: ", ")
            let drop = HTML.escape(localized("\(issue.key) 연결 해제")), named = HTML.escape(relation)
            let button = link.map { "<a class=\"drop\" href=\"\(actionPrefix)unlink/\(HTML.escape($0))\" title=\"\(drop)\" aria-label=\"\(named), \(drop)\">\(crossIcon)</a>" } ?? ""
            return """
            <li class="\(classes)"><a href="\(HTML.escape(site.issueURL(issue.key).absoluteString))" data-key="\(HTML.escape(issue.key))" title="\(HTML.escape("\(issue.key) \(issue.summary)"))" aria-label="\(HTML.escape(label))">\
            <span class="relation \(first?.rawValue ?? "")">\(first.map { sign($0) + HTML.escape(relation) } ?? "")</span><span class="name">\(HTML.escape(title))</span><span class="key">\(issue.summary.isEmpty ? "" : HTML.escape(issue.key))</span><span class="who"></span>\
            \(issue.status.isEmpty ? "<span class=\"unknown\"></span>" : status(of: issue))</a>\(button)</li>
            """
        }.joined()
        let more = lines.count > limit ? "<li class=\"more-links\"><a href=\"\(actionPrefix)\(id)\">\(localized("\(lines.count - limit)개 더 보기"))</a></li>" : ""
        return "<ul id=\"\(id)\" class=\"\(classes)\" role=\"list\" aria-label=\"\(HTML.escape(name))\">\(items)\(more)\(note)</ul>"
    }

    /// Not with "동작 줄이기" in the system's settings.
    private static let moves = """
    const moves = !matchMedia('(prefers-reduced-motion: reduce)').matches, curve = 'cubic-bezier(0.22, 1, 0.36, 1)';
    const unfold = (node, from, to, duration) => node.animate({ height: [from + 'px', to + 'px'], overflow: ['clip', 'clip'] }, { duration, easing: curve });
    """

    /// The two lists of issues are apart, but their last columns stand below each other: as wide as the widest in either. Measured apart from the columns, as a narrow page leaves out the keys, and it may get wider.
    private static let align = """
    const align = () => {
      const root = document.documentElement;
      root.toggleAttribute('data-measured', true);
      const widths = ['status', 'key'].map((name) => [name, [...document.querySelectorAll('.linked .' + name)].map((node) => Math.ceil(node.getBoundingClientRect().width))]);
      root.removeAttribute('data-measured');
      for (const [name, all] of widths) if (all.length) root.style.setProperty('--' + name, Math.max(...all) + 'px');
    };
    """

    /// Run by the app when all of the list `id` is asked for. The keyboard goes on at the first that was hidden.
    public static let showAllScript = """
    \(moves)
    \(align)
    const list = document.getElementById(id), before = list?.offsetHeight;
    list?.classList.add('all'); list?.querySelector('.rest a')?.focus({ preventScroll: true });
    align();
    if (list && moves) {
      unfold(list, before, list.offsetHeight, 280);
      for (const line of list.querySelectorAll('.rest')) line.animate({ opacity: [0, 1] }, { duration: 200, easing: 'ease-out' });
    }
    """

    /// Run by the app with a `childList` that came after the page, and with `focus` (a comment ID or null). What is read stays where it is, first of all the comment the page was opened for, and a list shown whole stays whole.
    public static let childrenScript = """
    \(moves)
    \(align)
    const place = document.getElementById('children');
    if (!place) return;
    const isNew = !place.childElementCount;
    const comment = focus && document.getElementById('comment-' + focus), isWhole = !!place.querySelector('.all');
    const lines = () => [...place.querySelectorAll('li > a')], top = (node) => node.getBoundingClientRect().top;
    const isSeen = (node) => node.getBoundingClientRect().bottom > 0, held = place.contains(document.activeElement) && document.activeElement.href;
    // A line of the list is another one afterwards, known by its address.
    const seen = comment && isSeen(comment) && top(comment) < innerHeight ? comment : scrollY > 0 && [...lines(), ...document.querySelectorAll('#link-list li, .description > .body > *, .description > .body .in > *, .comment')].find(isSeen);
    const before = seen && top(seen), address = seen && place.contains(seen) && seen.href;
    place.innerHTML = html;
    if (isWhole) place.querySelector('ul')?.classList.add('all');
    align();
    const after = address ? lines().find((line) => line.href === address) : seen;
    if (after) scrollBy(0, top(after) - before);
    if (held) lines().find((line) => line.href === held)?.focus({ preventScroll: true });
    globalThis.cardsMoved?.();
    // Only where nothing is read yet that this would push along.
    const next = place.nextElementSibling;
    if (moves && isNew && !seen && scrollY === 0 && next && place.childElementCount) {
      const end = top(next) - top(place);
      // What stays between the two while the margin of the list is cut off.
      place.style.cssText = 'height: 0; overflow: clip';
      const gap = top(next) - top(place);
      place.removeAttribute('style');
      unfold(place, 0, end - gap, 350);
      place.animate({ opacity: [0, 1] }, { duration: 300, easing: 'ease-out' });
    }
    """

    /// As a literal of the script.
    private static let noDescription = String(decoding: (try? JSONEncoder().encode(localized("설명이 없습니다."))) ?? Data("''".utf8), as: UTF8.self)

    /// Puts Jira's own HTML into its places, only with what is allowed there.
    private static let filling = """
    const allowed = new Set(['A','ABBR','B','BDI','BIG','BLOCKQUOTE','BR','CAPTION','CITE','CODE','COL','COLGROUP','DD','DEL','DIV','DL','DT','EM',
      'FIGCAPTION','FIGURE','H1','H2','H3','H4','H5','H6','HR','I','IMG','INS','KBD','LI','OL','P','PRE','Q','S','SAMP','SMALL','SPAN','STRIKE',
      'STRONG','SUB','SUP','TABLE','TBODY','TD','TFOOT','TH','THEAD','TR','TT','U','UL','VAR']);
    const dropped = new Set(['SCRIPT','STYLE','TEMPLATE','IFRAME','OBJECT','EMBED','SVG','MATH','TITLE','HEAD','NOSCRIPT','TEXTAREA','SELECT']);
    const attributes = new Set(['href','src','alt','title','colspan','rowspan','start']);
    const clean = (parent) => {
      for (const node of [...parent.childNodes]) {
        if (node.nodeType === 3) continue;
        if (node.nodeType !== 1 || dropped.has(node.nodeName.toUpperCase())) { node.remove(); continue; }
        clean(node);
        if (!allowed.has(node.nodeName)) { node.replaceWith(...node.childNodes); continue; }
        const isIcon = node.nodeName === 'IMG' && node.classList.contains('icon');
        for (const { name } of [...node.attributes]) if (!attributes.has(name)) node.removeAttribute(name);
        if (isIcon) node.className = 'icon';
      }
    };
    const put = (place, html) => {
      const parsed = new DOMParser().parseFromString('<!doctype html><body>' + html, 'text/html').body;
      clean(parsed);
      place.replaceChildren(...parsed.childNodes);
    };
    // What the description and each comment are made of, for `updateScript` to see which have changed. Tells the HTML of each place.
    const stamp = (root, bodies) => {
      const htmlOf = new Map([...root.querySelectorAll('.raw')].map((place, index) => [place, bodies[index] ?? '']));
      for (const node of root.querySelectorAll('.description, .comment')) node.source = node.outerHTML + (htmlOf.get(node.querySelector('.raw')) ?? '');
      return htmlOf;
    };
    // The sections of a description and what the styles need to know of it.
    const dress = (section) => {
      const description = section.querySelector(':scope > .raw');
      if (!description) return;
      const isBlank = (node) => node.nodeType === 3 ? !node.data.trim() : ['BR', 'HR'].includes(node.nodeName) || node.nodeName === 'P' && !node.textContent.trim() && !node.querySelector('img');
      const highest = [...description.children].map((node) => node.nodeName).filter((name) => /^H[1-6]$/.test(name)).sort()[0];
      const parts = [[null, []]];
      for (const node of [...description.childNodes]) node.nodeName === highest ? parts.push([node, []]) : parts.at(-1)[1].push(node);
      description.replaceChildren(...parts.flatMap(([title, inner]) => {
        while (inner.length && isBlank(inner[0])) inner.shift();
        while (inner.length && isBlank(inner.at(-1))) inner.pop();
        if (!title && !inner.length) return [];
        const section = document.createElement('div'), box = document.createElement('div');
        section.className = 'sec'; box.className = 'in'; box.append(...inner);
        if (title && highest !== 'H2') title.setAttribute('aria-level', '2');
        section.append(...(title ? [title] : []), ...(inner.length ? [box] : []));
        return [section];
      }));
      // Bare text counts as a neighbour for the styles only inside an element.
      for (const node of description.querySelectorAll('.in')) for (const text of [...node.childNodes]) if (text.nodeType === 3 && !isBlank(text)) {
        const span = document.createElement('span');
        text.before(span); span.append(text);
      }
      const solid = (node) => [...node.childNodes].filter((child) => !isBlank(child));
      const isLink = (node) => {
        const [first, ...rest] = solid(node);
        if (!first || first.nodeType === 3) return false;
        // A linked issue has its status beside the link.
        return first.nodeName === 'A' ? rest.every((other) => node.nodeName === 'SPAN' && other.nodeName === 'SPAN') : !rest.length && isLink(first);
      };
      for (const list of description.querySelectorAll('.in > ul')) if ([...list.children].every(isLink)) { list.className = 'links'; list.setAttribute('role', 'list'); }
      for (const table of description.querySelectorAll('.in table')) {
        const around = table.parentElement, isAlone = around.nodeName === 'DIV' && !around.className && solid(around).length === 1;
        const place = isAlone ? around : document.createElement('div');
        if (!isAlone) { table.before(place); place.append(table); }
        place.className = 'table';
      }
      if (!description.childElementCount && !section.querySelector(':scope > .empty')) {
        const note = document.createElement('p');
        note.className = 'empty'; note.textContent = \(noDescription); description.append(note);
      }
    };
    """

    /// Run by the app with `bodies` and `focus` (a comment ID or null) once the page has loaded.
    public static let fillScript = """
    \(align)
    align();
    \(filling)
    for (const [place, html] of stamp(document, bodies)) put(place, html);
    const section = document.querySelector('.description');
    if (section) dress(section);
    if (focus) document.getElementById('comment-' + focus)?.scrollIntoView({ block: 'center' });
    """

    /// Run by the app on a filled page to make it the page `html` with `bodies`, a later one of the same issue. Only what has changed is replaced, and what is read stays where it is.
    /// The page goes to the comment `focus` when that is new, or when `goes`. With `isLate` the issues below come apart, by `childrenScript`; those there stay until then.
    /// A comment of one's own flies up from the field below the page, where it was written. Those of others rise into their place.
    public static let updateScript = """
    \(covering)
    \(lighting)
    \(moves)
    \(align)
    \(filling)
    const next = new DOMParser().parseFromString(html, 'text/html').body, htmlOf = stamp(next, bodies);
    const top = (node) => node.getBoundingClientRect().top, comments = () => [...document.querySelectorAll('.comment')];
    const parts = () => [...document.querySelectorAll('.description, .part, .day, .comment')], nameOf = (node) => node.id || (node.matches('.day') ? node.textContent : node.classList[0]);
    const section = document.querySelector('.description'), later = next.querySelector('.description');
    if (!section || !later) throw new Error('not filled');
    const before = new Map(parts().map((node) => [nameOf(node), top(node)])), known = new Set(comments().map((node) => node.id));
    const isAtEnd = document.documentElement.scrollHeight - innerHeight - scrollY < 40, held = section.contains(document.activeElement) && document.activeElement.href;
    // The first of those that will still be there is what the page keeps to.
    // The parts of the description, by what they say and how often that was said before.
    const blocks = (root) => {
      const times = new Map();
      return new Map([...root.querySelectorAll('.linked a[data-key], .body .in > *, .body .sec > :is(h1, h2, h3, h4, h5, h6)')].map((node) => {
        const text = node.dataset.key ? node.closest('ul').id + node.dataset.key : node.textContent, time = (times.get(text) ?? 0) + 1;
        times.set(text, time);
        return [text + ' ' + time, node];
      }));
    };
    const read = scrollY > 0 ? [...blocks(section)].filter(([, node]) => node.getBoundingClientRect().bottom > 0).map(([name, node]) => [name, top(node)]) : [];
    const seen = section.getBoundingClientRect().bottom > 0 ? [] : comments().filter((node) => node.getBoundingClientRect().bottom > 0).map((node) => node.id);
    if (later.source === section.source) {
      // Those that came later may be gone since.
      if (!isLate && !later.querySelector('#children')?.childElementCount) section.querySelector('#children')?.replaceChildren();
      later.remove();
    } else {
      // The names, which came later too. One issue may stand in several lines.
      const lines = new Map([...section.querySelectorAll('.linked a[data-key]')].map((line) => [line.dataset.key, line.querySelector('.who')]));
      const place = later.querySelector('#children'), there = section.querySelector('#children');
      if (isLate && place && there) place.replaceChildren(...there.childNodes);
      for (const line of later.querySelectorAll('.linked a[data-key]')) {
        const who = line.querySelector('.who'), old = lines.get(line.dataset.key);
        if (!old?.childElementCount || who.childElementCount) continue;
        line.dataset.label = line.getAttribute('aria-label'); line.setAttribute('aria-label', line.dataset.label + ', ' + old.dataset.label);
        who.replaceWith(old.cloneNode(true));
      }
      // A link that is new is told, also where the list ends before it.
      const linked = new Set([...section.querySelectorAll('.drop')].map((link) => link.href));
      for (const link of later.querySelectorAll('.drop')) if (section.querySelector('.adder') && !linked.has(link.href)) {
        const line = link.closest('li');
        line.classList.add('fresh'); if (line.matches('.rest')) line.parentElement.classList.add('all');
      }
      for (const list of section.querySelectorAll('ul.all')) later.querySelector('#' + list.id)?.classList.add('all');
      for (const node of later.querySelectorAll(':scope > .raw')) put(node, htmlOf.get(node) ?? '');
      dress(later);
      // A title being written stays, unless this is the page with it.
      const written = section.querySelector('.title.editing'), title = later.querySelector('.title'), own = written?.querySelector('.words'), selection = getSelection();
      const isNew = !!written && written.matches('.saving') && title.querySelector('.words')?.textContent === own.textContent.replace(/\\s+/g, ' ').trim(), stays = !!written && !isNew && !!title.querySelector('.words');
      const caret = stays && document.activeElement === own && own.contains(selection.focusNode) ? [selection.focusNode, selection.focusOffset] : null;
      if (stays) { written.dataset.now = title.querySelector('.words').textContent; title.replaceWith(written); }
      section.replaceWith(later);
      if (caret) { own.focus({ preventScroll: true }); selection.collapse(...caret); }
      if (written) written.dispatchEvent(new Event(stays ? 'changed' : 'left'));
      if (isNew) light(title);
      if (held) [...later.querySelectorAll('a')].find((link) => link.href === held)?.focus({ preventScroll: true });
      align();
    }
    for (const comment of next.querySelectorAll('.comment')) {
      const old = document.getElementById(comment.id), raw = comment.querySelector('.raw'), reactors = old?.querySelector('.reactors');
      if (raw) put(raw, htmlOf.get(raw) ?? '');
      if (reactors) comment.querySelector('.main').append(old.source === comment.source ? reactors.cloneNode(true) : reactors);
    }
    // What stays isn't touched, not even moved: it may be selected, or have the keyboard.
    const keyOf = (node) => node.matches('.thread') ? 'thread ' + node.querySelector('.comment')?.id : nameOf(node);
    const sync = (parent, there, wanted) => {
      const keys = new Set(wanted.map(keyOf)), kept = new Map();
      for (const node of there) { const key = keyOf(node); if (keys.has(key) && !kept.has(key)) kept.set(key, node); else node.remove(); }
      let spot = kept.values().next().value ?? null;
      for (const node of wanted) {
        const same = kept.get(keyOf(node));
        if (!same) { parent.insertBefore(node, spot); continue; }
        if (same === spot) spot = same.nextElementSibling; else parent.insertBefore(same, spot);
        if (same.matches('.thread, .replies')) sync(same, [...same.children], [...node.children]);
        else if (same.matches('.comment') ? same.source !== node.source : same.outerHTML !== node.outerHTML) same.replaceWith(node);
      }
    };
    sync(document.body, [...document.body.children].slice(1), [...next.children]);

    // An older one can come into the page above those known, when one of them is gone. That isn't news.
    const all = comments(), first = all.findIndex((node) => known.has(node.id)), fresh = all.filter((node, index) => index > first && !known.has(node.id));
    const goal = focus && document.getElementById('comment-' + focus), isSent = !!goal && fresh.includes(goal) && !!goal.querySelector('.body'), anchor = seen.map((id) => document.getElementById(id)).find(Boolean);
    // Of one longer than what is in sight, the beginning.
    if (goal && (goes || isSent)) goal.scrollIntoView({ block: goal.offsetHeight > innerHeight - covered() - 48 ? 'start' : 'center' }); else {
      if (anchor) scrollBy(0, top(anchor) - before.get(anchor.id)); else if (read.length && !section.isConnected) {
        const there = blocks(later), found = read.find(([name]) => there.has(name));
        if (found) scrollBy(0, top(there.get(found[0])) - found[1]);
      }
      if (isAtEnd && fresh.length) scrollTo(0, document.documentElement.scrollHeight);
    }
    globalThis.cardsMoved?.();
    if (!moves) return;
    const field = 24, away = new Map(parts().map((node) => [node, before.get(nameOf(node)) - top(node)]).filter(([, way]) => Math.abs(way) >= 1 && Math.abs(way) < innerHeight)), place = isSent && goal.querySelector('.body').getBoundingClientRect();
    // Those there make room. Further than the page is high they would only rush by.
    if (fresh.length) for (const [node, way] of away) node.animate({ transform: [`translateY(${way}px)`, 'none'] }, { duration: 300, easing: curve });
    for (const node of fresh) {
      if (!isSent || node !== goal) {
        // Together with the one before it, so that they don't meet.
        const way = away.get(all.slice(0, all.indexOf(node)).findLast((other) => known.has(other.id))) ?? 0;
        node.animate({ opacity: [0, 1], transform: [`translateY(${way + 14}px)`, 'none'] }, { duration: 300, easing: curve }); continue;
      }
      node.querySelector('.body').animate({ transform: [`translate(${field - place.left}px, ${innerHeight - covered() - place.top}px)`, 'none'] }, { duration: 400, easing: curve });
      // Its images follow one after another.
      node.querySelectorAll('.body figure').forEach((image, index) => image.animate({ opacity: [0, 1], transform: ['translateY(18px) scale(.9)', 'none'] }, { duration: 320, delay: 130 + index * 70, easing: curve, fill: 'backwards' }));
      // Over the comments it passes.
      node.querySelector('.main').animate({ zIndex: [1, 1] }, { duration: 400 });
      for (const part of node.querySelectorAll('.avatar, header')) part.animate({ opacity: [0, 1] }, { duration: 200, delay: 180, easing: 'ease-out', fill: 'backwards' });
    }
    """

    /// What `assigneesScript` takes: who to show, by issue.
    public static func assignees(_ people: [String: Assigned]) -> [String: [String: Any]] {
        people.mapValues { assigned in
            switch assigned {
            case .nobody: ["name": localized("담당자 없음"), "label": localized("담당자 없음"), "letter": "", "source": "", "isNobody": true]
            case .person(let name, let avatar):
                ["name": name, "label": "\(localized("담당자")) \(name)", "letter": String(name.prefix(1)), "source": avatar.flatMap(AvatarURL.onPage) ?? "", "isNobody": false]
            }
        }
    }

    /// Run by the app with `people` on a filled page. The lines keep a place for them, so nothing moves.
    public static let assigneesScript = """
    \(makeFace)
    \(moves)
    let count = 0;
    for (const link of document.querySelectorAll('.linked a[data-key]')) {
      const who = link.querySelector('.who'), person = people[link.dataset.key];
      if (!who || !person) continue;
      const face = makeFace(person), name = document.createElement('span'), isNew = !who.childElementCount;
      face.classList.toggle('none', person.isNobody); name.textContent = person.name;
      who.classList.toggle('nobody', person.isNobody); who.title = who.dataset.label = person.label; who.replaceChildren(face, name);
      if (moves && isNew && who.offsetParent) who.animate({ opacity: [0, 1], transform: ['translateY(4px)', 'none'], filter: ['blur(2px)', 'none'] }, { duration: 300, delay: Math.min(count++, 6) * 40, easing: curve, fill: 'backwards' });
      link.dataset.label ??= link.getAttribute('aria-label'); link.setAttribute('aria-label', link.dataset.label + ', ' + person.label);
    }
    """

    /// What `peopleScript` takes: whom a small card can show, by account.
    public static func cards(of people: [String: Colleague]) -> [String: [String: String]] {
        people.filter { !$0.value.name.isEmpty }.mapValues { person in
            ["name": person.name, "letter": String(person.name.prefix(1)), "source": person.avatar.map(AvatarURL.large).flatMap(AvatarURL.onPage) ?? "", "small": person.avatar.flatMap(AvatarURL.onPage) ?? ""]
        }
    }

    /// The name under which the app answers the cards: to `{ issue: link }` with an `IssuePreview.card` or null, to `{ copy: link }` with whether it is copied.
    public static let cardHandler = "card"
    /// The buttons of an issue's card, and what a link to the issue on the page says.
    public static var cardWords: [String: String] {
        ["open": localized("열기"), "copy": localized("링크 복사"), "own": localized("지금 보고 있는 티켓"), "ownComment": localized("이 티켓의 댓글")]
    }

    /// Run by the app with `people` and `words` on a filled page, again when more people are known. Under the pointer a name, picture or mention shows whose it is, a link to an issue what that is about, or that it is the one on the page, and any other link where it leads. The pointer can go on to the issue's card.
    /// The cards stand beside the body: `updateScript` changes only that. They are for the pointer alone; the links lead to the same.
    public static let peopleScript = """
    \(covering)
    \(makeFace)
    globalThis.cardsOfPeople = people;
    if (document.getElementById('person-card')) return globalThis.cardsChanged?.();
    const make = (kind, name, text = '') => { const node = document.createElement(kind); node.className = name; node.textContent = text; return node; };
    const [tip, pop] = ['person-card', 'issue-card'].map((name) => { const card = make('div', ''); card.id = name; card.setAttribute('aria-hidden', 'true'); document.documentElement.append(card); return card; });
    const accountOf = (link) => {
      const own = /^jira-app:[^/]+\\/person\\/(.+)$/.exec(link.getAttribute('href'))?.[1];
      if (own) return own;
      const url = URL.parse ? URL.parse(link.href) : null;
      if (url?.origin !== location.origin) return null;
      if (url.pathname === '/secure/ViewProfile.jspa') return url.searchParams.get('accountId');
      try { return /^\\/jira\\/people\\/(?=[^/]*[0-9])([A-Za-z0-9:_-]{16,128})\\/?$/.exec(decodeURIComponent(url.pathname))?.[1] ?? null; } catch { return null; }
    };
    const issueOf = (link) => link.origin === location.origin && /^\\/browse\\/[A-Z][A-Z0-9_]*-[0-9]+\\/?$/.test(link.pathname) && !pop.contains(link);
    const isOwn = (link) => link.pathname.replace(/\\/$/, '') === '/browse/' + document.querySelector('.description')?.dataset.key;
    // A mail's address, and what else is in the link but for its words: more people can be in there.
    const mailOf = (link) => [link.pathname, link.search.slice(1).split('&').filter((part) => part && !/^(subject|body)=/i.test(part)).join('&')];
    // What a click opens in the browser, but for files: their addresses tell nothing.
    const isAway = (link) => link.closest('.body') !== null && !link.matches('.file, .sent-file') && (['http:', 'https:'].includes(link.protocol) || link.protocol === 'mailto:' && mailOf(link).some(Boolean))
      && !link.getAttribute('href').trim().startsWith('#') && !(link.origin === location.origin && /^\\/(rest\\/api\\/[0-9]+\\/attachment|secure\\/(attachment|thumbnail))\\//.test(link.pathname));
    // `stood` is where the link was when the pointer came to it, `opened` the same of the one the issue's card is about.
    let over = null, wait = 0, going = 0, stood = null, opened = null;
    const letGo = () => { over?.removeAttribute('data-over'); over = null; };
    const stay = () => { clearTimeout(going); going = 0; };
    const hide = () => { clearTimeout(wait); stay(); letGo(); tip.classList.remove('on'); pop.classList.remove('on'); };
    // The issue's card waits a moment for the pointer to come.
    const leave = () => {
      clearTimeout(wait); letGo(); tip.classList.remove('on');
      if (pop.classList.contains('on')) going ||= setTimeout(() => { going = 0; pop.classList.remove('on'); }, 250);
    };
    const place = (card, link, x, left, prefersAbove) => {
      // A link may go on in the next line.
      const boxes = [...link.getClientRects()], box = boxes.find((box) => x >= box.left && x <= box.right) ?? boxes[0], gap = 6, edge = 8;
      if (!box) return;
      // Higher than the room over the comment field, it scrolls in itself.
      card.style.maxHeight = innerHeight - covered() - 2 * edge + 'px';
      const above = box.top - card.offsetHeight - gap, below = box.bottom + gap, last = innerHeight - covered() - card.offsetHeight - edge;
      const top = prefersAbove ? (above >= edge ? above : Math.max(edge, Math.min(below, last))) : below <= last ? below : above >= edge ? above : Math.max(edge, last);
      card.style.left = Math.max(edge, Math.min(left(box), document.documentElement.clientWidth - card.offsetWidth - edge)) + 'px';
      card.style.top = top + 'px';
      card.classList.add('on');
    };
    const button = (kind, shape, label) => {
      const node = make(kind, 'tool'); node.innerHTML = shape; node.title = label; node.tabIndex = -1;
      return node;
    };
    // The system's own label would cover the card.
    const unlabel = (link) => { for (const node of [link, ...link.querySelectorAll('[title]')]) node.removeAttribute('title'); };
    const showOwn = (link, x) => {
      if (!link.isConnected) return;
      unlabel(link); tip.classList.add('own'); tip.classList.remove('away');
      tip.replaceChildren(make('span', '', new URL(link.href).searchParams.get('focusedCommentId') ? words.ownComment : words.own));
      place(tip, link, x, (box) => box.left - 8, true);
    };
    // The name of the site apart from what follows it, whole or with its end, which says whose it is. Signs that can't be seen or that turn the writing around stay in code, and so does all of a mail's address.
    const showAway = (link, x) => {
      if (!link.isConnected) return;
      // A percent sign stays in code: read, it could make another address of it.
      const readable = (text) => { try { const plain = text.split('%25').map(decodeURI).join('%25'); return /[\\p{C}\\p{Z}]/u.test(plain) ? text : plain; } catch { return text; } };
      const isMail = link.protocol === 'mailto:', [first, rest] = isMail ? mailOf(link) : [link.host, readable(link.pathname + link.search + link.hash)], name = make('b', '');
      name.append(make('bdi', '', first));
      unlabel(link); tip.classList.add('own', 'away'); tip.classList.toggle('mail', isMail); tip.replaceChildren(name, make('span', '', isMail ? rest && '?' + rest : rest === '/' ? '' : rest));
      place(tip, link, x, (box) => box.left - 8, true);
    };
    const showIssue = async (link, x) => {
      const issue = await webkit.messageHandlers.\(cardHandler).postMessage({ issue: link.href }).catch(() => null);
      if (!issue || over !== link || !link.isConnected) return;
      const open = button('a', '\(openIcon)', words.open), copy = button('button', '\(copyIcon)', words.copy), tools = make('div', 'tools');
      open.href = issue.url; open.addEventListener('click', () => setTimeout(hide));
      copy.onclick = async () => { if (await webkit.messageHandlers.\(cardHandler).postMessage({ copy: issue.url }).catch(() => false)) { copy.innerHTML = '\(doneIcon)'; copy.classList.add('done'); } };
      tools.append(open, copy);
      const face = makeFace(issue), who = make('span', 'whose'), first = make('div', 'fact'), second = make('div', 'fact');
      face.classList.toggle('none', issue.isNobody); who.append(face, make('span', '', issue.name));
      if (issue.status) first.append(make('span', 'status ' + issue.color, issue.status));
      first.append(make('span', 'key', issue.key));
      second.append(who); if (issue.due) second.append(make('span', issue.isLate ? 'due late' : 'due', issue.due));
      pop.replaceChildren(tools, ...(issue.above ? [make('div', 'over-title', issue.above)] : []), make('div', 'name', issue.title), first, second, ...(issue.excerpt ? [make('p', 'text', issue.excerpt)] : []));
      unlabel(link); stay(); shown = link; opened = stood;
      place(pop, link, x, () => x - 24, false);
    };
    // `waiting` is the name under the pointer whose card is due: it may have to come, or to change, when more is known.
    let shown = null, waiting = null;
    globalThis.hideCards = hide;
    // The page has changed: what a card is about may be gone, or no longer under the pointer.
    globalThis.cardsMoved = () => {
      const isStill = ({ link, top, left }) => { const box = link.isConnected && link.getClientRects()[0]; return !!box && Math.abs(box.top - top) < 1 && Math.abs(box.left - left) < 1; };
      if (pop.classList.contains('on') && !isStill(opened)) hide(); else if (over && !isStill(stood)) { clearTimeout(wait); letGo(); tip.classList.remove('on'); }
    };
    globalThis.cardsChanged = () => { if (waiting && waiting.link === over) show(waiting.link, waiting.x); };
    const show = (link, x) => {
      waiting = { link, x };
      const account = accountOf(link), person = link.isConnected && Object.hasOwn(globalThis.cardsOfPeople, account) && globalThis.cardsOfPeople[account];
      if (!person) return;
      const face = makeFace(person), name = document.createElement('span');
      face.onerror = () => { face.onerror = null; face.src = person.small; };
      name.textContent = person.name; tip.classList.remove('own', 'away'); tip.replaceChildren(face, name);
      place(tip, link, x, (box) => box.left - 8, true);
    };
    document.addEventListener('mouseover', (event) => {
      // A link passed on the way here is over, too.
      if (pop.contains(event.target)) { clearTimeout(wait); letGo(); tip.classList.remove('on'); return stay(); }
      // The page is told of the pointer over the comment field too.
      const link = event.clientY <= innerHeight - covered() ? event.target.closest?.('a[href]') ?? null : null, x = event.clientX;
      if (link && link === over) return;
      leave();
      if (!link) return;
      const { top, left } = link.getClientRects()[0] ?? {}; stood = { link, top, left };
      if (link === shown && pop.classList.contains('on')) { over = link; return stay(); }
      if (accountOf(link)) { over = link; wait = setTimeout(() => show(link, x), 300); } else if (issueOf(link)) { over = link; wait = isOwn(link) ? setTimeout(() => showOwn(link, x), 300) : setTimeout(() => showIssue(link, x), 450); }
      else if (isAway(link)) { over = link; link.setAttribute('data-over', ''); wait = setTimeout(() => showAway(link, x), 300); }
    });
    document.addEventListener('mouseout', (event) => { if (!event.relatedTarget) leave(); });
    // What is pressed on the card has to be there still when the button goes up.
    for (const name of ['scroll', 'mousedown', 'keydown', 'blur']) addEventListener(name, (event) => { if (name === 'mousedown' || name === 'scroll' ? !(event.target instanceof Node && pop.contains(event.target)) : name !== 'blur' || event.target === window) hide(); }, { capture: true, passive: true });
    """

    /// Run by the app on a page with the height `room` of its lower end that the comment field stands over. With `follows` a page read to its end stays there, also a short one that is all in sight.
    /// With `seconds` the page and the blur go there as the field does, from where they are seen now.
    public static let roomScript = """
    \(moves)
    const root = document.documentElement, top = (part) => part.getBoundingClientRect().top;
    // What is in sight or about to be, but for the cards.
    const parts = seconds ? [...document.body.children].filter((part) => { const box = part.getBoundingClientRect(); return box.bottom > -400 && box.top < innerHeight + 400 && getComputedStyle(part).position !== 'fixed'; }) : [];
    const tops = parts.map(top), bar = parseFloat(getComputedStyle(document.body, '::after').height) || 0;
    for (const move of globalThis.roomMoves ?? []) move.cancel();
    globalThis.roomMoves = [];
    const isAtEnd = follows && root.scrollHeight - innerHeight - scrollY < 40;
    globalThis.hideCards?.();
    root.style.setProperty('--covered', room + 'px');
    if (isAtEnd) scrollTo(0, root.scrollHeight);
    if (!seconds || !moves) return;
    const how = { duration: seconds * 1000, easing: curve };
    globalThis.roomMoves.push(document.body.animate({ height: [bar + 'px', room + 'px'] }, { ...how, pseudoElement: '::after' }));
    parts.forEach((part, index) => {
      const way = tops[index] - top(part);
      if (Math.abs(way) >= 1) globalThis.roomMoves.push(part.animate({ transform: [`translateY(${way}px)`, 'none'] }, how));
    });
    """

    /// What Jira takes.
    static let titleLimit = 255

    /// What `titleScript` says.
    public static var titleWords: [String: String] {
        ["name": localized("제목"), "save": localized("저장"), "cancel": localized("취소"), "long": localized("제목은 \(titleLimit)자까지 쓸 수 있습니다."),
         "changed": localized("그사이 제목이 바뀌었습니다: 「\("{title}")」. 지금 저장하면 이 제목을 덮어씁니다.")]
    }

    /// Lights up a new title for a moment.
    private static let lighting = "const light = (node) => { const mark = { backgroundColor: 'var(--called)', boxShadow: '0 0 0 5px var(--called)' }; node.animate([{ ...mark, offset: 0 }, { ...mark, offset: .45 }], { duration: 1800, easing: 'ease-out' }); };"

    /// Run by the app to let the title be written in its place, with `words`, going on with a `draft` left before. Return asks the app to save, and it answers whether that is done; esc leaves the title as it was.
    /// `updateScript` keeps what is being written when the page changes meanwhile, and tells in `data-now` what the title is by then.
    public static let titleScript = """
    \(lighting)
    const heading = document.querySelector('.description > .title'), text = heading?.querySelector('.words');
    if (!text) return false;
    if (heading.matches('.editing')) { text.focus(); return true; }
    const app = webkit.messageHandlers.\(cardHandler), ask = (question) => app.postMessage(question).catch(() => false), ears = new AbortController(), clean = () => text.textContent.replace(/\\s+/g, ' ').trim();
    const keys = document.createElement('small'), note = document.createElement('span');
    keys.className = 'keys'; note.className = 'note'; note.setAttribute('role', 'alert');
    for (const [key, name] of [['return', words.save], ['esc', words.cancel]]) { const hint = document.createElement('span'), cap = document.createElement('kbd'); cap.textContent = key; hint.append(cap, name); keys.append(hint); }
    keys.append(note);
    let was = draft ? draft.was : text.textContent;
    const isSame = () => text.textContent === was || clean() === was, keep = () => ask({ text: text.textContent, was });
    // Someone else's title: it has to be seen before it is replaced.
    const compare = () => {
      const now = heading.dataset.now;
      if (now === was) return;
      if (isSame()) text.textContent = now; else note.textContent = words.changed.replace('{title}', () => now);
      was = now; keep();
    };
    const write = (isOn) => { if (isOn) text.contentEditable = 'plaintext-only'; else text.removeAttribute('contenteditable'); heading.classList.toggle('saving', !isOn); };
    const close = (title) => {
      ears.abort(); keys.remove(); text.blur();
      for (const name of ['contenteditable', 'role', 'aria-label', 'spellcheck']) text.removeAttribute(name);
      heading.classList.remove('editing', 'saving'); delete heading.dataset.now; text.textContent = title;
      ask({ done: '1' });
    };
    const save = async () => {
      const title = clean();
      if (!title || isSame()) return close(heading.dataset.now);
      note.textContent = title.length > \(titleLimit) ? words.long : '';
      if (note.textContent) return;
      write(false);
      const isSaved = await ask({ title, was });
      if (!heading.isConnected) return;
      // The page with the new title is on its way, unless it couldn't be read.
      if (isSaved) await new Promise((done) => setTimeout(done, 800));
      if (!heading.isConnected) return;
      if (isSaved) { close(heading.dataset.now === was ? title : heading.dataset.now); return light(heading); }
      write(true); compare(); text.focus();
    };
    heading.dataset.now = text.textContent; heading.classList.add('editing'); heading.append(keys);
    text.setAttribute('role', 'textbox'); text.setAttribute('aria-label', words.name); text.spellcheck = false; write(true);
    const how = { signal: ears.signal };
    // While Hangul is put together the key belongs to that.
    text.addEventListener('keydown', (event) => {
      if (event.isComposing || event.keyCode === 229) return;
      if (event.key === 'Enter') { event.preventDefault(); save(); }
    }, how);
    // Also when a click elsewhere on the page took the keyboard from it.
    document.addEventListener('keydown', (event) => {
      if (event.key !== 'Escape' || event.isComposing || event.keyCode === 229 || heading.matches('.saving')) return;
      event.preventDefault(); close(heading.dataset.now);
    }, how);
    text.addEventListener('blur', () => { if (heading.isConnected && heading.matches('.editing:not(.saving)') && isSame()) close(heading.dataset.now); }, how);
    text.addEventListener('input', keep, how);
    heading.addEventListener('changed', () => { if (!heading.matches('.saving')) compare(); }, how);
    heading.addEventListener('left', () => { ears.abort(); ask({ writing: '' }); }, how);
    ask({ writing: '1' });
    if (draft) { text.textContent = draft.text; compare(); return true; }
    globalThis.hideCards?.(); text.focus();
    const all = document.createRange(); all.selectNodeContents(text); all.collapse(false); getSelection().removeAllRanges(); getSelection().addRange(all);
    return true;
    """

    private static let covering = "const covered = () => parseFloat(document.documentElement.style.getPropertyValue('--covered')) || 0;"

    /// Run by the app to go to the comment `id` once more.
    public static let visitScript = """
    \(moves)
    document.getElementById('comment-' + id)?.scrollIntoView({ block: 'center', behavior: moves ? 'smooth' : 'auto' });
    """

    /// Run by the app for a link to the issue on the page: goes to its title, or to the comment `id`, and marks it for a moment. False when that comment isn't there.
    public static let ownScript = """
    \(moves)
    const comment = id && document.getElementById('comment-' + id), goal = comment ? comment.querySelector('.body') ?? comment : id ? null : document.querySelector('.description > .title');
    if (!goal) return false;
    globalThis.hideCards?.();
    const behavior = moves ? 'smooth' : 'auto', mark = { backgroundColor: 'var(--called)', boxShadow: '0 0 0 5px var(--called)' };
    if (comment) comment.scrollIntoView({ block: 'center', behavior }); else scrollTo({ top: 0, behavior });
    goal.animate([{ ...mark, offset: 0 }, { ...mark, offset: .5 }], { duration: 2200, easing: 'ease-out' });
    return true;
    """

    /// A picture, or the first letter of the name.
    private static let makeFace = """
    const makeFace = ({ letter, source }) => {
      const face = document.createElement(source ? 'img' : 'span');
      face.className = 'avatar';
      if (source) { face.alt = ''; face.src = source; } else { face.textContent = letter; face.setAttribute('aria-hidden', 'true'); }
      return face;
    };
    """

    /// What `reactorsScript` takes: a line for each comment someone reacted to.
    public static func reactorLines(_ reactors: [String: [Reactor]]) -> [[String: Any]] {
        reactors.sorted { $0.key < $1.key }.filter { !$0.value.isEmpty }.map { id, people in
            let faces = people.prefix(3).map { ["letter": String($0.name.prefix(1)), "source": $0.avatar.flatMap(AvatarURL.onPage) ?? ""] }
            let text = switch people.count {
            case 1: localized("\(people[0].name) 님이 반응했습니다")
            case 2: localized("\(people[0].name), \(people[1].name) 님이 반응했습니다")
            default: localized("\(people[0].name), \(people[1].name) 외 \(people.count - 2)명이 반응했습니다")
            }
            return ["id": id, "faces": faces, "text": text, "names": people.map(\.name).joined(separator: ", ")]
        }
    }

    /// Run by the app with `lines` on a filled page. What is read stays where it is.
    public static let reactorsScript = """
    \(makeFace)
    const seen = [...document.querySelectorAll('.comment')].find((comment) => comment.getBoundingClientRect().bottom > 0), top = seen?.getBoundingClientRect().top;
    document.querySelectorAll('.reactors').forEach((line) => line.remove());
    for (const { id, faces, text, names } of lines) {
      const main = document.getElementById('comment-' + id)?.querySelector('.main');
      if (!main) continue;
      const line = document.createElement('p');
      line.className = 'reactors'; line.title = names;
      line.append(...faces.map(makeFace), text); main.append(line);
    }
    if (seen) scrollBy(0, seen.getBoundingClientRect().top - top);
    globalThis.cardsMoved?.();
    """

    /// Points the site's own images at the app's loader. Other hosts stay blocked by the page's policy.
    static func prepare(_ html: String, site: Site) -> String {
        html.replacing(/(<img\b[^>]*?\ssrc=")([^"]*)"/.ignoresCase()) { match in
            let source = String(match.output.2)
            let prefix = "https://\(site.host)/"
            let path: String? = source.hasPrefix(prefix) ? String(source.dropFirst(prefix.count))
                : source.hasPrefix("/") && !source.hasPrefix("//") ? String(source.dropFirst()) : nil
            return match.output.1 + (path.map { "\(imageScheme)://\(site.host)/\($0)" } ?? source) + "\""
        }
    }

    /// The real address of a page image, only for this site's image paths: page content chooses these URLs.
    static func siteImageURL(_ url: URL, site: Site) -> URL? {
        guard url.scheme == imageScheme, url.host()?.lowercased() == site.host,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              !components.path.contains(".."), components.user == nil, components.port == nil,
              components.path.wholeMatch(of: imagePath) != nil else { return nil }
        components.scheme = "https"
        return components.url
    }

    private static var imagePath: Regex<Substring> {
        /\/rest\/api\/[23]\/(?:attachment\/(?:content|thumbnail)|universal_avatar\/view)\/.+|\/secure\/(?:attachment|thumbnail|viewavatar)\b.*|\/images\/.+/
    }

    private static let cssHash = "sha256-" + Data(SHA256.hash(data: Data(css.utf8))).base64EncodedString()

    private static func format(_ date: Date, _ style: Date.FormatStyle) -> String { date.formatted(style.locale(AppLanguage.locale)) }

    /// Today and yesterday have a word; the days before only their date.
    private static func dayWord(_ date: Date, _ now: Date) -> String? {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return localized("오늘").capitalized }
        return calendar.date(byAdding: .day, value: -1, to: now).map { calendar.isDate(date, inSameDayAs: $0) } == true ? localized("어제").capitalized : nil
    }

    /// The year only when it isn't this one.
    private static func dayStyle(_ date: Date, _ now: Date) -> Date.FormatStyle {
        let style = Date.FormatStyle().month(.wide).day()
        return Calendar.current.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year()
    }

    private static func icon(_ shape: String) -> String { "<svg class=\"glyph\" viewBox=\"0 0 16 16\" aria-hidden=\"true\">\(shape)</svg>" }
    private static let replyIcon = icon("<path d=\"M6.5 3.5 3 7l3.5 3.5M3.5 7H9a4 4 0 0 1 4 4v1.5\"/>")
    private static let clipIcon = icon("<path d=\"m12.8 7.6-5 5a3 3 0 0 1-4.3-4.3l5.3-5.3a2 2 0 0 1 2.9 2.9l-5.3 5.2a1 1 0 0 1-1.4-1.4l4.8-4.8\"/>")
    private static let moreIcon = icon("<path d=\"M3.5 8h.01M8 8h.01M12.5 8h.01\" stroke-width=\"2.4\"/>")
    private static let openIcon = icon("<path d=\"M6.5 3.5h-3v9h9v-3M9 3.5h3.5V7M12.2 3.8 7.5 8.5\"/>")
    private static let copyIcon = icon("<path d=\"M6.8 9.2a2.4 2.4 0 0 0 3.4 0l2-2a2.4 2.4 0 0 0-3.4-3.4l-.7.7M9.2 6.8a2.4 2.4 0 0 0-3.4 0l-2 2a2.4 2.4 0 0 0 3.4 3.4l.7-.7\"/>")
    private static let doneIcon = icon("<path d=\"m3.5 8.5 3 3 6-7\"/>")
    private static let editIcon = icon("<path d=\"m3 13 .6-2.8L10.8 3l2.2 2.2-7.2 7.2L3 13Z\"/>")

    private static let plusIcon = icon("<path d=\"M8 3.5v9M3.5 8h9\"/>")
    private static let crossIcon = icon("<path d=\"m4.5 4.5 7 7M11.5 4.5l-7 7\"/>")

    /// As `LinkMark` in the window for new links.
    private static func sign(_ sign: LinkSign) -> String {
        switch sign {
        case .related: icon("<path d=\"M6.8 9.2a2.6 2.6 0 0 0 3.7 0l2-2a2.6 2.6 0 0 0-3.7-3.7l-.7.7M9.2 6.8a2.6 2.6 0 0 0-3.7 0l-2 2a2.6 2.6 0 0 0 3.7 3.7l.7-.7\"/>")
        case .blockedBy: icon("<circle cx=\"8\" cy=\"8\" r=\"5.4\"/><path d=\"m4.3 4.3 7.4 7.4\"/>")
        case .blocks: icon("<circle cx=\"8\" cy=\"8\" r=\"5.4\"/><path d=\"M8 4.8V8l2.2 1.4\"/>")
        case .duplicate: icon("<path d=\"M4 6h8M4 10h8\"/>")
        case .copy: icon("<rect x=\"5.8\" y=\"5.8\" width=\"7\" height=\"7\" rx=\"1.6\"/><path d=\"M3.2 10V4.6c0-.8.6-1.4 1.4-1.4H10\"/>")
        case .other: icon("<path d=\"M3 8h9M8.6 4.4 12.2 8l-3.6 3.6\"/>")
        }
    }

    /// The formats and colors of Jira's issue page, with the values of Atlassian's design tokens, set a little closer. The description's sections are boxes, as in the system's settings; comments are bubbles.
    private static let css = """
    :root { color-scheme: light dark; --called: light-dark(#cfe1fd, #123263); --text: #292a2e; --subtle: #505258; --subtlest: #6b6e76; --link: #1868db; --late: #ae2e24; --surface: #ffffff;
      --border: #0b120e24; --grid: #dddee1; --head: #f0f1f2; --neutral: #0515240f; --input: #8c8f97; --brand: #1868db; --on-brand: #ffffff; --bubble: #f0f1f2; --my-bubble: #e0ecfc; --page: #f4f4f6; --cell: #ffffff; --edge: 0 0 0 0.5px #0000001a, 0 1px 2px #0000000a;
      --s-neutral: #dddee1; --s-blue: #cfe1fd; --s-green: #baf3db; --s-yellow: #f5e989; --s-red: #ffd5d2; --s-purple: #eed7fc; --done: #4bce97;
      --p-info: #e9f2fe; --p-note: #f8eefe; --p-success: #efffd6; --p-warning: #fff5db; --p-error: #ffeceb; }
    @media (prefers-color-scheme: dark) { :root { --text: #cecfd2; --subtle: #a9abaf; --subtlest: #96999e; --link: #669df1; --late: #fd9891; --surface: #1f1f21;
      --border: #e3e4f21f; --grid: #4b4d51; --head: #303134; --neutral: #ceced912; --input: #7e8188; --brand: #669df1; --on-brand: #1f1f21; --bubble: #2b2c2f; --my-bubble: #21324d; --page: #18181a; --cell: #262628; --edge: 0 0 0 0.5px #ffffff1a;
      --s-neutral: #4b4d51; --s-blue: #123263; --s-green: #164b35; --s-yellow: #533f04; --s-red: #5d1f1a; --s-purple: #48245d; --done: #2abb7f;
      --p-info: #1c2b42; --p-note: #35243f; --p-success: #28311b; --p-warning: #3a2c1f; --p-error: #42221f; } }

    /* "대비 증가" in the system's settings. */
    @media (prefers-contrast: more) {
        :root { --text: #000000; --subtle: #292a2e; --subtlest: #3b3d42; --link: #123263; --border: #505258; --grid: #505258; }
    }
    @media (prefers-contrast: more) and (prefers-color-scheme: dark) { :root { --text: #ffffff; --subtle: #e2e3e4; --subtlest: #cecfd2; --link: #cfe1fd; --border: #a9abaf; --grid: #a9abaf; } }
    @media (prefers-contrast: more) { :root { --edge: 0 0 0 1px var(--border); } }
    html { scroll-padding-bottom: var(--covered, 0px); }
    /* Under the app's comment field. */
    body::after { content: ""; position: fixed; z-index: 1; inset: auto 0 0; height: var(--covered, 0px); background: light-dark(#ffffff8c, #2a2a2d80); -webkit-backdrop-filter: blur(18px) saturate(1.7); backdrop-filter: blur(18px) saturate(1.7); }
    body { font: 14px/22px ui-sans-serif, -apple-system, sans-serif; color: var(--text); background: var(--surface); margin: 0; padding: 20px 24px calc(32px + var(--covered, 0px)); overflow-wrap: anywhere; word-break: keep-all; }
    a, a:visited { color: var(--link); text-decoration: none; } a:hover { text-decoration: underline; }
    strong, b { font-weight: 600; }
    p, ul, ol, blockquote, pre, .tasks, .panel, .decision, details, .files, .columns { margin: 8px 0 0; }
    h1, h2, h3, h4, h5, h6 { font-weight: 600; margin: 18px 0 0; } h3 + *, h4 + * { margin-top: 8px; }
    h1 { font-size: 24px; line-height: 28px; margin-top: 24px; } h2 { font-size: 20px; line-height: 24px; margin-top: 21px; }
    h3 { font-size: 16px; line-height: 20px; } h4 { font-size: 14px; line-height: 20px; } h5, h6 { font-size: 12px; line-height: 16px; }
    .body > :first-child, li > :first-child, th > :first-child, td > :first-child, blockquote > :first-child, .panel > div > :first-child,
    details > div > :first-child, .columns > div > :first-child, .decision > div > :first-child { margin-top: 0; }
    ul, ol { padding-left: 24px; } li + li, li > ul, li > ol, li > p + ul, li > p + ol { margin-top: 4px; }
    ul { list-style: disc; } ul ul { list-style: circle; } ul ul ul { list-style: square; } ol ol { list-style: lower-alpha; } ol ol ol { list-style: lower-roman; }
    code, tt { font: 0.875em/1.5 ui-monospace, monospace; background: var(--neutral); border-radius: 4px; padding: 2px 0.3em; }
    pre { font: 12px/20px ui-monospace, monospace; background: var(--neutral); border-radius: 4px; padding: 8px 12px; overflow-x: auto; }
    pre code { font: inherit; background: none; padding: 0; } pre.code { padding-left: 0; counter-reset: line; } pre.code code { display: inline-block; min-width: 100%; }
    .line { display: block; white-space: pre; counter-increment: line; } .line::before { content: counter(line); display: inline-block; width: 24px; padding: 0 12px 0 8px; text-align: right; color: var(--subtlest); }
    blockquote { padding-left: 16px; margin-inline: 0; border-left: 2px solid var(--border); }
    hr { border: 0; border-top: 2px solid var(--border); margin: 24px 0; }
    .table { overflow-x: auto; margin-top: 16px; } .table table { width: 100%; table-layout: fixed; }
    table { border-collapse: collapse; } .raw table { display: block; overflow-x: auto; margin-top: 16px; }
    :is(h3, h4) + :is(.table, table) { margin-top: 8px; }
    th, td { border: 1px solid var(--grid); padding: 8px; text-align: left; vertical-align: top; min-width: 32px; box-sizing: border-box; } th { font-weight: 400; background: var(--head); }
    .numbered { counter-reset: row; } .numbered tr::before { content: ""; display: table-cell; width: 42px; border: 1px solid var(--grid); background: var(--head); padding: 8px; color: var(--subtlest); box-sizing: border-box; }
    .numbered tr:has(> td)::before { counter-increment: row; content: counter(row); }
    .tasks .tasks { margin: 4px 0 0 24px; } .task { display: flex; gap: 8px; } .task + .task { margin-top: 4px; } .task > div { min-width: 0; }
    .box { flex: none; width: 14px; height: 14px; margin-top: 4px; box-sizing: border-box; border: 1px solid var(--input); border-radius: 3px; position: relative; }
    .done .box { background: var(--brand); border-color: var(--brand); } .done .box::after { content: ""; position: absolute; left: 4px; top: 1px; width: 3px; height: 7px; border: solid var(--on-brand); border-width: 0 1.5px 1.5px 0; transform: rotate(45deg); }
    .panel, .decision { display: flex; gap: 12px; padding: 12px 16px; border-radius: 4px; background: var(--neutral); } .panel > div, .decision > div { flex: 1; min-width: 0; }
    .mark { flex: none; font-weight: 700; width: 16px; text-align: center; color: var(--subtle); }
    .info { background: var(--p-info); } .note { background: var(--p-note); } .success, .tip { background: var(--p-success); } .warning { background: var(--p-warning); } .error { background: var(--p-error); }
    .mention, a.mention:visited { color: var(--subtle); background: var(--neutral); border-radius: 20px; padding: 1px 4px 1px 3px; } a.mention:hover { color: var(--text); }
    a.person, a.person:visited { color: inherit; } a.face { flex: none; height: fit-content; border-radius: 50%; } a.face > * { display: block; } a.face:hover { text-decoration: none; }
    #person-card { position: fixed; z-index: 2; display: flex; align-items: center; gap: 10px; max-width: 280px; box-sizing: border-box; padding: 9px 14px 9px 9px; border-radius: 13px; background: var(--cell); color: var(--text); font: 600 14px/20px ui-sans-serif, -apple-system, sans-serif; box-shadow: var(--edge), 0 6px 20px #0000002e; pointer-events: none; visibility: hidden; opacity: 0; }
    #person-card.own { padding: 5px 10px; border-radius: 9px; font: 500 12px/18px ui-sans-serif, -apple-system, sans-serif; }
    #person-card.away { max-width: min(420px, calc(100vw - 16px)); gap: 0; font-weight: 400; color: var(--subtle); } .away b { flex: none; max-width: 100%; direction: rtl; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--text); } .away bdi { direction: ltr; }
    #person-card.mail { display: block; } .mail :is(b, span) { white-space: normal !important; overflow-wrap: anywhere; }
    a[data-over], a[data-over]:visited { border-radius: 4px; color: color-mix(in srgb, var(--link) 75%, var(--text)); background: color-mix(in srgb, var(--link) 13%, transparent); box-shadow: 0 0 0 2px color-mix(in srgb, var(--link) 13%, transparent); text-decoration: none; }
    #person-card.on { visibility: visible; opacity: 1; } #person-card .avatar { width: 40px; height: 40px; font-size: 16px; line-height: 40px; } #person-card span:last-child { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    #issue-card { position: fixed; z-index: 2; overflow-y: auto; overscroll-behavior: contain; width: 320px; max-width: calc(100vw - 16px); box-sizing: border-box; padding: 12px 14px; border-radius: 13px; background: var(--cell); color: var(--text); font: 13px/19px ui-sans-serif, -apple-system, sans-serif; box-shadow: var(--edge), 0 8px 24px #0000002e; visibility: hidden; opacity: 0; } #issue-card:not(.on) { pointer-events: none; } #issue-card.on { visibility: visible; opacity: 1; }
    #issue-card .tools { position: absolute; top: 6px; right: 6px; display: flex; } #issue-card .tool, #issue-card .tool:visited { width: 32px; height: 32px; padding: 0; border: 0; border-radius: 8px; background: none; color: var(--subtle); display: grid; place-items: center; } #issue-card .tool:hover { background: var(--neutral); color: var(--text); } #issue-card .tool.done { color: var(--link); } #issue-card .tool .glyph { margin: 0; }
    #issue-card .over-title { margin: 0 62px 4px 0; font-size: 12px; line-height: 16px; color: var(--subtlest); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; } #issue-card .name { font-size: 15px; line-height: 21px; font-weight: 600; text-wrap: pretty; overflow-wrap: anywhere; display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; } #issue-card .tools + .name { margin-right: 62px; }
    #issue-card .fact { display: flex; align-items: center; gap: 8px; margin-top: 8px; } #issue-card .key { font-size: 12px; color: var(--subtlest); font-variant-numeric: tabular-nums; } #issue-card .whose { display: flex; align-items: center; gap: 6px; min-width: 0; } #issue-card .whose .avatar { width: 20px; height: 20px; font-size: 10px; line-height: 20px; } #issue-card .whose span:last-child { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; } #issue-card .due { margin-left: auto; flex: none; font-size: 12px; color: var(--subtlest); } #issue-card .late { color: var(--late); font-weight: 600; }
    #issue-card .text { margin: 10px 0 0; padding-top: 10px; border-top: 1px solid var(--border); color: var(--subtle); overflow-wrap: anywhere; } #issue-card .text { display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; }
    @media (prefers-reduced-motion: no-preference) { #person-card, #issue-card { transition: opacity .15s ease-out, visibility .15s, translate .15s ease-out; translate: 0 4px; } :is(#person-card, #issue-card).on { translate: none; } }
    .date { background: var(--neutral); border-radius: 4px; padding: 2px 4px; }
    .status { display: inline-block; font-size: 12px; line-height: 16px; font-weight: 500; padding: 0 4px; border-radius: 4px; color: var(--text); background: var(--s-neutral); vertical-align: 1px; }
    .status.blue { background: var(--s-blue); } .status.green { background: var(--s-green); } .status.yellow { background: var(--s-yellow); } .status.red { background: var(--s-red); } .status.purple { background: var(--s-purple); }
    .card .status { margin-left: 4px; } .card .icon { margin-right: 4px; }
    details { border: 1px solid var(--border); border-radius: 4px; padding: 8px 12px; } summary { cursor: default; } details > div { padding: 8px 0 4px 16px; }
    .columns { display: flex; gap: 24px; } .columns > div { min-width: 0; }
    img { max-width: 100%; height: auto; } figure img { display: block; border-radius: 4px; } figure { margin: 16px 0 0; max-width: 100%; } figure.center { margin-inline: auto; width: fit-content; }
    figure.end { margin-left: auto; } figure.left { float: left; margin-right: 24px; } figure.right { float: right; margin-left: 24px; } figcaption { text-align: center; color: var(--subtle); margin-top: 8px; }
    .files { display: flex; flex-wrap: wrap; gap: 8px; } .files img { max-height: 160px; border-radius: 4px; } .file { border: 1px solid var(--border); border-radius: 4px; padding: 1px 6px; }
    img.icon { width: 16px; height: 16px; vertical-align: -3px; }
    .glyph { width: 16px; height: 16px; flex: none; fill: none; stroke: currentColor; stroke-width: 1.4; stroke-linecap: round; stroke-linejoin: round; }
    .empty, time { color: var(--subtlest); } .empty.alone { margin: 0; padding: 28px 0 8px; text-align: center; color: var(--subtle); }
    .comment { scroll-margin-top: 16px; }
    .title .pen { display: inline-grid; place-items: center; width: 26px; height: 26px; margin: -4px 0 -4px 4px; vertical-align: -3px; border-radius: 7px; color: var(--subtle); opacity: 0; } .title:hover .pen, .pen:focus-visible { opacity: 1; } .title .pen:hover { background: var(--neutral); color: var(--text); text-decoration: none; }
    .title.editing .pen { display: none; } .editing .words { display: block; padding: 5px 10px; margin: -5px -10px 0; border-radius: 8px; background: var(--surface); box-shadow: 0 0 0 2px var(--link); outline: 0; white-space: pre-wrap; overflow-wrap: anywhere; cursor: text; text-wrap: wrap; } .saving .words { opacity: .6; cursor: default; }
    .above + .title.editing .words { margin-top: 1px; }
    .keys { display: flex; flex-wrap: wrap; gap: 4px 12px; margin-top: 8px; font-size: 12px; line-height: 16px; font-weight: 400; color: var(--subtle); user-select: none; -webkit-user-select: none; } .keys kbd { font: 500 11px/16px -apple-system, sans-serif; padding: 1px 5px; margin-right: 4px; border-radius: 4px; background: var(--neutral); color: var(--text); } .keys .note { color: var(--late); }
    .title { border-radius: 5px; font-size: 22px; line-height: 30px; margin: 0 0 12px; text-wrap: pretty; }
    a.edit { display: flex; width: fit-content; align-items: center; gap: 4px; margin-top: 16px; font-size: 12px; line-height: 16px; color: var(--subtlest); clear: both; } .edit .glyph { width: 14px; height: 14px; }
    /* The issue this one belongs to, and the line from it to the title. */
    .above { display: flex; align-items: center; gap: 8px; width: fit-content; max-width: 100%; margin: 0 0 4px; font-size: 14px; line-height: 20px; white-space: nowrap; } .above, .above:visited { color: var(--subtle); } .above:hover { text-decoration: none; } .above:hover b { text-decoration: underline; }
    .above b { font-weight: 500; min-width: 0; overflow: hidden; text-overflow: ellipsis; } .above small { flex: none; font-size: 12px; color: var(--subtlest); font-variant-numeric: tabular-nums; } .above .status { flex: 0 0 auto; max-width: 120px; overflow: hidden; text-overflow: ellipsis; }
    .above + .title { position: relative; padding-left: 26px; } .above + .title::before { content: ""; position: absolute; left: 7px; top: -2px; width: 11px; height: 17px; border: solid var(--input); border-width: 0 0 1.5px 1.5px; border-bottom-left-radius: 7px; opacity: .6; }
    .description { margin: -20px -24px 0; padding: 20px 24px; background: var(--page); line-height: 23px; text-wrap: pretty; } .description > .title { margin-bottom: 20px; text-wrap: balance; }
    /* Below the title: the issues below this one and those it is linked to, in columns the lines share. With no others above them, the linked ones need no name. */
    .list-name { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; margin: 0 12px 6px; font-size: 13px; line-height: 20px; } .list-name span { font-size: 12px; font-weight: 400; color: var(--subtlest); font-variant-numeric: tabular-nums; }
    #children:empty + .list-name:not(:has(.adder)) { display: none; }
    .list-name:has(.adder) { margin-right: 0; } .list-name:has(.adder) + ul.linked { margin-top: 0; } .list-name:not(:has(+ ul)) { margin-bottom: 14px; }
    a.adder, a.adder:visited, .linked a.drop, .linked a.drop:visited { display: grid; place-items: center; width: 24px; height: 24px; padding: 0; border-radius: 6px; color: var(--subtle); } :is(.adder, .linked .drop):hover { background: var(--neutral); color: var(--text); }
    .adder { margin: -2px 0 -2px -2px; } .adder .glyph { width: 15px; height: 15px; } .drop .glyph { width: 13px; height: 13px; }
    /* Beside the box, so that no column gives way. */
    .linked li { position: relative; } .linked a.drop { position: absolute; left: 100%; top: 3px; width: 22px; opacity: 0; } .linked li:hover > .drop, .linked .drop:focus-visible { opacity: 1; }
    .linked .fresh { animation: fresh 1.6s ease-out; } @keyframes fresh { from { background: var(--called); } }
    .relation .glyph { width: 13px; height: 13px; margin-right: 5px; vertical-align: -2px; stroke-width: 1.7; }
    .relation.related .glyph { color: light-dark(#5e4db2, #b8acf6); } .relation.blockedBy .glyph { color: light-dark(#ae2e24, #fd9891); } .relation.blocks .glyph { color: light-dark(#964200, #fec195); } .relation.duplicate .glyph { color: light-dark(#943d73, #f797d2); } .relation.copy .glyph { color: light-dark(#1f6278, #9dd9ee); }
    .share { flex: none; width: 72px; height: 4px; margin-left: auto; border-radius: 2px; background: var(--s-neutral); overflow: hidden; } .share i { display: block; height: 100%; background: var(--done); }
    ul.linked { display: grid; box-sizing: border-box; grid-template-columns: fit-content(40%) minmax(0, 1fr) auto 100px auto; column-gap: 10px; margin: -8px 0 20px; padding: 4px 0; list-style: none; background: var(--cell); box-shadow: var(--edge); border-radius: 12px; }
    #children ul.linked { grid-template-columns: minmax(0, 1fr) auto 100px auto; margin: 0 0 16px; } #children:not(:empty) ~ ul.linked { margin-top: 0; } .plain .relation { display: none; }
    .linked li, .linked a { display: grid; grid-template-columns: subgrid; grid-column: 1 / -1; } .linked li + li { margin: 0; } .linked li.first:not(:first-child) { border-top: 1px solid var(--border); }
    .linked a, .linked a:visited { align-items: baseline; padding: 5px 14px; line-height: 20px; color: var(--text); } .linked a:hover { text-decoration: none; } .linked a:hover .name { text-decoration: underline; }
    .linked :is(.relation, .key) { font-size: 12px; color: var(--subtlest); } .linked .key { white-space: nowrap; font-variant-numeric: tabular-nums; min-width: var(--key, 0); } .linked .name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; } .linked .over .name { color: var(--subtlest); }
    /* The place is kept before the names come. */
    .linked .who { align-self: center; display: flex; align-items: center; gap: 5px; min-width: 0; font-size: 12px; color: var(--subtle); } .linked .who > :last-child { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    .linked .avatar { width: 18px; height: 18px; line-height: 18px; font-size: 9px; } .linked .avatar.none { box-sizing: border-box; border: 1px dashed var(--subtlest); background: none; } .linked .nobody { color: var(--subtlest); } .linked .over .avatar { opacity: .6; }
    .linked .status { box-sizing: border-box; min-width: var(--status, 0); text-align: center; white-space: nowrap; max-width: 120px; overflow: hidden; text-overflow: ellipsis; } .linked .unknown { min-width: var(--status, 0); } .linked:not(.all) .rest, .linked.all .more-links { display: none; }
    .linked .more-links a { display: block; font-size: 12px; color: var(--link); } .linked .cut { display: block; padding: 5px 14px; font-size: 12px; color: var(--subtlest); }
    @media (max-width: 600px) {
        ul.linked { grid-template-columns: fit-content(40%) minmax(0, 1fr) auto 18px auto; } #children ul.linked { grid-template-columns: minmax(0, 1fr) auto 18px auto; } .linked .who > :last-child { display: none; }
    }
    @media (max-width: 480px) {
        ul.linked, #children ul.linked { grid-template-columns: minmax(0, 1fr) 18px auto; } .linked .relation { grid-column: 1 / -1; } .linked :is(.relation:empty, .key) { display: none; }
    }
    :root[data-measured] .linked :is(.key, .status) { position: absolute; display: block; width: max-content; min-width: 0; }
    .sec + .sec { margin-top: 20px; } .sec > :is(h1, h2, h3, h4, h5, h6) { margin: 0 12px 6px; font-size: 13px; line-height: 20px; text-wrap: balance; }
    .in { display: flow-root; background: var(--cell); box-shadow: var(--edge); border-radius: 12px; padding: 12px 14px; } .in > :first-child { margin-top: 0; }
    .in :is(h1, h2, h3, h4, h5, h6) { font-size: 14px; line-height: 20px; margin-top: 20px; } .in :is(h1, h2, h3, h4, h5, h6):first-child { margin-top: 0; }
    .in ul { padding-left: 18px; } .in ol { padding-left: 26px; } .in ol ol ol { padding-left: 34px; } .in li + li, .in li > :is(ul, ol), .in li > p + :is(ul, ol) { margin-top: 6px; } .in ul ul { list-style: disc; } .in ul ul ul { list-style: "–  "; } .in li::marker { color: var(--subtlest); }
    .in .task { gap: 10px; } .in .task + .task { margin-top: 8px; } .in .box { width: 16px; height: 16px; margin-top: 3px; border-radius: 5px; } .in .done .box::after { left: 5px; top: 2px; } .in .done > div { color: var(--subtlest); }
    .in :is(.panel, .decision, pre) { border-radius: 8px; } .in .card .status { margin-left: 8px; }
    /* As wide as the words need, and not cut up beside a long text; the rest scrolls. */
    .in table:not(:has(col[style])) { table-layout: auto; overflow-wrap: break-word; } .in table:not(:has(col[style])) :is(th, td) { min-width: 84px; } .in table a { overflow-wrap: anywhere; }
    .in .table table { display: table; margin-top: 0; }
    /* The line is above a row: cells that span rows have none left at the end. */
    .in :is(th, td), .in .numbered tr::before { border: 0; border-top: 1px solid var(--border); background: none; }
    .in :nth-child(1 of thead, tbody, tfoot) > tr:first-child > :is(th, td), .in .numbered :nth-child(1 of thead, tbody, tfoot) > tr:first-child::before { border-top: 0; }
    .in table:not(.numbered, :has([rowspan])) :is(th, td):first-child:not([style]) { padding-left: 0; } .in th { font-weight: 500; }
    .in :nth-child(1 of thead, tbody, tfoot) > tr:first-child:not(:has(> td)) > th:not([style]) { font-size: 12px; line-height: 16px; font-weight: 400; color: var(--subtlest); }
    /* A box of one kind has a line for each. */
    .in:has(> :is(.tasks, .links, .table):only-child) { padding: 0 0 0 14px; overflow: hidden; } .in > .table:only-child > table:not(:has([rowspan])) :is(th, td):last-child { padding-right: 14px; } .in > .links:only-child { list-style: none; padding: 0; }
    .in > .tasks:only-child .task, .in > .links:only-child > li { margin: 0; padding: 9px 14px 9px 0; border-top: 1px solid var(--border); } .in > .tasks:only-child .tasks { margin: 0 0 0 26px; } .in > :only-child > :is(.task, li):first-child { border-top: 0; }
    .part { display: flex; align-items: baseline; justify-content: space-between; gap: 16px; margin-top: 20px; }
    .part h2 { font-size: 15px; line-height: 20px; margin: 0; flex: none; } .part span { font-weight: 400; color: var(--subtlest); } .part a { font-size: 12px; }
    h3.day { margin: 20px 0 0; font-size: 12px; line-height: 16px; font-weight: 400; text-align: center; color: var(--subtlest); }
    .reactors { display: flex; align-items: center; margin: 6px 0 0; font-size: 12px; line-height: 16px; color: var(--subtle); } .reactors .avatar.avatar { width: 18px; height: 18px; line-height: 18px; font-size: 9px; margin-right: -2px; box-shadow: 0 0 0 1.5px var(--surface); } .reactors .avatar.avatar:not(:has(+ .avatar)) { margin-right: 6px; }
    .thread { margin-top: 16px; } .thread > .empty { margin: 0; } .replies { margin: 12px 0 0 38px; } .comment + .comment { margin-top: 12px; }
    .comment { display: flex; gap: 10px; } .main { min-width: 0; max-width: 88%; }
    .avatar { flex: none; width: 28px; height: 28px; border-radius: 50%; background: var(--neutral); color: var(--subtle); font-size: 12px; line-height: 28px; text-align: center; } .replies .avatar { width: 24px; height: 24px; line-height: 24px; }
    .main header { display: flex; align-items: center; gap: 6px; height: 20px; white-space: nowrap; } header b { font-size: 13px; min-width: 3em; overflow: hidden; text-overflow: ellipsis; } header time { flex: 0 100 auto; min-width: 0; overflow: hidden; text-overflow: ellipsis; } time { font-size: 12px; font-variant-numeric: tabular-nums; }
    .acts { flex: none; display: flex; gap: 2px; margin-left: 2px; opacity: 0; } .comment:hover .acts, .comment:focus-within .acts, .focus .acts { opacity: 1; }
    .acts a { position: relative; display: flex; align-items: center; gap: 4px; height: 20px; padding: 0 6px; border-radius: 6px; font-size: 12px; color: var(--subtle); } .acts a:hover { background: var(--neutral); text-decoration: none; }
    @media (prefers-reduced-motion: no-preference) { .acts a { transition: background-color .2s ease-out, scale .15s cubic-bezier(.22, 1, .36, 1); } .acts a:hover { transition-duration: .12s, .15s; } .acts a:active { scale: .95; transition-duration: .12s, .08s; } }
    .main .body { display: flow-root; box-sizing: border-box; width: fit-content; max-width: 100%; margin-top: 4px; padding: 8px 12px; border-radius: 4px 14px 14px 14px; background: var(--bubble); }
    .main th { background: var(--neutral); } .finding ::selection { background: #ffd54a; color: #1f1f21; }
    /* The pointer finds them a little beyond what is seen: they are small. */
    .acts a::after { content: ""; position: absolute; inset: -2px 0; } .linked .drop::after { content: ""; position: absolute; inset: 0 -1px; }
    /* In a small window, or enlarged: the time goes below the name, and the reply's link keeps its icon only. */
    @media (max-width: 380px) {
        .main header { height: auto; flex-wrap: wrap; } .main header b { flex: 1 1 0; } .main header time { order: 1; flex: 1 0 100%; white-space: normal; }
        .main header .when { flex-basis: 100%; }
        .acts a { font-size: 0; gap: 0; padding: 0 4px; } .replies { margin-left: 16px; }
    }
    /* Text from Slack has its line breaks and indents inside it. */
    .lines { white-space: pre-wrap; }
    /* What Slack added to a comment: the app it was written with, and its files. */
    .via { flex: 0 1 auto; min-width: 0; max-width: 110px; overflow: hidden; text-overflow: ellipsis; padding: 0 6px; border-radius: 5px; font-size: 11px; font-weight: 500; line-height: 18px; color: var(--subtle); background: var(--neutral); }
    /* Where it came from, after the time. Without room beside the name they go below it together. */
    .main header:has(.when) { height: auto; min-height: 20px; flex-wrap: wrap; } .main header:has(.when) b { flex: 0 1 auto; line-height: 20px; } .when { flex: 0 0 auto; display: flex; max-width: 100%; font-size: 12px; line-height: 20px; } .main header .when time { order: 0; flex: 0 1 auto; white-space: normal; }
    .origin, .origin:visited { color: var(--subtle); } .origin:hover { color: var(--text); } time + .origin::before { content: "·"; display: inline-block; margin: 0 4px; } .origin { flex: none; } .when .acts { margin-left: 8px; }
    @media (max-width: 260px) { .when { flex-wrap: wrap; } }
    .sent-file { display: flex; align-items: center; gap: 8px; box-sizing: border-box; width: fit-content; max-width: 100%; margin-top: 6px; padding: 7px 10px; border-radius: 9px; font-size: 13px; line-height: 18px; box-shadow: inset 0 0 0 1px var(--border); } .sent-file, .sent-file:visited { color: var(--text); } .sent-file:hover { background: var(--neutral); text-decoration: none; }
    .sent-file .glyph { color: var(--subtle); } .sent-file span { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; } .sent-file small { flex: none; margin-left: 12px; font-size: 12px; color: var(--subtle); } .focus header + .sent-file { box-shadow: inset 0 0 0 1.5px var(--brand); }
    .mine .body { background: var(--my-bubble); --link: light-dark(#1558bc, #669df1); } @media (prefers-contrast: more) { .acts { opacity: 1; } .main .body { box-shadow: 0 0 0 1px var(--border); } } .main.main .body:is(.focus *) { box-shadow: 0 0 0 1.5px var(--brand); }
    .main:has(table, pre, figure, details, .columns, .panel, .files, .file, img:not(.icon)) { flex: 1; max-width: 100%; } .main .body:has(table, pre, figure, details, .columns, .panel, .files, .file, img:not(.icon)) { width: auto; }
    """
}
