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
        /// The issues below it; nil while they are looked for.
        public var children: [Hit]?
        public var focus: String?
        /// Who reacted, by the comment's ID. Empty also when that can't be found out.
        public var reactors: [String: [Reactor]] = [:]
        /// Of the issues below and those linked, by key. Lacks those it can't be found out of.
        public var assignees: [String: Assigned] = [:]
        public var error: Trouble?
        public var isLoading = true
    }

    /// The comment a draft answers.
    public struct Reply: Equatable, Sendable {
        /// Starts the thread; Jira has no replies to replies.
        let parentID: String
        public let author: String
        public let avatar: URL?
    }

    public enum Tab: String, Sendable { case notices, work }

    public private(set) var phase = Phase.starting { didSet { if phase != .starting { waiting.forEach { $0.resume() }; waiting = [] } } }
    /// What was asked for before the login was read from the Keychain.
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    public private(set) var notices: [Notice] = []
    public private(set) var usesFallback = false
    public private(set) var hasMoreUnread = false
    public private(set) var listError: Trouble?
    /// Whether a list has come at all since the login: an empty one means nothing before that.
    public private(set) var hasLooked = false
    public private(set) var selectedID: Notice.ID?
    public private(set) var open: OpenIssue?
    public var tab = Tab.notices
    /// Where going back and forward leads, nearest last.
    private var past: [IssueLink] = []
    private var future: [IssueLink] = []
    public var canGoBack: Bool { !past.isEmpty }
    public var canGoForward: Bool { !future.isEmpty }
    private var recent: Recents?
    /// The issues opened last, newest first, without a status.
    public var recents: [Hit] { recent?.issues ?? [] }
    @ObservationIgnored private let defaults: UserDefaults?
    /// My issues that aren't done. Nil before the first look.
    public private(set) var work: [Hit]?
    public private(set) var workError: Trouble?
    /// What the issues of the inbox are like, by key, as far as it was looked up.
    private(set) var issues: [String: Hit] = [:]
    /// The one that is open is known best.
    public func issue(_ key: String) -> Hit? {
        guard let shown = open?.issue, shown.key == key else { return issues[key] }
        return hit(shown)
    }
    /// Counts what is asked about issues, so that a late answer doesn't replace a newer one.
    @ObservationIgnored private var asks = 0
    @ObservationIgnored private var newest: [String: Int] = [:]
    private func ask() -> Int { asks += 1; return asks }
    private func learn(_ hit: Hit?, about key: String, from ask: Int) {
        guard ask > newest[key] ?? 0 else { return }
        newest[key] = ask; issues[key] = hit
    }
    private func hit(_ shown: Issue) -> Hit {
        Hit(key: shown.key, summary: shown.summary, type: shown.type, status: shown.status, statusCategory: shown.statusCategory, updated: shown.updated, due: shown.details.due,
            parent: shown.details.parent.map { Hit.Parent(key: $0.key, summary: $0.summary, status: $0.status, statusCategory: $0.statusCategory) })
    }
    public var workGroups: [StatusGroup] { StatusGroup.groups(work ?? []) }
    public var workFamilies: [WorkFamily] { WorkFamily.families(work ?? []) }
    /// How many of my issues are under way, once that is known.
    public var underWay: Int? { work?.count { $0.statusCategory == "indeterminate" } }
    /// What the search field says.
    public var query = ""
    /// Nil while nothing was searched for.
    public private(set) var hits: [Hit]?
    public private(set) var searchError: Trouble?
    /// The query that `hits` or `searchError` answers.
    private var answered = ""
    /// The query has changed since, so what is there answers another one.
    public var isAwaitingHits: Bool { query != answered }
    /// Unsent comments, so switching issues loses nothing.
    private var drafts: [CommentSlot: Draft] = [:]
    private var images: [CommentSlot: [DraftImage]] = [:]
    /// How much of each image has gone, from 0 to 1, while a comment is sent.
    public private(set) var uploaded: [DraftImage.ID: Double] = [:]
    private var pending: [ImagePlace: CommentSlot] = [:]
    @ObservationIgnored private var titles: [CommentSlot: TitleDraft] = [:]
    private var sending: Set<CommentSlot> = []
    private var sendErrors: [CommentSlot: String] = [:]
    private var replies: [CommentSlot: Reply] = [:]
    /// Written in banners, by the issue's new comment.
    private var unsent: [CommentSlot: [Unsent]] = [:]
    private var edits: [CommentSlot: Edit] = [:]
    private var editErrors: [CommentSlot: String] = [:]

    public private(set) var client: JiraClient?
    /// Called with the notices that arrived since the last look.
    @ObservationIgnored public var onNew: ([Notice]) -> Void = { _ in }

    /// Observed: `canMarkAll` looks at it first.
    private var cloudID: String?
    @ObservationIgnored private var seen: [Notice.Source: Look] = [:]
    /// When each was marked read here; the server's list may lag behind for a while.
    @ObservationIgnored private var readHere: [Notice.ID: Date] = [:]
    /// What updates changed, as far as it was looked up; empty when the history doesn't tell.
    @ObservationIgnored private var changes: [Notice.ID: (history: String?, changes: [Change])] = [:]
    @ObservationIgnored private var noHistoryUntil = Date.distantPast
    /// Jira asked for silence until then.
    @ObservationIgnored private var quietUntil = Date.distantPast
    /// A banner clicked before the login was read from the Keychain.
    @ObservationIgnored private var pendingBanner: (id: Notice.ID, url: URL, account: String?)?
    /// Seen to in a banner before the inbox could be reached; marked read once it can.
    @ObservationIgnored private var pendingRead: [Notice.ID] = []
    @ObservationIgnored private var projects: [String]?
    @ObservationIgnored private var running: (text: String, session: Int, task: Task<Void, Never>)?
    /// Counts the searches: only the last one's answer is shown, also where an older one asked for the same.
    @ObservationIgnored private var searches = 0
    public private(set) var isRefreshing = false
    /// Look once more after the look that is under way.
    @ObservationIgnored private var isBehind = false
    public private(set) var isLoadingWork = false
    public private(set) var isMarkingAll = false
    @ObservationIgnored private var looksAgain = false
    @ObservationIgnored private var labels: [String]?
    @ObservationIgnored private var linkTypes: [LinkType]?
    /// How many links are being added or removed.
    @ObservationIgnored private var linking = 0
    /// Changes with every login, so an answer to an earlier one is dropped.
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var inboxFailures = 0
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var reacting: Task<Void, Never>?
    @ObservationIgnored private var assigning: Task<Void, Never>?
    /// Whose profile stands beside the open issue.
    public private(set) var profile: Profile?
    /// The version that stands there instead.
    public private(set) var version: FixVersion?
    private var versionWork: [String: VersionWork] = [:]
    @ObservationIgnored private var versionLooks: [String: Date] = [:]
    @ObservationIgnored private var versionLoads: [String: Task<Void, Never>] = [:]
    /// Issues changed here a moment ago, as Jira had them then: its search takes a while to know.
    private var justChanged: [String: (issue: Issue, at: Date)] = [:]
    /// Something stands in the place of the open issue's details.
    public var hasAside: Bool { profile != nil || version != nil || log != nil }
    /// What was changed in the open issue, while that is asked for.
    public private(set) var log: IssueLog?
    @ObservationIgnored private var logging: Task<Void, Never>?
    /// How the issue was when its changes were read.
    @ObservationIgnored private var logged: Date?
    /// The title is being written on the page, which then isn't changed under it.
    @ObservationIgnored public var isWritingTitle = false
    @ObservationIgnored private var profiling: Task<Void, Never>?
    /// Those who were looked up, as comments only mention them.
    private var lookedUp: [String: Colleague] = [:]
    /// Accounts Jira doesn't know, or not any more.
    @ObservationIgnored private var unknown: Set<String> = []
    @ObservationIgnored private var naming: Task<Void, Never>?
    /// Whom `naming` asks for.
    @ObservationIgnored private var beingNamed: Set<String> = []
    @ObservationIgnored private var previews: [String: (date: Date, preview: IssuePreview?)] = [:]
    /// Those on their way: the pointer may come back before the answer does.
    @ObservationIgnored private var previewing: [String: Task<IssuePreview?, Never>] = [:]
    /// Goes up when the page should go to `open.focus`, also when it was there before.
    public private(set) var visits = 0
    @ObservationIgnored private var polling: Task<Void, Never>?
    /// How long after a look at the inbox the next one comes. A change looks at once.
    public var interval: TimeInterval = AppModel.shortest { didSet { if interval != oldValue { looksSoon = true; pause?.cancel() } } }
    public static let shortest: TimeInterval = 60
    @ObservationIgnored private var pause: Task<Void, Never>?
    /// Don't wait after what is being read just now.
    @ObservationIgnored private var looksSoon = false
    /// When the list was last read, not only asked for.
    public private(set) var lastLook = Date.distantPast
    /// The issues that were asked about since that look.
    @ObservationIgnored private var asked: (look: Date, keys: Set<String>) = (.distantPast, [])
    @ObservationIgnored private var fresh: Task<Void, Never>?
    static let readLag: TimeInterval = 180
    static let historyLag: TimeInterval = 120
    static let historyPause: TimeInterval = 300
    static let seenLimit = 2000
    static let pastLimit = 50

    /// Where a comment belongs. With the account in it, one account's text never reaches another's issue.
    private struct CommentSlot: Hashable {
        let account: String
        let key: String
        /// The comment being changed; nil for a new one.
        var comment: String?
    }

    private struct Look {
        var ids: Set<Notice.ID>
        var oldest: Date
    }

    /// `defaults` keeps the recent issues; without it they are forgotten at the end.
    public init(defaults: UserDefaults? = nil) { self.defaults = defaults }

    public var unreadCount: Int { notices.count { !$0.isRead } }
    /// Nil when nothing is unread, or when only the search works and nobody knows.
    public var unreadText: String? {
        hasMoreUnread ? "\(max(unreadCount, 1))+" : unreadCount > 0 ? "\(unreadCount)" : nil
    }
    public var selected: Notice? { notices.first { $0.id == selectedID } }

    /// The account's ID, to tell one's own comments.
    public private(set) var me: String?
    /// The comment being changed in each issue, by the slot of its new comment.
    private var editing: [CommentSlot: String] = [:]
    /// When each comment being changed was last changed before.
    @ObservationIgnored private var editedSince: [CommentSlot: String?] = [:]
    private var deleting: Set<CommentSlot> = []
    @ObservationIgnored private var wantsFocus = false

    // MARK: Session

    public func requireLogin() { stop(); phase = .needsLogin }

    public func connect(_ client: JiraClient) {
        stop()
        self.client = client
        session += 1; inboxFailures = 0; isRefreshing = false; isLoadingWork = false; isMarkingAll = false
        cloudID = nil; seen = [:]; readHere = [:]; changes = [:]; noHistoryUntil = .distantPast; quietUntil = .distantPast; pendingRead = []
        notices = []; selectedID = nil; open = nil; past = []; future = []; closeAside(); naming?.cancel(); lookedUp = [:]; unknown = []; previews = [:]; versionWork = [:]; versionLooks = [:]; versionLoads.values.forEach { $0.cancel() }; versionLoads = [:]; justChanged = [:]
        recent = Recents(account: client.account, defaults: defaults)
        query = ""; hits = nil; searchError = nil; answered = ""; projects = nil
        work = nil; workError = nil; labels = nil; linkTypes = nil; me = nil; issues = [:]; lastLook = .distantPast; asked = (.distantPast, [])
        listError = nil; usesFallback = false; hasMoreUnread = false; hasLooked = false
        phase = .ready
        if let banner = pendingBanner { pendingBanner = nil; openBanner(banner.id, url: banner.url, account: banner.account) }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                self?.looksSoon = false
                guard let wait = await self?.refresh() else { return }
                // To tell whom a comment mentions, before the first banner.
                await self?.learnAccount()
                // Kept fresh once someone has looked at it.
                if self?.work != nil || self?.workError != nil { await self?.refreshWork() }
                await self?.catchUp()
                guard !Task.isCancelled else { return }
                await self?.rest(wait)
            }
        }
    }

    /// Whether someone can see the open issue now. Else it isn't kept up to date.
    @ObservationIgnored public var isIssueInSight: () -> Bool = { false }
    /// When the open issue was last read.
    @ObservationIgnored var issueLook = Date.distantPast

    /// Reads the open issue again without a word: what others write appears while it is looked at. Not while it is changed here.
    public func catchUp() async {
        func isFree() -> Bool { edits.isEmpty && sending.isEmpty && deleting.isEmpty && linking == 0 && !isWritingTitle && open?.isLoading == false }
        guard phase == .ready, quietUntil <= .now, isFree(), Date.now.timeIntervalSince(issueLook) > Self.shortest / 2, isIssueInSight() else { return }
        // What couldn't be read is asked for in full.
        guard open?.error == nil, let client, let link = open?.link, let issue = open?.issue, let comments = open?.comments else { return reloadIssue(isAsked: false) }
        let look = Date.now, session = session, ask = ask()
        issueLook = look
        do {
            async let laterComments = client.comments(link.key)
            let later = try await client.issue(link.key), page = try await laterComments
            let children = later.details.hasChildrenElsewhere ? try await client.children(of: later.key) : later.details.children
            // Whoever read or changed it meanwhile knows better.
            guard session == self.session, issueLook == look, isFree(), var now = open, now.link == link, now.issue == issue, now.comments == comments else { return }
            now.issue = later; now.comments = page; now.children = children
            if now != open { open = now }
            learn(hit(later), about: later.key, from: ask)
            reacting?.cancel(); assigning?.cancel()
            showReactors(on: link); showAssignees(on: link); lookUpPeople(); lookAtVersions()
        } catch {
            // It stays as it was. The next look may do better.
            if session == self.session { wait(asAskedIn: error) }
        }
    }

    private func rest(_ wait: TimeInterval) async {
        guard !looksSoon else { return }
        let pause = Task<Void, Never> { try? await Task.sleep(for: .seconds(wait)) }
        self.pause = pause
        await pause.value
    }

    private func stop() { polling?.cancel(); pause?.cancel(); loading?.cancel(); reacting?.cancel(); assigning?.cancel(); versionLoads.values.forEach { $0.cancel() }; profiling?.cancel(); logging?.cancel(); naming?.cancel(); previewing.values.forEach { $0.cancel() }; previewing = [:] }

    // MARK: List

    /// Reads the list once. Returns how long to wait before the next look, or nil when only a new login helps.
    @discardableResult
    public func refresh() async -> TimeInterval? {
        guard let client else { return nil }
        guard !isRefreshing else { return interval }
        let quiet = quietUntil.timeIntervalSinceNow
        guard quiet <= 0 else { return quiet }
        isRefreshing = true; isBehind = false
        let session = session
        defer { if session == self.session { isRefreshing = false } }
        do {
            guard let inbox = try await load(client, session: session), session == self.session else { return nil }
            let fresh = show(inbox.0, fallback: inbox.fallback)
            lastLook = .now
            listError = nil
            await lookUpChanges(client)
            guard session == self.session else { return nil }
            announce(fresh, fallback: inbox.fallback)
            // The last unread ones were read while their changes were looked up.
            if isBehind { isRefreshing = false; return await refresh() }
        } catch JiraError.unauthorized {
            guard session == self.session else { return nil }
            phase = .needsLogin
            listError = Trouble(JiraError.unauthorized)
            return nil
        } catch JiraError.rateLimited(let wait) {
            guard session == self.session else { return nil }
            quietUntil = Date.now.addingTimeInterval(wait)
            listError = Trouble(JiraError.rateLimited(retryAfter: wait))
            return max(wait, interval)
        } catch is CancellationError {
        } catch {
            guard session == self.session else { return nil }
            listError = Trouble(error)
        }
        return interval
    }

    /// For whoever sees only that a list could not be read: it shows that it is asked again.
    public func refreshAgain() async {
        // Not while Jira wants silence: then nothing is asked, and the error still says so.
        if !hasLooked, !isRefreshing, quietUntil <= .now { listError = nil }
        await refresh()
    }

    public func refreshWorkAgain() async {
        if work == nil { workError = nil }
        await refreshWork()
    }

    /// For someone who comes to look at the lists, which may be as old as `interval`. Comes back once the inbox
    /// was read, also when someone else had asked.
    public func refreshIfOld() async {
        if let fresh { return await fresh.value }
        guard phase == .ready, Date.now.timeIntervalSince(lastLook) > Self.shortest else { return }
        if work != nil || workError != nil { Task { await refreshWork() } }
        // On its own: the view that asked may close before the answer.
        let look = Task<Void, Never> { await refresh() }
        fresh = look
        await look.value
        fresh = nil
    }

    /// Looks up what the issues of these notices are like now. What was known stays when that fails.
    /// Asks once for each issue until the list is read again, however many windows show it.
    public func lookUpIssues(_ groups: [NoticeGroup]) async {
        if asked.look != lastLook { asked = (lastLook, []) }
        let keys = groups.compactMap(\.key).filter { !asked.keys.contains($0) }
        guard let client, phase == .ready, !keys.isEmpty, quietUntil <= .now else { return }
        asked.keys.formUnion(keys)
        let session = session, look = lastLook, ask = ask()
        // On its own: the window that asked may close while another waits for this.
        await Task {
            do {
                let found = try await client.issues(keys)
                guard session == self.session else { return }
                // One that isn't there any more, or not for me, must not go on as it was.
                for key in keys { learn(found.first { $0.key == key }, about: key, from: ask) }
            } catch {
                // Only the state is missing then. Whoever looks next may ask again.
                guard session == self.session else { return }
                if asked.look == look { asked.keys.subtract(keys) }
                if case JiraError.rateLimited(let wait) = error { quietUntil = Date.now.addingTimeInterval(wait) }
            }
        }.value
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

    /// Asks what the updates in the list changed, once for each. Without an answer they stay as Jira worded them.
    private func lookUpChanges(_ client: JiraClient) async {
        let unknown = notices.filter { $0.tellsNoChange && changes[$0.id] == nil }
        let keys = Set(unknown.compactMap(\.issue?.key))
        guard !keys.isEmpty, quietUntil <= .now, noHistoryUntil <= .now else { return }
        let session = session
        do {
            let histories = try await client.histories(keys.sorted())
            guard session == self.session else { return }
            // What one of them was told to be about is not what another is about.
            let taken = Set(changes.values.compactMap(\.history))
            var found: [Notice.ID: IssueHistory] = [:]
            for key in keys {
                let free = (histories[key] ?? []).filter { !taken.contains($0.id) }
                found.merge(IssueHistory.matches(for: unknown.filter { $0.issue?.key == key }, in: free)) { first, _ in first }
            }
            for notice in unknown {
                // The history of a change just made may still be on its way.
                if found[notice.id] == nil, let date = notice.date, Date.now.timeIntervalSince(date) < Self.historyLag { continue }
                changes[notice.id] = (found[notice.id]?.id, found[notice.id]?.changes ?? [])
            }
            notices = notices.map(told)
        } catch is CancellationError {
        } catch {
            guard session == self.session else { return }
            // Banners wait for the answer, so not at every look when none comes.
            noHistoryUntil = Date.now.addingTimeInterval(Self.historyPause)
            if case JiraError.rateLimited(let wait) = error { quietUntil = Date.now.addingTimeInterval(wait) }
        }
    }

    private func told(_ notice: Notice) -> Notice {
        guard let known = changes[notice.id] else { return notice }
        var notice = notice
        notice.changes = known.changes
        return notice
    }

    /// As they are now: one may have been read while its changes were looked up.
    private func announce(_ fresh: Set<Notice.ID>, fallback: Bool) {
        let new = notices.filter { fresh.contains($0.id) && (fallback || !$0.isRead) }
        if !new.isEmpty { onNew(new) }
    }

    /// Returns those that arrived since the last look.
    private func show(_ inbox: Inbox, fallback: Bool) -> Set<Notice.ID> {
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
            return told(item)
        }
        if !fallback { changes = changes.filter { ids.contains($0.key) } }
        hasMoreUnread = inbox.hasMoreUnread
        usesFallback = fallback
        hasLooked = true
        if !fallback, !pendingRead.isEmpty { let ids = pendingRead; pendingRead = []; Task { await markRead(ids) } }
        return Set(fresh.map(\.id))
    }

    /// Reads my issues. Keeps the old list when that fails. `again`: a look that is under way may have
    /// missed what just changed, so look once more after it.
    public func refreshWork(again: Bool = false) async {
        // On its own: the view that asked may close before the answer, which others wait for too.
        await Task { await lookAtWork(again: again) }.value
    }

    private func lookAtWork(again: Bool) async {
        guard let client, phase == .ready else { return }
        if isLoadingWork { looksAgain = looksAgain || again; return }
        isLoadingWork = true
        let session = session
        defer { if session == self.session { isLoadingWork = false } }
        repeat {
            looksAgain = false
            let quiet = quietUntil.timeIntervalSinceNow
            guard quiet <= 0 else { workError = Trouble(JiraError.rateLimited(retryAfter: quiet)); return }
            do {
                let found = try await client.myWork()
                guard session == self.session else { return }
                work = found; workError = nil
            } catch is CancellationError {
            } catch {
                guard session == self.session else { return }
                if case JiraError.rateLimited(let wait) = error { quietUntil = Date.now.addingTimeInterval(wait) }
                workError = Trouble(error)
            }
        } while looksAgain
    }

    // MARK: Reading

    public func select(_ id: Notice.ID?) {
        guard let notice = go(to: id) else { return }
        Task { await markRead(notice.id) }
    }

    /// Opens the issue at the latest of its notices and marks all of them read.
    public func select(_ group: NoticeGroup) {
        guard go(to: group.notices[0].id) != nil else { return }
        Task { await markRead(group.notices.map(\.id)) }
    }

    private func go(to id: Notice.ID?) -> Notice? {
        selectedID = id
        guard let notice = selected else { return nil }
        if let link = notice.issue { openIssue(link) } else { loading?.cancel(); reacting?.cancel(); assigning?.cancel(); leave(); turn(to: nil); open = nil }
        return notice
    }

    /// Opens what a banner was about, also when it has left the list or the app has just started.
    /// `account` is whose banner it is; another one gets the issue, but the notice isn't its to mark.
    public func openBanner(_ id: Notice.ID, url: URL, account: String? = nil) {
        guard phase == .ready, let client else { pendingBanner = (id, url, account); return }
        let isMine = account == nil || account == client.account
        if isMine, notices.contains(where: { $0.id == id }) { return select(id) }
        guard let link = client.site.issueLink(url) else { return }
        openIssue(link)
        guard isMine else { return }
        if cloudID == nil { pendingRead.append(id) } else { Task { await markRead(id) } }
    }

    private func ready() async {
        if phase == .starting { await withCheckedContinuation { waiting.append($0) } }
    }

    public func markRead(_ banner: Banner) async {
        await ready()
        guard phase == .ready, client?.account == banner.account else { return }
        if cloudID == nil { pendingRead.append(banner.notice) } else { await markRead(banner.notice) }
    }

    /// Answers the comment a banner was about. What can't be sent is kept for the issue's text field.
    public func reply(_ text: String, to banner: Banner) async -> BannerReply {
        guard let link = banner.link, let commentID = link.commentID else { return .failed(JiraError.notFound.localizedDescription) }
        let slot = CommentSlot(account: banner.account, key: link.key), answer = Unsent(text: text, commentID: commentID)
        unsent[slot, default: []].append(answer)
        func change(_ change: (inout Unsent) -> Void) {
            if let place = unsent[slot]?.firstIndex(where: { $0.id == answer.id }) { change(&unsent[slot]![place]) }
        }
        func fail(_ error: String) -> BannerReply {
            change { $0.error = error }
            return .failed(error)
        }
        await ready()
        let stranger = localized("이 알림을 받은 계정으로 로그인되어 있지 않습니다.")
        guard phase == .ready, let client, client.account == slot.account else { return fail(stranger) }
        do {
            let reply = try await client.reply(to: commentID, in: link.key)
            change { $0.reply = reply }
            // Logged out or in as someone else meanwhile.
            guard phase == .ready, self.client?.account == slot.account else { return fail(stranger) }
            let posted = try await client.addComment(Draft(text), to: link.key, parentID: reply.parentID)
            unsent[slot]?.removeAll { $0.id == answer.id }
            if unsent[slot]?.isEmpty == true { unsent[slot] = nil }
            if phase == .ready, self.client?.account == slot.account {
                if open?.link.key == link.key { open?.focus = posted.id; reloadIssue() }
                Task { await markRead(banner) }
            }
            return posted.parentID == reply.parentID ? .sent : .sentAsNew
        } catch JiraError.unconfirmed {
            let error = JiraError.unconfirmed.localizedDescription
            change { $0.isUnconfirmed = true; $0.error = error }
            // It may be among the comments by now.
            if phase == .ready, self.client?.account == slot.account, open?.link.key == link.key { reloadIssue() }
            return .unconfirmed(error)
        } catch { return fail(error.localizedDescription) }
    }

    /// The answers from banners that weren't sent, first the oldest.
    public func unsentReplies(_ key: String) -> [Unsent] { unsent[newSlot(key)]?.filter { $0.error != nil } ?? [] }

    /// Whether the field is free. Never into what is being written, nor to whom that goes.
    public func canResume(_ key: String) -> Bool {
        let slot = newSlot(key)
        return editing[slot] == nil && !isBegun(slot) && replies[slot] == nil && !isBusy(slot)
    }

    public func resume(_ answer: Unsent, in key: String) {
        guard canResume(key), let error = answer.error else { return }
        let slot = newSlot(key), comments = open?.link.key == key ? open?.comments?.comments ?? [] : []
        let reply = answer.reply ?? comments.first { $0.id == answer.commentID }.map {
            Reply(parentID: CommentThread.root(of: $0, in: comments), author: $0.author, avatar: $0.avatar)
        }
        // Once the comment is gone, the text would be left without whom it was for.
        if let reply, deleting.contains(CommentSlot(account: slot.account, key: key, comment: reply.parentID)) { return }
        guard drop(answer, in: key) else { return }
        drafts[slot] = Draft(answer.text); replies[slot] = reply
        // Without the comment it would go out as a new one, perhaps to more people.
        sendErrors[slot] = reply == nil ? localized("답글을 달 댓글을 찾지 못했습니다. 지금 보내면 새 댓글로 올라갑니다.") : error
        wantsFocus = true
    }

    /// False when it is gone already.
    @discardableResult public func drop(_ answer: Unsent, in key: String) -> Bool {
        let slot = newSlot(key)
        guard let place = unsent[slot]?.firstIndex(where: { $0.id == answer.id }) else { return false }
        unsent[slot]?.remove(at: place)
        if unsent[slot]?.isEmpty == true { unsent[slot] = nil }
        return true
    }

    public func markRead(_ id: Notice.ID) async { await markRead([id]) }

    /// In one go, so that none of them is left when the list is read next.
    public func markRead(_ ids: [Notice.ID]) async {
        guard let client, let cloudID else { return }
        // One that a banner opened may not be in the list.
        let read = Set(notices.filter(\.isRead).map(\.id))
        var left = ids.filter { !$0.hasPrefix(Notice.searchPrefix) && !read.contains($0) }
        guard !left.isEmpty else { return }
        let session = session
        setRead(true, Set(left))
        do {
            while !left.isEmpty {
                let batch = Array(left.prefix(JiraClient.feedSize))
                try await client.markRead(batch, cloudID: cloudID)
                guard session == self.session else { return }
                left.removeFirst(batch.count)
            }
            // The visible ones are done; bring in the rest.
            guard hasMoreUnread, unreadCount == 0 else { return }
            if isRefreshing { isBehind = true } else { await refresh() }
        } catch {
            guard session == self.session else { return }
            setRead(false, Set(left))
            listError = Trouble(localized("읽음으로 바꾸지 못했습니다. \(error.localizedDescription)"))
        }
    }

    public var canMarkAll: Bool { cloudID != nil && !usesFallback && !isMarkingAll && (unreadCount > 0 || hasMoreUnread) }

    /// Marks read all that had arrived when this was asked for, also those the list doesn't hold.
    /// What arrives meanwhile stays unread.
    public func markAllRead() async {
        guard canMarkAll, let client, let cloudID else { return }
        isMarkingAll = true
        let session = session, asked = Date.now
        defer { if session == self.session { isMarkingAll = false } }
        // First all of them, then the marks: marking moves the pages.
        var left = notices.filter { !$0.isRead }.map(\.id), known = Set(left), undated = 0
        var failure: Error?
        do {
            var cursor: String?, cursors: Set<String> = []
            repeat {
                let page = try await client.unread(cloudID: cloudID, after: cursor)
                guard session == self.session else { return }
                for item in page.items where !known.contains(item.id) {
                    guard let date = item.date else { undated += 1; continue }
                    if date <= asked { known.insert(item.id); left.append(item.id) }
                }
                cursor = page.next
                if let cursor, !cursors.insert(cursor).inserted { throw JiraError.badResponse }
            } while cursor != nil
            while !left.isEmpty {
                let batch = Array(left.prefix(JiraClient.feedSize))
                setRead(true, Set(batch))
                do {
                    try await client.markRead(batch, cloudID: cloudID)
                } catch {
                    if session == self.session { setRead(false, Set(batch)) }
                    throw error
                }
                guard session == self.session else { return }
                left.removeFirst(batch.count)
            }
            // They may have come after the button was pressed.
            if undated > 0 { throw JiraError.api(localized("온 때를 알 수 없는 \(undated)개는 안 읽음으로 두었습니다.")) }
        } catch {
            guard session == self.session else { return }
            if case JiraError.rateLimited(let wait) = error { quietUntil = Date.now.addingTimeInterval(wait) }
            failure = error
        }
        await refresh()
        if session == self.session, let failure { listError = Trouble(localized("모두 읽음으로 바꾸지 못했습니다. \(failure.localizedDescription)")) }
    }

    private func setRead(_ isRead: Bool, _ ids: Set<Notice.ID>) {
        for id in ids { readHere[id] = isRead ? .now : nil }
        notices = notices.map { notice in
            var notice = notice
            if ids.contains(notice.id) { notice.isRead = isRead }
            return notice
        }
    }

    public func openIssue(_ link: IssueLink) {
        turn(to: link.key)
        show(link)
    }

    public func goBack() {
        guard let link = past.popLast() else { return }
        if let left = open?.link { future.append(left) }
        show(link)
    }

    public func goForward() {
        guard let link = future.popLast() else { return }
        if let left = open?.link { past.append(left) }
        show(link)
    }

    /// Remembers the issue that is being left. Another comment of the same one is no step.
    private func turn(to key: String?) {
        guard open?.link.key != key else { return }
        if let left = open?.link { past = (past + [left]).suffix(Self.pastLimit) }
        // Seen just before a notice that has no issue.
        if let key, past.last?.key == key { past.removeLast() }
        future = []
    }

    private func show(_ link: IssueLink) {
        // Following a link leaves the notice, so the list doesn't point at another issue than the one shown.
        if selected?.issue?.key != link.key { selectedID = nil }
        leave()
        open = OpenIssue(link: link, focus: link.commentID)
        reloadIssue()
    }

    /// A failed change was shown with its issue; it needn't be told again.
    private func leave() {
        closeAside()
        if let key = open?.issue?.key { editErrors[newSlot(key)] = nil }
    }

    /// Wait for the comments of the open issue.
    @ObservationIgnored private var commentWaiters: [CheckedContinuation<Void, Never>] = []
    /// Counts the readings of the open issue. One that a later took over from has nothing to tell.
    @ObservationIgnored private var reading = 0

    private func commentsRead() async {
        if open?.isLoading == true { await withCheckedContinuation { commentWaiters.append($0) } }
    }

    /// `isAsked`: by someone who waits for it, not by itself.
    public func reloadIssue(isAsked: Bool = true) {
        loading?.cancel(); reacting?.cancel(); assigning?.cancel()
        guard let link = open?.link, let client else { return }
        open?.isLoading = true; issueLook = .now; reading += 1
        // Where only the error stands, it gives way to what shows that this is asked again.
        if isAsked, open?.issue == nil || open?.comments == nil { open?.error = nil }
        let turn = reading
        loading = Task {
            @MainActor func isCurrent() -> Bool { !Task.isCancelled && open?.link == link }
            @MainActor func tellWaiters() {
                guard turn == reading else { return }
                commentWaiters.forEach { $0.resume() }; commentWaiters = []
            }
            // Also when this is given up.
            defer { tellWaiters() }
            async let comments = client.comments(link.key)
            async let account: Void = learnAccount()
            var failure: Error?
            // Each on its own: without the comments the issue is still shown as it is now.
            do {
                let ask = ask(), issue = try await client.issue(link.key)
                if isCurrent() { open?.issue = issue; if !issue.details.hasChildrenElsewhere { open?.children = issue.details.children }; learn(hit(issue), about: issue.key, from: ask); recent?.add(issue.key, issue.summary) }
            } catch { failure = error }
            do {
                let page = try await comments
                await account
                if isCurrent() { open?.comments = page }
            } catch { failure = failure ?? error }
            if isCurrent() { tellWaiters() }
            if isCurrent(), let issue = open?.issue, issue.details.hasChildrenElsewhere {
                do {
                    let children = try await client.children(of: issue.key)
                    if isCurrent() { open?.children = children }
                } catch { failure = failure ?? error }
            }
            guard isCurrent() else { return }
            open?.error = failure.map(Trouble.init); open?.isLoading = false
            if let failure { wait(asAskedIn: failure) }
            showReactors(on: link); showAssignees(on: link); lookUpPeople(); lookAtVersions()
        }
    }

    /// Never shorter than another answer asked for.
    private func wait(asAskedIn error: any Error) {
        if case JiraError.rateLimited(let wait) = error { quietUntil = max(quietUntil, Date.now.addingTimeInterval(wait)) }
    }

    /// Of its own, so that nothing waits for it. The issue does without it.
    private func showReactors(on link: IssueLink) {
        guard quietUntil <= .now, let client, let issue = open?.issue?.id, let comments = open?.comments?.comments.map(\.id), !comments.isEmpty else { return }
        reacting = Task {
            var cloud = cloudID
            if cloud == nil { cloud = try? await client.cloudID() }
            guard let cloud, let reactors = try? await client.reactors(issueID: issue, comments: comments, cloudID: cloud) else { return }
            if !Task.isCancelled, open?.link == link { open?.reactors = reactors }
        }
    }

    /// Likewise. Names shown before stay where there are no new ones.
    private func showAssignees(on link: IssueLink) {
        guard quietUntil <= .now, let client, let open, let issue = open.issue else { return }
        var seen = Set<String>()
        let keys = (issue.details.links.flatMap(\.issues) + (open.children ?? [])).map(\.key).filter { seen.insert($0).inserted }
        // Else their names would count as shown when they come back.
        guard !keys.isEmpty else { if !open.assignees.isEmpty { self.open?.assignees = [:] }; return }
        let session = session
        assigning = Task {
            do {
                let assignees = try await client.assignees(of: keys)
                guard !Task.isCancelled, self.open?.link == link else { return }
                self.open?.assignees = open.assignees.filter { seen.contains($0.key) }.merging(assignees) { $1 }
            } catch {
                // The lists do without them.
                if session == self.session { wait(asAskedIn: error) }
            }
        }
    }

    /// For the card of a link under the pointer. Nil when it can't be had: the link is there without it. What was read lately is taken again.
    public func preview(of key: String) async -> IssuePreview? {
        guard let client, key != open?.link.key else { return nil }
        if let known = previews[key], Date.now.timeIntervalSince(known.date) < Self.shortest { return known.preview }
        if let asked = previewing[key] { return await asked.value }
        guard quietUntil <= .now else { return nil }
        let session = session, asked = Task { await readPreview(of: key, client, session) }
        previewing[key] = asked
        let preview = await asked.value
        if session == self.session { previewing[key] = nil }
        return preview
    }

    private func readPreview(of key: String, _ client: JiraClient, _ session: Int) async -> IssuePreview? {
        do {
            let preview = try await client.preview(key)
            guard session == self.session else { return nil }
            previews = previews.filter { Date.now.timeIntervalSince($0.value.date) < Self.shortest }
            previews[key] = (.now, preview)
            return preview
        } catch {
            guard session == self.session else { return nil }
            wait(asAskedIn: error)
            // Not again each time the pointer passes over an issue that isn't there.
            if case JiraError.notFound = error { previews[key] = (.now, nil) }
            return nil
        }
    }

    // MARK: People

    /// Everyone the open issue names who is known, by account.
    public var people: [String: Colleague] {
        // A mention has a name, but no picture.
        var found = Dictionary(uniqueKeysWithValues: mentioned.map { ($0.key, lookedUp[$0.key] ?? Colleague(id: $0.key, name: $0.value)) })
        for person in [open?.issue?.details.assignee, open?.issue?.details.reporter].compactMap(\.self) { found[person.id] = Colleague(person) }
        for comment in open?.comments?.comments ?? [] {
            if let id = comment.authorID, found[id]?.avatar == nil { found[id] = Colleague(id: id, name: comment.author, avatar: comment.avatar) }
        }
        return found
    }

    private var mentioned: [String: String] { (open?.comments?.comments ?? []).reduce(open?.issue?.mentions ?? [:]) { $0.merging($1.mentions) { $0.isEmpty ? $1 : $0 } } }

    /// How far the open issue's versions are.
    private func lookAtVersions() {
        if log != nil, log?.error != nil || logged != open?.issue?.updated { lookAtLog() }
        for version in open?.issue?.details.releases ?? [] { lookAtWork(in: version.id) }
    }

    /// Those only mentioned come with an ID and nothing else. Of its own, so that nothing waits for it; the issue does without it.
    private func lookUpPeople() {
        guard quietUntil <= .now, let client else { return }
        let known = people, session = session
        let missing = mentioned.keys.filter { lookedUp[$0] == nil && !unknown.contains($0) && known[$0]?.avatar == nil }.sorted()
        guard !missing.isEmpty else { return }
        naming?.cancel()
        beingNamed = Set(missing)
        naming = Task {
            defer { if !Task.isCancelled { beingNamed = [] } }
            do {
                let found = try await client.colleagues(missing)
                guard !Task.isCancelled, session == self.session else { return }
                found.forEach(learn)
                unknown.formUnion(Set(missing).subtracting(found.map(\.id)))
            } catch { if session == self.session { wait(asAskedIn: error) } }
        }
    }

    /// Shows someone beside the open issue, until another issue is opened. Asking for the same one again looks again.
    public func showProfile(of id: String) {
        guard client != nil, open?.issue != nil, Colleague.isAccount(id) else { return }
        closeAside(keepsProfile: true)
        let person = people[id] ?? lookedUp[id] ?? Colleague(id: id, name: "")
        profile = Profile(person: person, work: profile?.person.id == id ? profile?.work : nil, isNaming: person.name.isEmpty && !unknown.contains(id) && quietUntil <= .now)
        profiling = Task {
            async let named: Void = nameProfile(id), looked: Void = lookAtWork(of: id)
            _ = await (named, looked)
        }
    }

    public func closeAside() { closeAside(keepsProfile: false) }

    private func closeAside(keepsProfile: Bool) {
        profiling?.cancel(); logging?.cancel()
        if !keepsProfile { profile = nil }
        version = nil; log = nil; logged = nil
    }

    // MARK: Changes

    /// Shows what was changed in the open issue beside it, as `showProfile` does.
    public func showLog() {
        guard client != nil, open?.issue != nil else { return }
        closeAside()
        log = IssueLog()
        lookAtLog()
    }

    public func retryLog() { log?.error = nil; lookAtLog() }

    private func lookAtLog() {
        guard let client, let issue = open?.issue else { return }
        logging?.cancel()
        let session = session
        logging = Task {
            do {
                let quiet = quietUntil.timeIntervalSinceNow
                if quiet > 0 { throw JiraError.rateLimited(retryAfter: quiet) }
                let found = try await client.log(of: issue.key)
                if !Task.isCancelled, session == self.session, open?.issue?.key == issue.key { log = found; logged = issue.updated }
            } catch {
                guard !Task.isCancelled, session == self.session else { return }
                wait(asAskedIn: error)
                // What was read stays.
                log?.error = error.localizedDescription
            }
        }
    }

    // MARK: Versions

    /// Shows what is in a version beside the open issue, as `showProfile` does.
    public func showVersion(_ shown: FixVersion) {
        guard client != nil, open?.issue != nil, JiraClient.isVersion(shown.id) else { return }
        closeAside()
        version = shown
        lookAtWork(in: shown.id)
    }

    /// What is in a version, with the open issue and those just changed as they are now.
    public func work(in version: FixVersion) -> VersionWork? {
        guard var work = versionWork[version.id], var issues = work.issues else { return versionWork[version.id] }
        let shown = open?.issue, others = justChanged.values.filter { $0.issue.key != shown?.key && Date.now.timeIntervalSince($0.at) < Self.searchDelay }.sorted { $0.at < $1.at }.map(\.issue)
        for issue in others + [shown].compactMap({ $0 }) {
            let place = issues.firstIndex { $0.key == issue.key }
            if !issue.details.releases.contains(where: { $0.id == version.id }) { if let place { issues.remove(at: place) } } else if let place { issues[place] = hit(issue) } else if !work.isCut { issues.insert(hit(issue), at: 0) }
            work.assignees[issue.key] = issue.details.assignee.map { .person($0.name, avatar: $0.avatar) } ?? .nobody
        }
        work.issues = issues
        return work
    }

    private static let searchDelay = 90.0

    public func retryVersion(_ version: FixVersion) {
        versionWork[version.id]?.error = nil
        lookAtWork(in: version.id, again: true)
    }

    /// Of its own, so that nothing waits for it. Not again within a minute, unless asked to; then only the later answer counts.
    private func lookAtWork(in version: String, again: Bool = false) {
        guard let client, JiraClient.isVersion(version), again || versionLooks[version].map({ Date.now.timeIntervalSince($0) > 60 }) ?? true else { return }
        versionLoads[version]?.cancel()
        versionLooks[version] = .now
        let session = session
        versionLoads[version] = Task {
            do {
                let quiet = quietUntil.timeIntervalSinceNow
                if quiet > 0 { throw JiraError.rateLimited(retryAfter: quiet) }
                let work = try await client.work(in: version)
                if !Task.isCancelled, session == self.session { versionWork[version] = work }
            } catch {
                guard !Task.isCancelled, session == self.session else { return }
                wait(asAskedIn: error); versionLooks[version] = nil
                // What was known stays.
                versionWork[version, default: VersionWork()].error = error.localizedDescription
            }
        }
    }

    /// An issue was changed: what is known of its versions, and what is on its way, is from before that.
    private func forgetVersions(of issue: Issue, _ edit: Edit) {
        var ids = Set(issue.details.versions.map(\.id))
        if case .version(let choice, _) = edit { ids.insert(choice.id) }
        for id in ids { versionLoads[id]?.cancel(); versionLoads[id] = nil; versionLooks[id] = nil }
    }

    private func learn(_ person: Colleague) {
        lookedUp[person.id] = person
        if profile?.person.id == person.id { profile?.person = person }
    }

    /// Without a name the picture's place and the issues are there still.
    private func nameProfile(_ id: String) async {
        defer { if !Task.isCancelled, profile?.person.id == id { profile?.isNaming = false } }
        // They may be asked for already, with the others the issue mentions.
        if profile?.person.name.isEmpty == true, beingNamed.contains(id) { await naming?.value }
        guard !Task.isCancelled, profile?.person.id == id, profile?.person.name.isEmpty == true, !unknown.contains(id), quietUntil <= .now, let client else { return }
        let session = session
        do {
            let found = try await client.colleagues([id])
            guard session == self.session else { return }
            found.forEach(learn)
            if found.isEmpty { unknown.insert(id) }
        } catch { if session == self.session { wait(asAskedIn: error) } }
    }

    private func lookAtWork(of id: String) async {
        guard let client else { return }
        let session = session
        do {
            let quiet = quietUntil.timeIntervalSinceNow
            if quiet > 0 { throw JiraError.rateLimited(retryAfter: quiet) }
            let work = try await client.work(of: id)
            if !Task.isCancelled, profile?.person.id == id { profile?.work = work; profile?.error = nil }
        } catch {
            guard session == self.session else { return }
            wait(asAskedIn: error)
            if !Task.isCancelled, profile?.person.id == id { profile?.error = error.localizedDescription }
        }
    }

    /// Takes the page to one of the comments it has.
    public func read(_ comment: String) {
        guard open?.comments?.comments.contains(where: { $0.id == comment }) == true else { return }
        open?.focus = comment; visits += 1
    }

    private func learnAccount() async {
        guard me == nil, let client, quietUntil <= .now else { return }
        let session = session, found = try? await client.accountID()
        if session == self.session, let found { me = found }
    }

    // MARK: Search

    /// Looks for `query`. An answer that comes after the query has changed is dropped, and asking again
    /// while the same search runs waits for that one.
    public func search() async {
        let text = query, session = session
        if let running, running.text == text, running.session == session { return await running.task.value }
        searches += 1
        let turn = searches, task = Task { await look(for: text, session: session, turn: turn) }
        running = (text, session, task)
        await task.value
        if running?.task == task { running = nil }
    }

    /// Asks the same again, and shows that it does.
    public func searchAgain() async {
        guard !isAwaitingHits, searchError != nil else { return await search() }
        searchError = nil; answered = ""
        await search()
    }

    private func look(for text: String, session: Int, turn: Int) async {
        guard client != nil, !text.allSatisfy(\.isWhitespace) else {
            hits = nil; searchError = nil; answered = text
            return
        }
        func isCurrent() -> Bool { text == query && session == self.session && turn == searches }
        do {
            let found = try await find(text)
            guard isCurrent() else { return }
            hits = found; searchError = nil; answered = text
        } catch is CancellationError {
        } catch {
            guard isCurrent() else { return }
            hits = nil; searchError = Trouble(error); answered = text
        }
    }

    /// Issues by key, number, link or words of the title.
    func find(_ text: String) async throws -> [Hit] {
        guard let client else { return [] }
        let session = session, wanted = typedLink(text)?.key ?? text
        if IssueQuery.isNumber(wanted) { _ = try await projectKeys(client) }
        let found = try await client.search(wanted, projects: projects ?? [])
        guard session == self.session else { throw CancellationError() }
        return found
    }

    private func projectKeys(_ client: JiraClient) async throws -> [String] {
        if let projects { return projects }
        let session = session, keys = try await client.projectKeys()
        guard session == self.session else { throw CancellationError() }
        projects = keys
        return keys
    }

    /// More than are shown, as some may not exist.
    static let branchLimit = 10

    /// The issues of the branches used last in a folder's repositories, without their titles.
    func branchIssues(in folder: URL) async throws -> [BranchIssue] {
        guard let client else { return [] }
        let session = session, branches = await Task.detached { RepoBranch.scan(folder) }.value
        guard session == self.session else { throw CancellationError() }
        let recent = branches.filter { $0.used > Date.now.addingTimeInterval(-RepoBranch.age) }
        guard !recent.isEmpty else { return [] }
        let projects = try await projectKeys(client)
        // Off the main actor, as it may read files.
        let issues = await Task.detached {
            recent.compactMap { branch in branch.key(projects: projects, areAll: projects.count < JiraClient.projectLimit).map { key in
                BranchIssue(key: key, branch: branch, isLikely: projects.contains { key.hasPrefix($0.uppercased() + "-") })
            } }
        }.value
        guard session == self.session else { throw CancellationError() }
        var keys: Set<String> = []
        return Array(issues.filter { keys.insert($0.key).inserted }.prefix(Self.branchLimit))
    }

    /// My issues that are under way, lately changed ones first.
    func workUnderWay(limit: Int) async throws -> [Hit] {
        guard let client else { return [] }
        let session = session, found = try await client.workUnderWay(limit: limit)
        guard session == self.session else { throw CancellationError() }
        return found
    }

    /// The issue that was typed as a key or pasted as a link.
    func typedLink(_ text: String) -> IssueLink? {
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

    // MARK: Details

    /// The change to the issue that is being saved.
    public func saving(_ key: String) -> Edit? { edits[newSlot(key)] }
    public func editError(_ key: String) -> String? { editErrors[newSlot(key)] }
    /// Issues left while a change was being saved, which then failed or may have.
    public var failedElsewhere: [String] {
        editErrors.keys.filter { $0.account == client?.account && $0.key != open?.issue?.key }.map(\.key).sorted()
    }

    /// Saves one change, then reads the issue again to show what Jira made of it. `issue` and `account` are
    /// those the change was chosen for: another may be open by the time this runs.
    @discardableResult
    public func edit(_ edit: Edit, of issue: Issue, account: String) async -> Bool {
        guard let client, client.account == account else { return false }
        let slot = CommentSlot(account: account, key: issue.key)
        // One at a time, also when the issue was left and opened again meanwhile.
        guard edits[slot] == nil else { return false }
        edits[slot] = edit; editErrors[slot] = nil
        defer { edits[slot] = nil }
        do {
            guard edit.replacesTheSame(in: issue, and: try await client.issue(issue.key)) else { throw JiraError.changedMeanwhile }
            try await client.edit(edit, of: issue)
        } catch JiraError.unconfirmed {
            // Not "failed": it may have been saved.
            editErrors[slot] = JiraError.unconfirmed.localizedDescription
        } catch {
            editErrors[slot] = localized("바꾸지 못했습니다. \(error.localizedDescription)")
        }
        let isSaved = editErrors[slot] == nil
        // The page it was written on may be gone by now.
        if isSaved, case .title = edit { titles[slot] = nil }
        guard self.client?.account == account else { return isSaved }
        forgetVersions(of: issue, edit)
        // Jira's key differs from the link's when the issue has moved to another project.
        if open?.issue?.key == issue.key || open?.link.key == issue.key {
            reloadIssue()
            await loading?.value
            if self.client?.account == account, let now = open?.issue, now.key == issue.key { justChanged[now.key] = (now, .now) }
        } else { lookAtVersions() } // What was on its way for the issue that is open now was let go too.
        if work != nil || isLoadingWork { await refreshWork(again: true) }
        return isSaved
    }

    /// Of an issue, when it was being written last. It outlives the page it was written on.
    public func titleDraft(of key: String, account: String) -> TitleDraft? { titles[CommentSlot(account: account, key: key)] }
    public func keepTitle(_ draft: TitleDraft?, of key: String, account: String) { titles[CommentSlot(account: account, key: key)] = draft?.text == draft?.was ? nil : draft }

    /// People by name; with a key, only those the issue can be given to.
    public func people(_ name: String, assignableTo key: String?) async throws -> [Choice] {
        guard let client else { return [] }
        return try await client.people(name, assignableTo: key)
    }

    /// The labels in use on the site; read once per login.
    public func knownLabels() async throws -> [String] {
        if let labels { return labels }
        guard let client else { return [] }
        let session = session, found = try await client.labels()
        if session == self.session { labels = found }
        return found
    }

    // MARK: Links

    /// What an issue can be to another here; read once per login.
    func relations() async throws -> [Relation] {
        if let linkTypes { return Relation.all(of: linkTypes) }
        guard let client else { return [] }
        let session = session, found = try await client.linkTypes()
        guard session == self.session else { throw CancellationError() }
        linkTypes = found
        return Relation.all(of: found)
    }

    /// Those of the issues that there are.
    func issues(_ keys: [String]) async throws -> [Hit] {
        guard let client else { return [] }
        let session = session, found = try await client.issues(keys)
        guard session == self.session else { throw CancellationError() }
        return found
    }

    /// Of the open issue, by the key it has now.
    func links(of key: String) -> [LinkGroup] { open?.issue.map { $0.key == key ? $0.details.links : [] } ?? [] }

    /// Links two issues, then reads the first one again. Done when the new line can be seen.
    func link(_ key: String, to other: String, as relation: Relation, account: String) async throws {
        try await changeLinks(of: key, account: account) { try await $0.link(key, to: other, as: relation) }
    }

    /// Removes those of the links that are still there. The issues stay.
    func unlink(_ links: [String], of key: String, account: String) async throws {
        func left(_ ids: some Sequence<String>) -> [String] { let known = Set(self.links(of: key).flatMap(\.links.values).joined()); return ids.filter(known.contains) }
        let ids = left(links)
        guard !ids.isEmpty else { return }
        var missing: [String] = []
        try await changeLinks(of: key, account: account) { client in
            for id in ids {
                do { try await client.removeLink(id) } catch JiraError.notFound { missing.append(id) }
            }
        }
        // Someone else may have removed them. Those still there aren't ours to remove, unless nobody knows.
        guard !missing.isEmpty, self.client?.account == account else { return }
        guard open?.issue?.key == key else { throw JiraError.unconfirmed }
        guard !left(missing).isEmpty else { return }
        throw open?.error == nil && open?.isLoading == false ? JiraError.link(localized("이 티켓의 연결을 바꿀 권한이 없습니다.")) : JiraError.unconfirmed
    }

    private func changeLinks(of key: String, account: String, _ change: (JiraClient) async throws -> Void) async throws {
        guard let client, client.account == account else { throw CancellationError() }
        linking += 1
        editErrors[CommentSlot(account: account, key: key)] = nil
        defer { linking -= 1 }
        let result: Result<Void, Error>
        do { result = .success(try await change(client)) } catch { result = .failure(error) }
        // Also after a failure: it may have been saved, or changed meanwhile.
        if self.client?.account == account, open?.issue?.key == key {
            reloadIssue()
            // Asked for once more meanwhile, that answer is the one that counts.
            while let last = loading { await last.value; if last == loading || open?.issue?.key != key { break } }
        }
        try result.get()
    }

    /// For what went wrong after the window it was asked for in was closed.
    func tell(_ error: String, about key: String, account: String) { editErrors[CommentSlot(account: account, key: key)] = error }

    // MARK: Writing

    private func newSlot(_ key: String) -> CommentSlot { CommentSlot(account: client?.account ?? "", key: key) }
    /// What the text field is about: a new comment, or the one being changed. Each keeps its own text.
    private func slot(_ key: String) -> CommentSlot {
        var slot = newSlot(key)
        slot.comment = editing[slot]
        return slot
    }

    /// Something written here would be lost with the app.
    public var hasDrafts: Bool { !drafts.isEmpty || !images.isEmpty || !pending.isEmpty || !titles.isEmpty || !unsent.isEmpty }
    public func draft(_ key: String) -> Draft { drafts[slot(key)] ?? Draft() }
    /// What is being sent stays as it is, with its mentions and the comment it answers, until Jira has answered.
    public func setDraft(_ draft: Draft, for key: String) {
        if !isSending(key) { drafts[slot(key)] = draft.isEmpty ? nil : draft }
    }
    public func isSending(_ key: String) -> Bool { isBusy(slot(key)) }
    /// Also while the comment being changed or answered is deleted.
    private func isBusy(_ slot: CommentSlot) -> Bool {
        if sending.contains(slot) || deleting.contains(slot) { return true }
        guard slot.comment == nil, let reply = replies[slot] else { return false }
        return deleting.contains(CommentSlot(account: slot.account, key: slot.key, comment: reply.parentID))
    }
    public func sendError(_ key: String) -> String? { sendErrors[slot(key)] }
    public func canSend(_ key: String) -> Bool { !isSending(key) && !isReading(key) && (!draft(key).text.allSatisfy(\.isWhitespace) || !images(key).isEmpty) }
    private func isBegun(_ slot: CommentSlot) -> Bool { drafts[slot] != nil || images[slot] != nil || pending.values.contains(slot) }

    // MARK: Images

    /// Those that go with what is being written.
    public func images(_ key: String) -> [DraftImage] { images[slot(key)] ?? [] }

    /// Asked for before images are read, which takes a while. Nil when nothing can be put in now. Until `add` nothing is sent, and what is written stays about the same comment.
    public func awaitImages(for key: String) -> ImagePlace? {
        let slot = slot(key), place = ImagePlace()
        guard client != nil, !isBusy(slot) else { return nil }
        pending[place] = slot
        return place
    }
    public func isReading(_ key: String) -> Bool { pending.values.contains(slot(key)) }

    /// `refusal` is for what no image could be made of. When the comment was given up meanwhile, so are its images.
    public func add(_ new: [DraftImage], to place: ImagePlace, refusal: String? = nil) {
        guard let slot = pending.removeValue(forKey: place) else { return }
        let all = (images[slot] ?? []) + new
        images[slot] = all.isEmpty ? nil : Array(all.prefix(DraftImage.countLimit))
        sendErrors[slot] = refusal ?? (all.count > DraftImage.countLimit ? localized("이미지는 한 번에 \(DraftImage.countLimit)개까지 넣을 수 있습니다.") : nil)
    }

    public func removeImage(_ id: DraftImage.ID, from key: String) {
        let slot = slot(key)
        guard !isBusy(slot), let image = images[slot]?.first(where: { $0.id == id }) else { return }
        images[slot]?.removeAll { $0.id == id }
        if images[slot]?.isEmpty == true { images[slot] = nil }
        discard([image], of: slot)
    }

    /// Takes back what was uploaded for a comment that then wasn't saved.
    private func discard(_ images: [DraftImage], of slot: CommentSlot) {
        let files = images.filter { !$0.isDoubted }.compactMap(\.attachment)
        guard !files.isEmpty, let client, client.account == slot.account else { return }
        Task {
            var isLeft = false
            for file in files { do { try await client.removeAttachment(file) } catch JiraError.notFound {} catch { isLeft = true } }
            // Where it is seen.
            let new = CommentSlot(account: slot.account, key: slot.key)
            if isLeft { sendErrors[slot.comment != nil && editing[new] == slot.comment ? slot : new] = localized("먼저 올라간 이미지를 지우지 못했습니다. 티켓의 첨부 파일에 남아 있습니다.") }
        }
    }

    /// Uploads those that aren't there yet, one after another. Each keeps what it has got when a later one fails.
    private func upload(for slot: CommentSlot, with client: JiraClient) async throws -> [DraftImage] {
        for image in images[slot] ?? [] { uploaded[image.id] = image.media == nil ? 0 : 1 }
        for image in images[slot] ?? [] where image.media == nil {
            func keep(_ change: (inout DraftImage) -> Void) { if let place = images[slot]?.firstIndex(where: { $0.id == image.id }) { change(&images[slot]![place]) } }
            do {
                var file = image.attachment
                if file == nil {
                    file = try await client.attach(image, to: slot.key) { [weak self] share in
                        Task { @MainActor in if let self, self.sending.contains(slot) { self.uploaded[image.id] = max(self.uploaded[image.id] ?? 0, share) } }
                    }
                    keep { $0.attachment = file }
                }
                let media = try await client.mediaID(ofAttachment: file!)
                keep { $0.media = media }
                uploaded[image.id] = 1
            } catch JiraError.unconfirmed {
                throw JiraError.comment(localized("이미지가 올라갔는지 확인하지 못했습니다. 다시 보내면 티켓에 같은 파일이 두 번 첨부될 수 있습니다."))
            } catch {
                throw JiraError.comment(localized("이미지를 올리지 못했습니다. \(error.localizedDescription)"))
            }
        }
        return images[slot] ?? []
    }

    public func reply(_ key: String) -> Reply? { replies[slot(key)] }
    public func cancelReply(_ key: String) { if !isSending(key) { replies[slot(key)] = nil } }

    /// The next comment on the open issue answers this one.
    public func startReply(to id: String) {
        guard let open, !isSending(open.link.key), let comments = open.comments?.comments, let comment = comments.first(where: { $0.id == id }) else { return }
        let base = newSlot(open.link.key), root = CommentThread.root(of: comment, in: comments)
        // What is being sent or deleted is not to be mixed with this.
        guard !isBusy(base), !deleting.contains(CommentSlot(account: base.account, key: base.key, comment: root)) else { return }
        editing[base] = nil
        wantsFocus = true
        // Written for one comment, perhaps one that only some may read, it must not turn into an answer to another.
        if let old = replies[base], old.parentID != root, isBegun(base) {
            sendErrors[base] = localized("다른 댓글에 쓰던 답글이 있습니다. 보내거나 취소한 뒤 다시 누르세요.")
            return
        }
        replies[base] = Reply(parentID: CommentThread.root(of: comment, in: comments), author: comment.author, avatar: comment.avatar)
    }

    /// The comment being changed in this issue.
    public func editedComment(_ key: String) -> String? { editing[newSlot(key)] }

    private func own(_ id: String) -> Comment? {
        guard let me else { return nil }
        return open?.comments?.comments.first { $0.id == id && $0.authorID == me }
    }

    /// Puts one of my comments into the text field. A change begun before is still there.
    public func startEdit(of id: String) {
        guard let key = open?.link.key, !isSending(key), let comment = own(id) else { return }
        let target = CommentSlot(account: newSlot(key).account, key: key, comment: id)
        guard !isBusy(target), isBegun(target) || comment.draft != nil else { return }
        editing[newSlot(key)] = id
        wantsFocus = true
        guard !isBegun(target), let draft = comment.draft else { return }
        drafts[target] = draft; editedSince[target] = comment.updated
    }

    /// A change begun here, though by now the comment has something in it the field can't write.
    public func hasChange(of id: String) -> Bool {
        guard let key = open?.link.key else { return false }
        return isBegun(CommentSlot(account: newSlot(key).account, key: key, comment: id))
    }

    /// Drops the change; the new comment's text comes back.
    public func cancelEdit(_ key: String) {
        guard !isSending(key), editing[newSlot(key)] != nil else { return }
        discard(images(key), of: slot(key))
        forget(slot(key))
        editing[newSlot(key)] = nil
    }

    private func forget(_ slot: CommentSlot) {
        drafts[slot] = nil; images[slot] = nil; pending = pending.filter { $0.value != slot }; sendErrors[slot] = nil; editedSince[slot] = nil
    }

    /// True once after a reply or a change was asked for.
    public func takeFocusRequest() -> Bool { defer { wantsFocus = false }; return wantsFocus }

    public func canDelete(_ id: String) -> Bool { own(id) != nil }
    public func replyCount(_ id: String) -> Int { open?.comments?.comments.count { $0.parentID == id } ?? 0 }

    public func deleteComment(_ id: String) async {
        guard let key = open?.link.key, let client, own(id) != nil else { return }
        let base = newSlot(key)
        var slot = base
        slot.comment = id
        guard !isBusy(slot), !isBusy(base) else { return }
        // Without its comment the reply would go out as a new one, perhaps to more people.
        if replies[base]?.parentID == id, isBegun(base) {
            sendErrors[self.slot(key)] = localized("이 댓글에 쓰던 답글이 있습니다. 답글을 보내거나 취소한 뒤 지우세요.")
            return
        }
        deleting.insert(slot)
        defer { deleting.remove(slot) }
        do {
            try await client.deleteComment(id, of: key)
            discard(images[slot] ?? [], of: slot)
            forget(slot)
            if editing[base] == id { editing[base] = nil }
            if replies[base]?.parentID == id { replies[base] = nil }
            sendErrors[base] = nil
        } catch { sendErrors[editing[base] == nil ? base : CommentSlot(account: base.account, key: key, comment: editing[base])] = localized("댓글을 지우지 못했습니다. ") + error.localizedDescription }
        if self.client?.account == base.account, open?.link.key == key { reloadIssue() }
    }

    public func mentionable(_ name: String, in key: String) async throws -> [Choice] {
        guard let client else { return [] }
        return try await client.mentionable(name, in: key)
    }

    public func sendComment(to key: String) async {
        guard canSend(key), let client else { return }
        let slot = slot(key), draft = draft(key), reply = replies[slot], shown = images(key).map(\.id)
        sending.insert(slot)
        sendErrors[slot] = nil
        defer { sending.remove(slot); shown.forEach { uploaded[$0] = nil } }
        do {
            // Else the files would be on the issue already when the comment turns out to be changed elsewhere.
            if let id = slot.comment, !images(key).isEmpty { try await client.checkComment(id, of: key, updated: editedSince[slot] ?? nil) }
            let images = try await upload(for: slot, with: client)
            if let id = slot.comment {
                try await client.updateComment(id, of: key, updated: editedSince[slot] ?? nil, draft: draft, images: images)
                forget(slot)
                let base = CommentSlot(account: slot.account, key: key)
                if editing[base] == id { editing[base] = nil }
                if self.client?.account == slot.account, open?.link.key == key { open?.focus = id; reloadIssue() }
                return
            }
            let posted = try await client.addComment(draft, images: images, to: key, parentID: reply?.parentID)
            if self.client?.account == slot.account, open?.link.key == key {
                open?.focus = posted.id; reloadIssue()
                // The text leaves the field as the comment appears.
                await commentsRead()
            }
            forget(slot); replies[slot] = nil
            if let reply, posted.parentID != reply.parentID { sendErrors[slot] = localized("올라갔지만 Jira가 답글이 아닌 새 댓글로 저장했습니다.") }
        } catch {
            sendErrors[slot] = error.localizedDescription
            if case JiraError.unconfirmed = error { images[slot] = images[slot]?.map { var image = $0; image.isDoubted = true; return image } }
            // It may have been changed elsewhere; starting again needs what it says now.
            if slot.comment != nil, self.client?.account == slot.account, open?.link.key == key { reloadIssue() }
        }
    }
}
