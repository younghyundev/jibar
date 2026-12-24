import JiraCore
import SwiftUI
import WebKit

/// Shows an issue page. The page itself can't run scripts, load remote content or navigate.
struct IssueWebView: NSViewRepresentable {
    let page: IssuePage.Page
    let focus: String?
    let client: JiraClient
    let zoom: Double
    let openIssue: (IssueLink) -> Void
    let act: (IssuePage.Action) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(context.coordinator, forURLScheme: IssuePage.imageScheme)
        configuration.setURLSchemeHandler(context.coordinator, forURLScheme: AvatarURL.scheme)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.underPageBackgroundColor = .textBackgroundColor
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if view.pageZoom != zoom { view.pageZoom = zoom }
        guard coordinator.shown != page else { return }
        coordinator.shown = page
        coordinator.failed = false
        view.loadHTMLString(page.html, baseURL: client.site.url)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
        var parent: IssueWebView?
        var shown: IssuePage.Page?
        /// The page couldn't be filled, and a note stands in for it.
        var failed = false
        private var images: [ObjectIdentifier: Task<Void, Never>] = [:]

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated else {
                return action.navigationType == .other && action.request.url == parent?.client.site.url ? .allow : .cancel
            }
            if let url = action.request.url {
                if let action = IssuePage.action(url) { parent?.act(action) } else if let link = parent?.client.site.issueLink(url) { parent?.openIssue(link) } else { openInBrowser(url) }
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let shown, !failed, let parent else { return }
            let arguments: [String: Any] = ["bodies": shown.bodies, "focus": parent.focus ?? NSNull()]
            webView.callAsyncJavaScript(IssuePage.fillScript, arguments: arguments, in: nil, in: .defaultClient) { [weak self] result in
                guard case .failure = result, self?.shown == shown else { return }
                self?.failed = true
                webView.loadHTMLString("<p>본문을 표시하지 못했습니다. 브라우저에서 열어 보세요.</p>", baseURL: parent.client.site.url)
            }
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
