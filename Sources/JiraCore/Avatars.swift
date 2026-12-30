import Foundation

/// Profile pictures. They lie on public hosts and are fetched without the token.
public enum AvatarURL {
    public static let scheme = "jira-avatar"

    /// Nil unless it is one of the hosts Atlassian keeps pictures on.
    static func make(_ text: String?) -> URL? { text.flatMap { URL(string: $0) }.flatMap(allowed) }

    private static func allowed(_ url: URL) -> URL? {
        guard url.scheme == "https", url.user() == nil, url.port == nil, let host = url.host()?.lowercased(),
              host == "secure.gravatar.com" || host.hasSuffix(".atl-paas.net") else { return nil }
        return url
    }

    /// Gravatar sends on to WordPress's image servers for the picture of someone who has none.
    public static func mayRedirect(to url: URL) -> Bool { allowed(url) != nil || url.scheme == "https" && url.host()?.wholeMatch(of: /i[0-3]\.wp\.com/) != nil }

    /// The same picture for a place where the usual one would blur. Gravatar sends a large one anyway.
    public static func large(_ url: URL) -> URL {
        guard url.host()?.lowercased().hasSuffix(".atl-paas.net") == true, url.lastPathComponent == "48" else { return url }
        return url.deletingLastPathComponent().appending(path: "128")
    }

    /// How the issue page names a picture, so that the app fetches it.
    static func onPage(_ url: URL) -> String? { change(url, to: scheme)?.absoluteString }

    /// The real address of a picture the page asks for.
    public static func real(_ pageURL: URL) -> URL? { pageURL.scheme == scheme ? change(pageURL, to: "https").flatMap(allowed) : nil }

    private static func change(_ url: URL, to scheme: String) -> URL? {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = scheme
        return components?.url
    }
}
