import Foundation
import Observation

@MainActor @Observable
public final class AppModel {
    public enum Phase: Equatable { case starting, needsLogin, ready }

    /// What the detail side shows.
    public struct OpenIssue: Equatable {
        public let link: IssueLink
        public var issue: Issue?
        public var comments: CommentPage?
        public var focus: String?
        public var error: String?
        public var isLoading = true
    }

    public private(set) var phase = Phase.starting
    public private(set) var notices: [Notice] = []
    public private(set) var usesFallback = false
    public private(set) var hasMoreUnread = false
    public private(set) var listError: String?
    public private(set) var selectedID: Notice.ID?
    public private(set) var open: OpenIssue?
    /// What the search field says.
    public var query = ""
    /// Nil while nothing was searched for.
    public private(set) var hits: [Hit]?
    public private(set) var searchError: String?
    /// The query that `hits` or `searchError` answers.
    private var answered = ""
    /// The query has changed since, so what is there answers another one.
    public var isAwaitingHits: Bool { query != answered }
    /// Unsent comments, so switching issues loses nothing.
    private var drafts: [CommentSlot: String] = [:]
    private var sending: Set<CommentSlot> = []
    private var sendErrors: [CommentSlot: String] = [:]

    public private(set) var client: JiraClient?
    /// Called with the notices that arrived since the last look.
    @ObservationIgnored public var onNew: ([Notice]) -> Void = { _ in }

    @ObservationIgnored private var cloudID: String?
    @ObservationIgnored private var seen: [Notice.Source: Look] = [:]
    /// When each was marked read here; the server's list may lag behind for a while.
    @ObservationIgnored private var readHere: [Notice.ID: Date] = [:]
    /// Jira asked for silence until then.
    @ObservationIgnored private var quietUntil = Date.distantPast
    /// A banner clicked before the login was read from the Keychain.
    @ObservationIgnored private var pendingBanner: (id: Notice.ID, url: URL)?
    /// Opened from a banner before the inbox could be reached; marked read once it can.
    @ObservationIgnored private var pendingRead: Notice.ID?
    @ObservationIgnored private var projects: [String]?
    @ObservationIgnored private var running: (text: String, session: Int, task: Task<Void, Never>)?
    @ObservationIgnored private var isRefreshing = false
    /// Changes with every login, so an answer to an earlier one is dropped.
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var inboxFailures = 0
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var polling: Task<Void, Never>?
    static let interval: TimeInterval = 60
    static let readLag: TimeInterval = 180
    static let seenLimit = 2000

    /// Where a comment belongs. With the account in it, one account's text never reaches another's issue.
    private struct CommentSlot: Hashable {
        let account: String
        let key: String
    }

    private struct Look {
        var ids: Set<Notice.ID>
        var oldest: Date
    }

    public init() {}

    public var unreadCount: Int { notices.count { !$0.isRead } }
    /// Nil when nothing is unread, or when only the search works and nobody knows.
    public var unreadText: String? {
        hasMoreUnread ? "\(max(unreadCount, 1))+" : unreadCount > 0 ? "\(unreadCount)" : nil
    }
    public var selected: Notice? { notices.first { $0.id == selectedID } }

    // MARK: Session

    public func requireLogin() { stop(); phase = .needsLogin }

