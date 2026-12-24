import CryptoKit
import Foundation

/// The HTML page that shows an issue's description and comments. Colleagues write the bodies, so they
/// aren't part of the page's own HTML: the app parses each on its own and puts what `fillScript` lets
/// through into its place. One body can't swallow, cover or imitate another. The page runs no scripts
/// and loads nothing but this site's images, which the app fetches with the token.
public enum IssuePage {
    public static let imageScheme = "jira-image"

    public struct Page: Equatable, Sendable {
        public let html: String
        /// For `fillScript`, in the order of the page's `.body` elements.
        public let bodies: [String]
    }

    public static func page(issue: Issue, comments: CommentPage, focus: String?, site: Site) -> Page {
        let bodies = ([issue.descriptionHTML] + comments.comments.map(\.html)).map { prepare($0, site: site) }
        let description = issue.descriptionHTML.isEmpty ? "<p class=\"empty\">설명이 없습니다.</p>" : ""
        let older = comments.olderCount > 0
            ? "<p class=\"empty\">이전 댓글 \(comments.olderCount)개는 브라우저에서 볼 수 있습니다.</p>" : ""
        let list = comments.comments.map { comment in
            """
            <article id="comment-\(escape(comment.id))" class="comment\(comment.id == focus ? " focus" : "")">
            <header><b>\(escape(comment.author))</b> <time>\(escape(format(comment.created)))\(comment.edited ? " · 수정됨" : "")</time></header>
            <div class="body"></div>
            </article>
            """
        }.joined()
        let html = """
        <!doctype html><html lang="ko"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src \(imageScheme): data:; style-src '\(cssHash)'">
        <style>\(css)</style></head><body>
        <section>\(description)<div class="body"></div></section>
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
    document.querySelectorAll('.body').forEach((place, index) => {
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

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func format(_ date: Date?) -> String {
        date?.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "ko_KR"))) ?? ""
    }

    private static let css = """
    :root { color-scheme: light dark; --text: #1d1d1f; --second: #5c5c61; --line: rgb(0 0 0 / .1); --soft: rgb(0 0 0 / .045); --link: #0b62c4; }
    @media (prefers-color-scheme: dark) { :root { --text: #ededed; --second: #a1a1a6; --line: rgb(255 255 255 / .1); --soft: rgb(255 255 255 / .06); --link: #6cb0f5; } }
    body { font: 14px/1.65 -apple-system, sans-serif; color: var(--text); margin: 0; padding: 20px 24px 32px; word-break: keep-all; overflow-wrap: anywhere; }
    a, a:visited { color: var(--link); text-decoration: none; } a:hover { text-decoration: underline; }
    img { max-width: 100%; height: auto; border-radius: 4px; }
    h1, h2, h3, h4 { font-weight: 600; line-height: 1.4; margin: 24px 0 8px; } .body > :first-child { margin-top: 0; } .comment .body { margin-top: 4px; }
    h1 { font-size: 18px; } h2 { font-size: 16px; } h3, h4 { font-size: 14px; }
    p { margin: 8px 0; } ul, ol { padding-left: 24px; margin: 8px 0; } li { margin: 4px 0; }
    pre, tt, code { font: 12px/1.6 ui-monospace, monospace; background: var(--soft); border-radius: 4px; }
    tt, code { padding: 2px 4px; } pre { padding: 12px; overflow-x: auto; border-radius: 8px; } pre * { background: none; padding: 0; }
    table { border-collapse: collapse; display: block; overflow-x: auto; margin: 12px 0; }
    th, td { border: 1px solid var(--line); padding: 4px 8px; text-align: left; vertical-align: top; } th { font-weight: 600; background: var(--soft); }
    blockquote { margin: 8px 0; padding-left: 12px; border-left: 2px solid var(--line); color: var(--second); }
    .part { margin: 32px 0 0; padding-top: 20px; border-top: 1px solid var(--line); }
    .empty, time { color: var(--second); } time { font-size: 12px; margin-left: 4px; font-variant-numeric: tabular-nums; }
    .comment { padding: 12px 0; } .comment + .comment { border-top: 1px solid var(--line); } b, strong { font-weight: 600; }
    .focus { margin: 0 -12px; padding: 12px; background: var(--soft); border-color: transparent; border-radius: 8px; }
    .comment.focus + .comment { border-color: transparent; }
    img.icon { width: 16px; height: 16px; vertical-align: -3px; border-radius: 0; }
    """
}
