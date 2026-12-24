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

    /// What the links under a comment ask for.
    public enum Action: Equatable, Sendable { case reply(String), react(String), edit(String), editOnWeb(String), delete(String), editIssue }

    public static func action(_ url: URL) -> Action? {
        guard url.absoluteString.hasPrefix(actionPrefix) else { return nil }
        let request = url.absoluteString.dropFirst(actionPrefix.count)
        if request == "issue" { return .editIssue }
        guard let match = request.wholeMatch(of: /([a-z]+)\/([0-9]+)/) else { return nil }
        let id = String(match.output.2)
        return switch match.output.1 {
        case "reply": .reply(id)
        case "react": .react(id)
        case "edit": .edit(id)
        case "web": .editOnWeb(id)
        case "delete": .delete(id)
        default: nil
        }
    }

    public struct Page: Equatable, Sendable {
        public let html: String
        /// Jira's own HTML, for `fillScript`, in the order of the page's `.raw` elements.
        public let bodies: [String]
    }

    public static func page(issue: Issue, comments: CommentPage, focus: String?, me: String? = nil, site: Site) -> Page {
        let threads = CommentThread.threads(comments.comments)
        // In the order they have on the page.
        let shown = threads.flatMap { ($0.first.map { [$0] } ?? []) + $0.replies }
        let bodies = ([issue.description] + shown.map(\.body)).filter { !$0.isBuilt }.map { prepare($0.html, site: site) }
        func body(_ text: RichText) -> String { "<div class=\"body\(text.isBuilt ? "" : " raw")\">\(text.isBuilt ? text.html : "")</div>" }
        let description = issue.description.html.isEmpty ? "<p class=\"empty\">설명이 없습니다.</p>" : ""
        let older = comments.olderCount > 0
            ? "<p class=\"empty\">이전 댓글 \(comments.olderCount)개는 브라우저에서 볼 수 있습니다.</p>" : ""
        func avatar(_ comment: Comment) -> String {
            if let source = comment.avatar.flatMap(AvatarURL.onPage) { return "<img class=\"avatar\" alt=\"\" src=\"\(HTML.escape(source))\">" }
            return "<span class=\"avatar\" aria-hidden=\"true\">\(HTML.escape(String(comment.author.prefix(1))))</span>"
        }
        /// Only under one's own comments.
        func change(_ comment: Comment) -> String {
            guard let me, comment.authorID == me else { return "" }
            let id = HTML.escape(comment.id)
            let edit = comment.draft != nil ? "<a href=\"\(actionPrefix)edit/\(id)\">수정</a>"
                : "<a href=\"\(actionPrefix)web/\(id)\" title=\"앱에서 고치면 서식이 사라지는 댓글입니다\">웹에서 수정</a>"
            return edit + "<a href=\"\(actionPrefix)delete/\(id)\">삭제</a>"
        }
        func article(_ comment: Comment) -> String {
            """
            <article id="comment-\(HTML.escape(comment.id))" class="comment\(comment.id == focus ? " focus" : "")">
            <header>\(avatar(comment))<b>\(HTML.escape(comment.author))</b> <time>\(HTML.escape(format(comment.created)))\(comment.edited ? " · 수정됨" : "")</time></header>
            \(body(comment.body))
            <footer><a href="\(actionPrefix)reply/\(HTML.escape(comment.id))">답글</a>\(change(comment))<a href="\(actionPrefix)react/\(HTML.escape(comment.id))" title="이모지 반응은 브라우저에서 답니다">웹에서 이모지 달기</a></footer>
            </article>
            """
        }
        let list = threads.map { thread in
            let replies = thread.replies.isEmpty ? "" : "<div class=\"replies\">\(thread.replies.map(article).joined())</div>"
            return "<div class=\"thread\">\(thread.first.map(article) ?? "<p class=\"empty\">이전 댓글에 달린 답글</p>")\(replies)</div>"
        }.joined()
        let html = """
        <!doctype html><html lang="ko"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src \(imageScheme): \(AvatarURL.scheme): data:; style-src '\(cssHash)'; style-src-attr 'unsafe-inline'">
        <style>\(css)</style></head><body>
        <h1 class="title">\(HTML.escape(issue.summary))</h1>
        <section>\(description)\(body(issue.description))<footer><a href="\(actionPrefix)issue">웹에서 본문 수정</a></footer></section>
        <h2 class="part">댓글 \(comments.total)</h2>\(older)\(list.isEmpty ? "<p class=\"empty\">댓글이 없습니다.</p>" : list)
        </body></html>
        """
        return Page(html: html, bodies: bodies)
    }

    /// Run by the app with `bodies` and `focus` (a comment ID or null) once the page has loaded.
    public static let fillScript = """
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
    document.querySelectorAll('.raw').forEach((place, index) => {
      const parsed = new DOMParser().parseFromString('<!doctype html><body>' + (bodies[index] ?? ''), 'text/html').body;
      clean(parsed);
      place.replaceChildren(...parsed.childNodes);
    });
    if (focus) document.getElementById('comment-' + focus)?.scrollIntoView({ block: 'center' });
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

    private static func format(_ date: Date?) -> String {
        date?.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "ko_KR"))) ?? ""
    }

    /// Sizes, gaps and colors as measured on Jira's issue page, with the values of Atlassian's design tokens.
    private static let css = """
    :root { color-scheme: light dark; --text: #292a2e; --subtle: #505258; --subtlest: #6b6e76; --link: #1868db; --surface: #ffffff;
      --border: #0b120e24; --grid: #dddee1; --head: #f0f1f2; --neutral: #0515240f; --input: #8c8f97; --brand: #1868db; --on-brand: #ffffff; --chosen: #e9f2fe;
      --s-neutral: #dddee1; --s-blue: #cfe1fd; --s-green: #baf3db; --s-yellow: #f5e989; --s-red: #ffd5d2; --s-purple: #eed7fc;
      --p-info: #e9f2fe; --p-note: #f8eefe; --p-success: #efffd6; --p-warning: #fff5db; --p-error: #ffeceb; }
    @media (prefers-color-scheme: dark) { :root { --text: #cecfd2; --subtle: #a9abaf; --subtlest: #96999e; --link: #669df1; --surface: #1f1f21;
      --border: #e3e4f21f; --grid: #4b4d51; --head: #303134; --neutral: #ceced912; --input: #7e8188; --brand: #669df1; --on-brand: #1f1f21; --chosen: #1c2b42;
      --s-neutral: #4b4d51; --s-blue: #123263; --s-green: #164b35; --s-yellow: #533f04; --s-red: #5d1f1a; --s-purple: #48245d;
      --p-info: #1c2b42; --p-note: #35243f; --p-success: #28311b; --p-warning: #3a2c1f; --p-error: #42221f; } }
    body { font: 14px/24px ui-sans-serif, -apple-system, sans-serif; color: var(--text); background: var(--surface); margin: 0; padding: 20px 24px 32px; overflow-wrap: anywhere; }
    a, a:visited { color: var(--link); text-decoration: none; } a:hover { text-decoration: underline; }
    strong, b { font-weight: 600; }
    p, ul, ol, blockquote, pre, .tasks, .panel, .decision, details, .files, .columns { margin: 12px 0 0; }
    h1, h2, h3, h4, h5, h6 { font-weight: 600; margin: 18px 0 0; } h3 + *, h4 + * { margin-top: 12px; }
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
    .table { overflow-x: auto; margin-top: 24px; } .table table { width: 100%; table-layout: fixed; }
    table { border-collapse: collapse; } .raw table { display: block; overflow-x: auto; margin-top: 24px; }
    th, td { border: 1px solid var(--grid); padding: 8px; text-align: left; vertical-align: top; min-width: 32px; box-sizing: border-box; } th { font-weight: 400; background: var(--head); }
    .numbered { counter-reset: row; } .numbered tr::before { content: ""; display: table-cell; width: 42px; border: 1px solid var(--grid); background: var(--head); padding: 8px; color: var(--subtlest); box-sizing: border-box; }
    .numbered tr:has(> td)::before { counter-increment: row; content: counter(row); }
    .tasks .tasks { margin: 4px 0 0 24px; } .task { display: flex; gap: 8px; } .task + .task { margin-top: 4px; } .task > div { min-width: 0; }
    .box { flex: none; width: 14px; height: 14px; margin-top: 5px; box-sizing: border-box; border: 1px solid var(--input); border-radius: 3px; position: relative; }
    .done .box { background: var(--brand); border-color: var(--brand); } .done .box::after { content: ""; position: absolute; left: 4px; top: 1px; width: 3px; height: 7px; border: solid var(--on-brand); border-width: 0 1.5px 1.5px 0; transform: rotate(45deg); }
    .panel, .decision { display: flex; gap: 12px; padding: 12px 16px; border-radius: 4px; background: var(--neutral); } .panel > div, .decision > div { flex: 1; min-width: 0; }
    .mark { flex: none; font-weight: 700; width: 16px; text-align: center; color: var(--subtle); }
    .info { background: var(--p-info); } .note { background: var(--p-note); } .success, .tip { background: var(--p-success); } .warning { background: var(--p-warning); } .error { background: var(--p-error); }
    .mention { color: var(--subtle); background: var(--neutral); border-radius: 20px; padding: 1px 4px 1px 3px; }
    .date { background: var(--neutral); border-radius: 4px; padding: 2px 4px; }
    .status { display: inline-block; font-size: 12px; line-height: 16px; font-weight: 500; padding: 0 4px; border-radius: 4px; color: var(--text); background: var(--s-neutral); vertical-align: 1px; }
    .status.blue { background: var(--s-blue); } .status.green { background: var(--s-green); } .status.yellow { background: var(--s-yellow); } .status.red { background: var(--s-red); } .status.purple { background: var(--s-purple); }
    .card .status { margin-left: 4px; } .card .icon { margin-right: 4px; }
    details { border: 1px solid var(--border); border-radius: 4px; padding: 8px 12px; } summary { cursor: default; } details > div { padding: 8px 0 4px 16px; }
    .columns { display: flex; gap: 24px; } .columns > div { min-width: 0; }
    img { max-width: 100%; height: auto; } figure img { display: block; border-radius: 4px; } figure { margin: 24px 0 0; max-width: 100%; } figure.center { margin-inline: auto; width: fit-content; }
    figure.end { margin-left: auto; } figure.left { float: left; margin-right: 24px; } figure.right { float: right; margin-left: 24px; } figcaption { text-align: center; color: var(--subtle); margin-top: 8px; }
    .files { display: flex; flex-wrap: wrap; gap: 8px; } .files img { max-height: 160px; border-radius: 4px; } .file { border: 1px solid var(--border); border-radius: 4px; padding: 1px 6px; }
    img.icon { width: 16px; height: 16px; vertical-align: -3px; }
    .part { font-size: 16px; line-height: 20px; margin: 32px 0 0; padding-top: 20px; border-top: 1px solid var(--border); clear: both; }
    .empty, time { color: var(--subtlest); } time { font-size: 12px; margin-left: 4px; font-variant-numeric: tabular-nums; }
    .title { margin: 0 0 20px; text-wrap: pretty; }
    .thread { padding: 12px 0; } .thread + .thread { border-top: 1px solid var(--border); } .thread > .empty { margin: 0; }
    .comment { padding: 4px 0; display: flow-root; } .replies { margin: 8px 0 0 8px; padding-left: 20px; border-left: 2px solid var(--border); } .replies .comment + .comment { margin-top: 8px; }
    .avatar { display: inline-block; width: 24px; height: 24px; margin-right: 8px; border-radius: 50%; vertical-align: middle; background: var(--neutral); color: var(--subtle); font-size: 12px; line-height: 24px; text-align: center; }
    footer { display: flex; gap: 16px; margin-top: 4px; font-size: 12px; } footer a { color: var(--subtle); text-decoration: none; } footer a:hover { text-decoration: underline; }
    .focus { margin: 0 -12px; padding: 8px 12px; background: var(--chosen); border-radius: 8px; }
    """
}