    public func connect(_ client: JiraClient) {
        stop()
        self.client = client
        session += 1; inboxFailures = 0; isRefreshing = false
        cloudID = nil; seen = [:]; readHere = [:]; quietUntil = .distantPast; pendingRead = nil
        notices = []; selectedID = nil; open = nil
        query = ""; hits = nil; searchError = nil; answered = ""; projects = nil
        listError = nil; usesFallback = false; hasMoreUnread = false
        phase = .ready
        if let banner = pendingBanner { pendingBanner = nil; openBanner(banner.id, url: banner.url) }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = await self?.refresh() else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    private func stop() { polling?.cancel(); loading?.cancel() }

    // MARK: List

    /// Reads the list once. Returns how long to wait before the next look, or nil when only a new login helps.
    @discardableResult
    public func refresh() async -> TimeInterval? {
        guard let client else { return nil }
        guard !isRefreshing else { return Self.interval }
        let quiet = quietUntil.timeIntervalSinceNow
        guard quiet <= 0 else { return quiet }
        isRefreshing = true
        let session = session
        defer { if session == self.session { isRefreshing = false } }
        do {
            guard let inbox = try await load(client, session: session), session == self.session else { return nil }
            show(inbox.0, fallback: inbox.fallback)
            listError = nil
        } catch JiraError.unauthorized {
            guard session == self.session else { return nil }
            phase = .needsLogin
            listError = JiraError.unauthorized.localizedDescription
            return nil
        } catch JiraError.rateLimited(let wait) {
            guard session == self.session else { return nil }
            quietUntil = Date.now.addingTimeInterval(wait)
            listError = JiraError.rateLimited(retryAfter: wait).localizedDescription
            return max(wait, Self.interval)
        } catch is CancellationError {
        } catch {
            guard session == self.session else { return nil }
            listError = error.localizedDescription
        }
        return Self.interval
    }

    /// Nil when another login took over meanwhile.
    private func load(_ client: JiraClient, session: Int) async throws -> (Inbox, fallback: Bool)? {
        do {
            let id = if let cloudID { cloudID } else { try await client.cloudID() }
            guard session == self.session else { return nil }
            cloudID = id
            let inbox = try await client.inbox(cloudID: id)
            guard session == self.session else { return nil }
            inboxFailures = 0
            return (inbox, false)
        } catch let error as JiraError {
            guard session == self.session else { return nil }
            switch error {
            // The inbox API is undocumented: an answer we can't use means "try the search".
            case .api, .badResponse, .forbidden, .notFound, .server:
                inboxFailures += 1
                // One bad minute doesn't replace a list that is already there.
                guard inboxFailures > 1 || notices.isEmpty else { throw error }
                return (Inbox(notices: try await client.recentIssues(), hasMoreUnread: false), true)
            default: throw error
            }
        }
    }

    private func show(_ inbox: Inbox, fallback: Bool) {
        let items = inbox.notices
        let source: Notice.Source = fallback ? .search : .inbox
        let last = seen[source]
        let ids = Set(items.map(\.id)), known = last?.ids ?? []
        seen[source] = Look(ids: known.count < Self.seenLimit ? known.union(ids) : ids, oldest: items.compactMap(\.date).min() ?? .distantPast)
        // The first look at a source only sets the starting point. Later, one older than all of the last look
        // isn't news: it moved up into the list because others were read.
        let fresh = last.map { last in
            items.filter { !last.ids.contains($0.id) && (fallback || !$0.isRead) && ($0.date ?? .now) >= last.oldest }
        } ?? []
        let expired = Date.now.addingTimeInterval(-Self.readLag)
        let confirmed = Set(items.filter(\.isRead).map(\.id))
        readHere = readHere.filter { $0.value > expired && !confirmed.contains($0.key) }
        notices = items.map { item in
            var item = item
            if readHere[item.id] != nil { item.isRead = true }
            return item
        }
        hasMoreUnread = inbox.hasMoreUnread
        usesFallback = fallback
        if !fallback, let id = pendingRead { pendingRead = nil; Task { await markRead(id) } }
        if !fresh.isEmpty { onNew(fresh) }
    }

    // MARK: Reading

    public func select(_ id: Notice.ID?) {
        selectedID = id
        guard let notice = selected else { return }
        if let link = notice.issue { openIssue(link) } else { loading?.cancel(); open = nil }
        Task { await markRead(notice.id) }
    }

    /// Opens what a banner was about, also when it has left the list or the app has just started.
    public func openBanner(_ id: Notice.ID, url: URL) {
        guard phase == .ready, let client else { pendingBanner = (id, url); return }
        if notices.contains(where: { $0.id == id }) { return select(id) }
        guard let link = client.site.issueLink(url) else { return }
        openIssue(link)
        if cloudID == nil { pendingRead = id } else { Task { await markRead(id) } }
    }

    public func markRead(_ id: Notice.ID) async {
        guard let client, let cloudID, !id.hasPrefix(Notice.searchPrefix) else { return }
        // One that a banner opened may not be in the list.
        if let index = notices.firstIndex(where: { $0.id == id }) {
            guard !notices[index].isRead else { return }
            notices[index].isRead = true
        }
        let session = session
        readHere[id] = .now
        do {
            try await client.markRead([id], cloudID: cloudID)
            // The visible ones are done; bring in the rest.
            if session == self.session, hasMoreUnread, unreadCount == 0 { await refresh() }
        } catch {
            guard session == self.session else { return }
            readHere[id] = nil
            if let index = notices.firstIndex(where: { $0.id == id }) { notices[index].isRead = false }
            listError = "읽음으로 바꾸지 못했습니다. \(error.localizedDescription)"
        }
    }

    public func openIssue(_ link: IssueLink) {
        // Following a link leaves the notice, so the list doesn't point at another issue than the one shown.
        if selected?.issue?.key != link.key { selectedID = nil }
        open = OpenIssue(link: link, focus: link.commentID)
        reloadIssue()
    }

    public func reloadIssue() {
        loading?.cancel()
        guard let link = open?.link, let client else { return }
        open?.isLoading = true
        loading = Task {
            do {
                async let issue = client.issue(link.key)
                async let comments = client.comments(link.key)
                let loaded = try await (issue, comments)
                guard !Task.isCancelled, open?.link == link else { return }
                open?.issue = loaded.0; open?.comments = loaded.1; open?.error = nil; open?.isLoading = false
            } catch {
                guard !Task.isCancelled, open?.link == link else { return }
                open?.error = error.localizedDescription; open?.isLoading = false
            }
        }
    }

    // MARK: Search

    /// Looks for `query`. An answer that comes after the query has changed is dropped, and asking again
    /// while the same search runs waits for that one.
    public func search() async {
        let text = query, session = session
        if let running, running.text == text, running.session == session { return await running.task.value }
        let task = Task { await look(for: text, session: session) }
        running = (text, session, task)
        await task.value
        if running?.task == task { running = nil }
    }

    private func look(for text: String, session: Int) async {
        guard let client, !text.allSatisfy(\.isWhitespace) else {
            hits = nil; searchError = nil; answered = text
            return
        }
        func isCurrent() -> Bool { text == query && session == self.session }
        do {
            let wanted = typedLink(text)?.key ?? text
            if projects == nil, IssueQuery.isNumber(wanted) {
                let keys = try await client.projectKeys()
                guard session == self.session else { return }
                projects = keys
            }
            let found = try await client.search(wanted, projects: projects ?? [])
            guard isCurrent() else { return }
            hits = found; searchError = nil; answered = text
        } catch is CancellationError {
        } catch {
            guard isCurrent() else { return }
            hits = nil; searchError = error.localizedDescription; answered = text
        }
    }

    /// The issue that was typed as a key or pasted as a link.
    private func typedLink(_ text: String) -> IssueLink? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(string: trimmed).flatMap { client?.site.issueLink($0) } ?? IssueQuery.key(trimmed).map { IssueLink(key: $0) }
    }

    /// Return in the search field: goes to the issue typed or pasted, or else to the first one found.
    public func goToQuery() async {
        let text = query
        if let link = typedLink(text) { return openIssue(link) }
        let shown = open?.link
        // What is listed already is what the user sees as the first one.
        if isAwaitingHits || hits == nil { await search() }
        // Unless another issue was opened meanwhile.
        if text == query, open?.link == shown, let hit = hits?.first { openIssue(IssueLink(key: hit.key)) }
    }

    // MARK: Writing

    private func slot(_ key: String) -> CommentSlot { CommentSlot(account: client?.account ?? "", key: key) }

    public func draft(_ key: String) -> String { drafts[slot(key)] ?? "" }
    public func setDraft(_ text: String, for key: String) { drafts[slot(key)] = text.isEmpty ? nil : text }
    public func isSending(_ key: String) -> Bool { sending.contains(slot(key)) }
    public func sendError(_ key: String) -> String? { sendErrors[slot(key)] }
    public func canSend(_ key: String) -> Bool { !isSending(key) && !draft(key).allSatisfy(\.isWhitespace) }

    public func sendComment(to key: String) async {
        guard canSend(key), let client else { return }
        let slot = slot(key), text = draft(key)
        sending.insert(slot)
        sendErrors[slot] = nil
        defer { sending.remove(slot) }
        do {
            let id = try await client.addComment(text, to: key)
            // Text typed while it was being sent stays.
            if drafts[slot] == text { drafts[slot] = nil }
            if self.client?.account == slot.account, open?.link.key == key { open?.focus = id; reloadIssue() }
        } catch {
            sendErrors[slot] = error.localizedDescription
        }
    }
}
