import Foundation

public struct JiraClient: Sendable {
    public static let feedSize = 50
    /// What Jira takes at once.
    static let bulkLimit = 100
    static let commentLimit = 50
    static let searchLimit = 30
    public static let workLimit = 100
    public static let childLimit = 100
    static let graphQL = URL(string: "https://home.atlassian.com/gateway/api/graphql")!

    static let imageLimit = 20 * 1024 * 1024

    public let site: Site
    /// Tells accounts apart: drafts and answers of one never reach another.
    public let account: String
    private let authorization: String
    private let transport: Transport

    public init(site: Site, credentials: Credentials, transport: Transport) {
        self.site = site
        self.account = "\(credentials.email)@\(site.host)"
        self.authorization = credentials.authorization
        self.transport = transport
    }

    // MARK: Account

    public func checkLogin() async throws {
        _ = try await send(request("rest/api/3/myself"))
    }

    static let projectLimit = 100

    public func accountID() async throws -> String {
        struct Myself: Decodable { let accountId: String }
        return try decode(Myself.self, await send(request("rest/api/3/myself"))).accountId
    }

    /// Without the site's cloud ID the inbox answers with an empty list and no error.
    public func cloudID() async throws -> String {
        struct Tenant: Decodable { let cloudId: String }
        return try decode(Tenant.self, await send(request("_edge/tenant_info"))).cloudId
    }

    // MARK: Inbox (Atlassian GraphQL; not a documented Jira REST API, so callers need a fallback)

    /// The latest notifications and every unread one, up to `feedSize` each, newest first.
    public func inbox(cloudID: String) async throws -> Inbox {
        // What tells the comment of a reaction may go away, and the inbox does without it.
        do { return try await inbox(cloudID, more: "analyticsAttributes { key value }") } catch JiraError.api { return try await inbox(cloudID, more: "") }
    }

    private func inbox(_ cloudID: String, more: String) async throws -> Inbox {
        let query = """
        query JiraAppInbox($first: Int, $site: String) {
          notifications {
            recent: notificationFeed(flat: true, first: $first, collabContextRoutingAri: $site) { nodes { ...Item } }
            unread: notificationFeed(flat: true, first: $first, filter: { readStateFilter: unread }, collabContextRoutingAri: $site) {
              pageInfo { hasNextPage } nodes { ...Item }
            }
          }
        }
        fragment Item on InfluentsNotificationHeadItem {
          headNotification {
            notificationId timestamp readState category \(more)
            content { type message url bodyItems { document { format data } } entity { title } actor { displayName avatarURL } }
          }
        }
        """
        let data: InboxData = try await graphQL("JiraAppInbox", query, ["first": Self.feedSize, "site": Self.ari(cloudID)])
        guard let recent = data.notifications?.recent, let unread = data.notifications?.unread else { throw JiraError.badResponse }
        var ids: Set<Notice.ID> = []
        let notices = (recent.nodes + unread.nodes).map { notice($0.headNotification) }.filter { ids.insert($0.id).inserted }
        return Inbox(notices: notices.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) },
                     hasMoreUnread: unread.pageInfo?.hasNextPage ?? false)
    }

    /// One page of what is unread, and where the next one starts.
    public func unread(cloudID: String, after cursor: String?) async throws -> (items: [(id: Notice.ID, date: Date?)], next: String?) {
        let query = """
        query JiraAppUnread($first: Int, $after: String, $site: String) {
          notifications {
            unread: notificationFeed(flat: true, first: $first, after: $after, filter: { readStateFilter: unread }, collabContextRoutingAri: $site) {
              pageInfo { hasNextPage endCursor } nodes { headNotification { notificationId timestamp } }
            }
          }
        }
        """
        let data: UnreadData = try await graphQL("JiraAppUnread", query, ["first": Self.feedSize, "after": cursor ?? NSNull(), "site": Self.ari(cloudID)])
        guard let feed = data.notifications?.unread else { throw JiraError.badResponse }
        let more = feed.pageInfo?.hasNextPage == true
        guard !more || feed.pageInfo?.endCursor != nil else { throw JiraError.badResponse }
        return (feed.nodes.map { ($0.headNotification.notificationId, JiraDate.parse($0.headNotification.timestamp)) }, more ? feed.pageInfo?.endCursor : nil)
    }

    public func markRead(_ ids: [String], cloudID: String) async throws {
        let query = """
        mutation JiraAppMarkRead($ids: [String!]!, $site: String) {
          notifications { markNotificationsByIdsAsRead(ids: $ids, collabContextRoutingAri: $site) }
        }
        """
        let data: MarkData = try await graphQL("JiraAppMarkRead", query, ["ids": ids, "site": Self.ari(cloudID)])
        guard data.notifications != nil else { throw JiraError.badResponse }
    }

    private static func ari(_ cloudID: String) -> String { "ari:cloud:platform::site/\(cloudID)" }

    private func graphQL<T: Decodable>(_ name: String, _ query: String, _ variables: [String: Any], site: String? = nil) async throws -> T {
        var request = URLRequest(url: Self.graphQL)
        // Some queries want to be told the site this way too.
        if let site { request.setValue(site, forHTTPHeaderField: "X-Query-Context") }
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["operationName": name, "query": query, "variables": variables])
        let reply = try decode(GraphQLReply<T>.self, await send(request))
        // Warnings also arrive in `errors`, next to the data.
        let problems = (reply.errors ?? []).compactMap(\.message).filter { !$0.hasPrefix("Warning") }
        if let problem = problems.first { throw JiraError.api(String(problem.prefix(200))) }
        guard let data = reply.data else { throw JiraError.badResponse }
        return data
    }

    private func notice(_ item: InboxItem) -> Notice {
        var url = item.content.url.flatMap { URL(string: $0) }
        if let comment = item.reactedComment, let issue = url, let link = site.issueLink(issue), link.commentID == nil { url = issue.appending(queryItems: [URLQueryItem(name: "focusedCommentId", value: comment)]) }
        let documents = (item.content.bodyItems ?? []).compactMap(\.document).filter { $0.format == "ADF" }.compactMap(\.data)
        let excerpt = documents.lazy.compactMap(ADF.plainText(json:)).first
        let link = url.flatMap(site.issueLink), message = Self.message(item.content.message ?? "", without: item.content.actor?.displayName)
        var notice = Notice(id: item.notificationId, source: .inbox, date: JiraDate.parse(item.timestamp),
                      isRead: item.readState == "read", message: message,
                      actor: item.content.actor?.displayName, avatar: AvatarURL.make(item.content.actor?.avatarURL), title: item.content.entity?.title ?? localized("(제목 없음)"),
                      excerpt: excerpt, url: url, issue: link)
        notice.kind = NoticeKind(type: item.content.type, isAboutComment: link?.commentID != nil, isDirect: item.category == "direct", message: message)
        notice.isNew = item.content.type == "created"
        notice.isWatching = item.category == "watching"
        notice.mentioned = documents.reduce(into: []) { $0.formUnion(ADF.mentioned(json: $1)) }
        return notice
    }

    /// Jira starts most sentences with who did it, and the name is shown on its own.
    private static func message(_ text: String, without actor: String?) -> String {
        guard let actor, !actor.isEmpty, text.hasPrefix(actor) else { return text }
        return text.dropFirst(actor.count).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Issues

    /// The latest changes of these issues, by key.
    func histories(_ keys: [String]) async throws -> [String: [IssueHistory]] {
        struct Reply: Decodable {
            struct Issue: Decodable { let key: String; let changelog: Log? }
            struct Log: Decodable { let histories: [IssueHistory]? }
            let issues: [Issue]
        }
        let keys = keys.compactMap(IssueQuery.key).prefix(Self.bulkLimit)
        guard !keys.isEmpty else { return [:] }
        var request = request("rest/api/3/issue/bulkfetch")
        request.httpMethod = "POST"
        // Banners wait for this.
        request.timeoutInterval = 10
        request.httpBody = try JSONSerialization.data(withJSONObject: ["issueIdsOrKeys": Array(keys), "fields": ["updated"], "expand": ["changelog"]])
        let reply = try decode(Reply.self, await send(request))
        return Dictionary(reply.issues.map { ($0.key, $0.changelog?.histories ?? []) }, uniquingKeysWith: { first, _ in first })
    }

    /// The latest changes of one issue. Jira lists the oldest first.
    func log(of key: String) async throws -> IssueLog {
        struct Reply: Decodable { let values: [IssueHistory]; let total: Int?; let isLast: Bool? }
        func page(from start: Int) async throws -> Reply {
            try decode(Reply.self, await send(request("rest/api/3/issue/\(key)/changelog", query: ["startAt": "\(start)", "maxResults": "\(IssueLog.limit)"])))
        }
        let first = try await page(from: 0), total = first.total ?? first.values.count
        let isCut = total > IssueLog.limit, start = isCut ? total - IssueLog.limit : 0
        var found = isCut ? [] : first.values, isLast = !isCut && first.isLast == true
        // A page may be shorter than asked for.
        for _ in 0..<IssueLog.limit where !isLast && start + found.count < total {
            let next = try await page(from: start + found.count)
            guard !next.values.isEmpty else { break }
            found += next.values; isLast = next.isLast == true
        }
        return IssueLog(found, isCut: isCut)
    }

    /// Who these issues are assigned to, by key. Neither an issue's links nor its subtasks tell that.
    func assignees(of keys: [String]) async throws -> [String: Assigned] {
        let keys = keys.compactMap(IssueQuery.key)
        var found: [String: Assigned] = [:]
        for start in stride(from: 0, to: keys.count, by: Self.bulkLimit) {
            var request = request("rest/api/3/issue/bulkfetch")
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: ["issueIdsOrKeys": Array(keys[start...].prefix(Self.bulkLimit)), "fields": ["assignee"]])
            let reply = try await JSONSerialization.jsonObject(with: send(request)) as? [String: Any]
            for issue in reply?["issues"] as? [[String: Any]] ?? [] {
                // Null is nobody. Without the field there is no telling.
                guard let key = issue["key"] as? String, let value = (issue["fields"] as? [String: Any])?["assignee"] else { continue }
                if value is NSNull { found[key] = .nobody } else if let person = Details.person(value) { found[key] = .person(person.name, avatar: person.avatar) }
            }
        }
        return found
    }

    /// Stands in for the inbox: my issues that changed lately. Jira doesn't say who changed what here.
    public func recentIssues() async throws -> [Notice] {
        let jql = "updated >= -7d AND (assignee = currentUser() OR reporter = currentUser() OR watcher = currentUser()) ORDER BY updated DESC"
        let data = try await send(request("rest/api/3/search/jql", query: [
            "jql": jql, "maxResults": "\(Self.feedSize)", "fields": "summary,status,updated"]))
        return try decode(SearchReply.self, data).issues.map { issue in
            let updated = issue.fields.updated ?? ""
            return Notice(id: "\(Notice.searchPrefix)\(issue.key)@\(updated)", source: .search, date: JiraDate.parse(updated), isRead: true,
                          message: localized("최근에 바뀐 이슈 · \(issue.fields.status?.name ?? "")"), actor: nil,
                          title: "\(issue.key) \(issue.fields.summary ?? "")", excerpt: nil,
                          url: site.issueURL(issue.key), issue: IssueLink(key: issue.key, commentID: nil))
        }
    }

    public func projectKeys() async throws -> [String] {
        struct Reply: Decodable { struct Project: Decodable { let key: String }; let values: [Project] }
        let data = try await send(request("rest/api/3/project/search", query: ["maxResults": "\(Self.projectLimit)", "orderBy": "-lastIssueUpdatedTime"]))
        return try decode(Reply.self, data).values.map(\.key)
    }

    /// Issues by key ("AB-12"), by number alone in any of `projects`, or by the words their title has,
    /// lately changed ones first.
    public func search(_ text: String, projects: [String]) async throws -> [Hit] {
        guard let query = IssueQuery(text, projects: projects) else { return [] }
        async let named = hits(byKey: query.byKey)
        async let titled = hits(query.byTitle)
        let first = try await named, keys = Set(first.map(\.key))
        return try await first + titled.filter { !keys.contains($0.key) }
    }

    /// What is assigned to me and not done, lately changed ones first.
    public func myWork() async throws -> [Hit] {
        try await hits("assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC", limit: Self.workLimit)
    }

    /// Of those, the ones under way. 4 is that category on every site; its name is translated.
    public func workUnderWay(limit: Int) async throws -> [Hit] {
        try await hits("assignee = currentUser() AND statusCategory = 4 ORDER BY updated DESC", limit: limit)
    }

    /// What someone else has to do and hasn't done, lately changed ones first.
    public func work(of account: String) async throws -> [Hit] {
        guard Colleague.isAccount(account) else { return [] }
        return try await hits("assignee = \"\(account)\" AND statusCategory != Done ORDER BY updated DESC", limit: Self.workLimit)
    }

    static let versionLimit = 100

    /// Whether this can be a version's ID. Nothing else gets into a search or an address.
    static func isVersion(_ id: String) -> Bool { id.wholeMatch(of: /[0-9]{1,18}/) != nil }

    /// What is in a version, lately changed issues first, each with whom it is assigned to.
    func work(in version: String) async throws -> VersionWork {
        guard Self.isVersion(version) else { return VersionWork(issues: []) }
        let data = try await send(request("rest/api/3/search/jql", query: [
            "jql": "fixVersion = \(version) ORDER BY updated DESC", "maxResults": "\(Self.versionLimit)", "fields": "summary,status,assignee"]))
        guard let reply = Self.object(data), let found = reply["issues"] as? [[String: Any]] else { throw JiraError.badResponse }
        let people = found.compactMap { item -> (String, Assigned)? in
            // Null is nobody. Without the field there is no telling.
            guard let key = item["key"] as? String, let value = (item["fields"] as? [String: Any])?["assignee"] else { return nil }
            return value is NSNull ? (key, .nobody) : Details.person(value).map { (key, .person($0.name, avatar: $0.avatar)) }
        }
        return VersionWork(issues: found.compactMap(Details.hit), assignees: Dictionary(people) { first, _ in first }, isCut: reply["nextPageToken"] is String)
    }

    /// The issues right below this one, first those made first.
    public func children(of key: String) async throws -> [Hit] {
        guard let key = IssueQuery.key(key) else { return [] }
        return try await hits("parent = \"\(key)\" ORDER BY created ASC", limit: Self.childLimit)
    }

    /// Those of the issues that there are.
    public func issues(_ keys: [String]) async throws -> [Hit] {
        let keys = keys.compactMap(IssueQuery.key)
        return try await hits(keys.isEmpty ? nil : IssueQuery.jql(keys: keys), limit: keys.count)
    }

    private func hits(byKey jql: String?) async throws -> [Hit] {
        do { return try await hits(jql) } catch JiraError.api { return [] } // How Jira may answer for a key of no project.
    }

    private func hits(_ jql: String?, limit: Int = searchLimit) async throws -> [Hit] {
        guard let jql else { return [] }
        let data = try await send(request("rest/api/3/search/jql", query: [
            "jql": jql, "maxResults": "\(limit)", "fields": "summary,status,issuetype,updated,duedate,parent"]))
        return try decode(SearchReply.self, data).issues.map {
            Hit(key: $0.key, summary: $0.fields.summary ?? "", type: $0.fields.issuetype?.name, status: $0.fields.status?.name ?? "",
                statusCategory: $0.fields.status?.statusCategory?.key, updated: JiraDate.parse($0.fields.updated), due: $0.fields.duedate,
                parent: $0.fields.parent.map { Hit.Parent(key: $0.key, summary: $0.fields?.summary ?? "", status: $0.fields?.status?.name ?? "", statusCategory: $0.fields?.status?.statusCategory?.key) })
        }
    }

    /// Nil for an answer without an issue.
    func preview(_ key: String) async throws -> IssuePreview? {
        guard let key = IssueQuery.key(key) else { return nil }
        let data = try await send(request("rest/api/3/issue/\(key)", query: ["fields": "summary,status,assignee,duedate,parent,description"]))
        return Self.object(data).flatMap(IssuePreview.init)
    }

    public func issue(_ key: String) async throws -> Issue {
        let data = try await send(request("rest/api/3/issue/\(key)", query: [
            // The start date and sprint are custom fields, whose IDs differ between sites.
            "fields": "*all,-comment,-worklog,-attachment", "expand": "renderedFields,editmeta,transitions,transitions.fields"]))
        let reply = try decode(IssueReply.self, data), object = Self.object(data) ?? [:]
        return Issue(key: reply.key, summary: reply.fields.summary ?? "", type: reply.fields.issuetype?.name,
                     status: reply.fields.status?.name ?? "", statusCategory: reply.fields.status?.statusCategory?.key,
                     priority: reply.fields.priority?.name, assignee: reply.fields.assignee?.displayName,
                     reporter: reply.fields.reporter?.displayName, updated: JiraDate.parse(reply.fields.updated),
                     description: .make(document: (object["fields"] as? [String: Any])?["description"],
                                        rendered: reply.renderedFields?.description, site: site, inSections: true),
                     details: Details(issue: object), id: object["id"] as? String,
                     mentions: (object["fields"] as? [String: Any])?["description"].map { ADF.mentions($0, site: site) } ?? [:])
    }

    /// Who reacted to which of these comments of one issue. Atlassian is still trying this query out, so it may go away.
    func reactors(issueID: String, comments: [String], cloudID: String) async throws -> [String: [Reactor]] {
        struct Reply: Decodable {
            struct Edge: Decodable { let node: User? }
            struct User: Decodable { let accountId: String?, name: String?, picture: String? }
            let edges: [Edge?]?
        }
        let ids = ([issueID] + comments).allSatisfy(Self.isNumber) ? comments : []
        guard !ids.isEmpty else { return [:] }
        let names = ids.indices.map { "$c\($0): ID!" }.joined(separator: ", ")
        let fields = ids.indices.map { """
        c\($0): graphStore_userReactedToIssueCommentInverse(id: $c\($0), first: \(Self.reactorLimit)) @optIn(to: "GraphStoreUserReactedToIssueComment") {
          edges { node { ... on User { accountId name picture } } }
        }
        """ }.joined(separator: "\n")
        let variables = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ("c\($0.offset)", "ari:cloud:jira:\(cloudID):issue-comment/\(issueID)/\($0.element)") })
        let reply: [String: Reply?] = try await graphQL("JiraAppReactors", "query JiraAppReactors(\(names)) {\n\(fields)\n}", variables, site: Self.ari(cloudID))
        return Dictionary(uniqueKeysWithValues: ids.enumerated().compactMap { place, id in
            // One person can react with several emojis.
            var seen: Set<String> = []
            let people = (reply["c\(place)"]??.edges ?? []).compactMap { $0?.node }.filter { seen.insert($0.accountId ?? "").inserted }
            let reactors = people.compactMap { user in user.name.flatMap { $0.isEmpty ? nil : Reactor(name: $0, avatar: AvatarURL.make(user.picture)) } }
            return reactors.isEmpty ? nil : (id, reactors)
        })
    }

    private static let reactorLimit = 50
    private static func isNumber(_ id: String) -> Bool { !id.isEmpty && id.allSatisfy { $0.isASCII && $0.isNumber } }

    /// The newest comments, in reading order.
    public func comments(_ key: String) async throws -> CommentPage {
        let data = try await send(request("rest/api/3/issue/\(key)/comment", query: [
            "orderBy": "-created", "maxResults": "\(Self.commentLimit)", "expand": "renderedBody"]))
        let reply = try decode(CommentsReply.self, data)
        let raw = Self.object(data)?["comments"] as? [[String: Any]] ?? []
        let comments = zip(reply.comments, raw).map { item, object in
            Comment(id: item.id, author: item.author?.displayName ?? localized("알 수 없는 사용자"),
                    avatar: AvatarURL.make(item.author?.avatarUrls?["48x48"]), created: JiraDate.parse(item.created),
                    edited: item.updated != nil && item.updated != item.created,
                    body: .make(document: object["body"], rendered: item.renderedBody, site: site),
                    parentID: Self.parentID(object), authorID: (object["author"] as? [String: Any])?["accountId"] as? String,
                    origin: (object["thirdPartyLink"] as? String).flatMap(SlackNote.message),
                    updated: item.updated, draft: Draft(document: object["body"]),
                    excerpt: object["body"].flatMap { ADF.line(ofComment: $0) } ?? HTML.line(item.renderedBody ?? ""), mentions: object["body"].map { ADF.mentions($0, site: site) } ?? [:])
        }
        return CommentPage(comments: comments.reversed(), total: reply.total)
    }

    public struct Posted: Equatable, Sendable {
        public let id: String
        public let parentID: String?
    }

    /// Throws `.unconfirmed` when Jira may have saved it without us hearing so. Jira's documentation doesn't
    /// mention `parentId`, so a reply is one only if the answer says so.
    public func addComment(_ draft: Draft, images: [DraftImage] = [], to key: String, parentID: String? = nil) async throws -> Posted {
        guard let body = draft.document(with: images) else { throw JiraError.api(localized("댓글이 비어 있습니다.")) }
        var content: [String: Any] = ["body": body]
        if let parentID { content["parentId"] = Int(parentID) ?? parentID }
        var request = request("rest/api/3/issue/\(key)/comment")
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: content)
        let data: Data
        do {
            data = try await send(request, isWrite: true)
        } catch JiraError.server {
            throw JiraError.unconfirmed
        }
        guard let created = Self.object(data), let id = created["id"] as? String else { throw JiraError.unconfirmed }
        return Posted(id: id, parentID: Self.parentID(created))
    }

    /// Whom an answer to this comment goes to. Jira has no answers to answers, so it is the start of the thread.
    func reply(to id: String, in key: String) async throws -> AppModel.Reply {
        guard id.wholeMatch(of: /[0-9]+/) != nil else { throw JiraError.badResponse }
        do {
            guard let comment = Self.object(try await send(request("rest/api/3/issue/\(key)/comment/\(id)"))) else { throw JiraError.badResponse }
            let author = Details.person(comment["author"])
            return AppModel.Reply(parentID: Self.parentID(comment) ?? id, author: author?.name ?? localized("알 수 없는 사용자"), avatar: author?.avatar)
        } catch JiraError.notFound { throw JiraError.comment(localized("댓글을 찾을 수 없습니다. 이미 지워졌거나 권한이 없습니다.")) }
    }

    /// Throws when the comment is gone or isn't as it was read.
    func checkComment(_ id: String, of key: String, updated: String?) async throws {
        try await aboutComment { _ = try await unchangedComment(at: "rest/api/3/issue/\(key)/comment/\(id)", updated: updated) }
    }

    private func unchangedComment(at path: String, updated: String?) async throws -> [String: Any] {
        guard let now = Self.object(try await send(request(path))) else { throw JiraError.badResponse }
        guard let updated, now["updated"] as? String == updated else {
            throw JiraError.comment(localized("그사이 이 댓글이 다른 곳에서 바뀌었습니다. 쓰던 글을 복사해 두고 수정을 취소한 뒤 다시 시작하세요."))
        }
        return now
    }

    /// `updated` is what the comment said when it was read; one changed since then is left alone.
    public func updateComment(_ id: String, of key: String, updated: String?, draft: Draft, images: [DraftImage] = []) async throws {
        guard let body = draft.document(with: images) else { throw JiraError.comment(localized("댓글이 비어 있습니다.")) }
        let path = "rest/api/3/issue/\(key)/comment/\(id)"
        try await aboutComment {
            let now = try await unchangedComment(at: path, updated: updated)
            var content: [String: Any] = ["body": body]
            // Sent back so a comment only some may read stays so. A reply has its parent's, and Jira refuses one with it.
            if let visibility = now["visibility"] as? [String: Any], Self.parentID(now) == nil { content["visibility"] = visibility }
            var request = request(path)
            request.httpMethod = "PUT"
            request.httpBody = try JSONSerialization.data(withJSONObject: content)
            _ = try await send(request, isWrite: true)
        }
    }

    public func deleteComment(_ id: String, of key: String) async throws {
        var request = request("rest/api/3/issue/\(key)/comment/\(id)")
        request.httpMethod = "DELETE"
        try await aboutComment { _ = try await send(request, isWrite: true) }
    }

    private func aboutComment(_ work: () async throws -> Void) async throws {
        do { try await work() } catch JiraError.server { throw JiraError.unconfirmed
        } catch JiraError.forbidden { throw JiraError.comment(localized("이 댓글을 바꿀 권한이 없습니다."))
        } catch JiraError.notFound { throw JiraError.comment(localized("댓글을 찾을 수 없습니다. 이미 지워졌거나 권한이 없습니다.")) }
    }

    /// A number, though the comments' own IDs are strings.
    private static func parentID(_ comment: [String: Any]) -> String? {
        (comment["parentId"] as? NSNumber)?.stringValue ?? comment["parentId"] as? String
    }

    // MARK: Details

    /// Throws `.unconfirmed` when Jira may have saved it without us hearing so.
    public func edit(_ edit: Edit, of issue: Issue) async throws {
        guard let body = edit.body(startField: issue.details.startField) else { throw JiraError.api(localized("이 사이트에 없는 항목입니다.")) }
        let isMove = if case .move = edit { true } else { false }
        var request = request("rest/api/3/issue/\(issue.key)" + (isMove ? "/transitions" : ""))
        request.httpMethod = isMove ? "POST" : "PUT"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            _ = try await send(request, isWrite: true)
        } catch JiraError.server {
            throw JiraError.unconfirmed
        } catch JiraError.forbidden {
            throw JiraError.api(localized("이 항목을 바꿀 권한이 없습니다."))
        }
    }

    func linkTypes() async throws -> [LinkType] {
        struct Reply: Decodable { let issueLinkTypes: [LinkType] }
        return try decode(Reply.self, try await send(request("rest/api/3/issueLinkType"))).issueLinkTypes
    }

    /// Throws `.unconfirmed` when Jira may have linked them without us hearing so. Twice the same link is one to Jira.
    func link(_ key: String, to other: String, as relation: Relation) async throws {
        var request = request("rest/api/3/issueLink")
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: relation.body(from: key, to: other))
        try await aboutLink { _ = try await send(request, isWrite: true) }
    }

    /// Throws `.notFound` when it is gone already, but also without the right to remove it.
    func removeLink(_ id: String) async throws {
        var request = request("rest/api/3/issueLink/\(id)")
        request.httpMethod = "DELETE"
        try await aboutLink { _ = try await send(request, isWrite: true) }
    }

    private func aboutLink(_ work: () async throws -> Void) async throws {
        do { try await work() } catch JiraError.server { throw JiraError.unconfirmed
        } catch JiraError.forbidden { throw JiraError.link(localized("이 티켓의 연결을 바꿀 권한이 없습니다.")) }
    }

    /// Those of the accounts that there are.
    public func colleagues(_ accounts: [String]) async throws -> [Colleague] {
        let accounts = accounts.filter(Colleague.isAccount)
        var found: [Colleague] = []
        for start in stride(from: 0, to: accounts.count, by: Self.colleagueLimit) {
            var request = request("rest/api/3/user/bulk", query: ["maxResults": "\(Self.colleagueLimit)"])
            request.url?.append(queryItems: accounts[start...].prefix(Self.colleagueLimit).map { URLQueryItem(name: "accountId", value: $0) })
            let reply = Self.object(try await send(request))
            found += (reply?["values"] as? [Any] ?? []).compactMap(Details.person).map(Colleague.init)
        }
        return found
    }

    private static let colleagueLimit = 50

    /// People whose name matches; for the assignee only those the issue can be given to.
    public func people(_ name: String, assignableTo key: String?) async throws -> [Choice] {
        try await people(name, at: key == nil ? "user/search" : "user/assignable/search", key: key)
    }

    /// People who can see the issue. Jira lists them only for a name; before one is typed, those it can be given to stand in.
    public func mentionable(_ name: String, in key: String) async throws -> [Choice] {
        try await people(name, at: name.isEmpty ? "user/assignable/search" : "user/viewissue/search", key: key)
    }

    private func people(_ name: String, at path: String, key: String?) async throws -> [Choice] {
        var query = ["query": name, "maxResults": "30"]
        query["issueKey"] = key
        let data = try await send(request("rest/api/3/\(path)", query: query))
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { throw JiraError.badResponse }
        return list.filter { $0["active"] as? Bool != false && $0["accountType"] as? String ?? "atlassian" == "atlassian" }.compactMap(Details.person)
    }

    public func labels() async throws -> [String] {
        struct Reply: Decodable { let values: [String] }
        return try decode(Reply.self, await send(request("rest/api/3/label", query: ["maxResults": "1000"]))).values
    }

    // MARK: Attachments

    /// Puts the file on the issue and gives its ID. Throws `.unconfirmed` when it may be there without us hearing so.
    func attach(_ image: DraftImage, to key: String, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        let boundary = "jibar-\(UUID().uuidString)"
        var request = request("rest/api/3/issue/\(key)/attachments")
        request.httpMethod = "POST"
        // Jira looks at the file before it answers.
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        // Without it Jira takes a form for a forged one.
        request.setValue("no-check", forHTTPHeaderField: "X-Atlassian-Token")
        let form = image.form(boundary: boundary)
        do {
            let (data, _) = try await exchange(request, isWrite: true) { try await transport.upload($0, form, progress: progress) }
            guard let files = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], let id = files.first?["id"] as? String, Self.isNumber(id) else { throw JiraError.unconfirmed }
            return id
        } catch JiraError.server { throw JiraError.unconfirmed
        } catch JiraError.forbidden { throw JiraError.comment(localized("이 티켓에 파일을 첨부할 권한이 없습니다.")) }
    }

    /// The ID by which a document names an attachment. Only the address Jira sends to for the file has it.
    func mediaID(ofAttachment id: String) async throws -> String {
        let (_, response) = try await exchange(request("rest/api/3/attachment/content/\(id)"), isWrite: false, takesRedirect: true) { (Data(), try await transport.head(of: $0)) }
        guard let address = response.value(forHTTPHeaderField: "Location"), let media = URL(string: address)?.path().firstMatch(of: /\/file\/([0-9a-fA-F-]{36})(?:\/|$)/) else {
            throw JiraError.comment(localized("Jira가 이미지의 주소를 알려 주지 않았습니다."))
        }
        return String(media.output.1)
    }

    func removeAttachment(_ id: String) async throws {
        var request = request("rest/api/3/attachment/\(id)")
        request.httpMethod = "DELETE"
        _ = try await send(request, isWrite: true)
    }

    // MARK: Images

    /// An image of this site for the issue page. The page names it with `IssuePage.imageScheme`.
    public func image(_ pageURL: URL) async throws -> (data: Data, type: String) {
        guard let url = IssuePage.siteImageURL(pageURL, site: site) else { throw JiraError.forbidden }
        var request = URLRequest(url: url)
        // Asked for images alone, Jira answers 406 for an attachment. The transport takes nothing else anyway.
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await exchange(request, isWrite: false) { try await transport.image($0, limit: Self.imageLimit) }
        return (data, response.mimeType ?? "")
    }

    // MARK: Requests

    private func request(_ path: String, query: [String: String] = [:]) -> URLRequest {
        var components = URLComponents(url: site.url.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // URLComponents leaves "+" alone, and a server reads it as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return URLRequest(url: components.url!)
    }

    private func send(_ request: URLRequest, isWrite: Bool = false) async throws -> Data {
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if request.httpBody != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return try await exchange(request, isWrite: isWrite, with: transport.send).0
    }

    private func exchange(_ request: URLRequest, isWrite: Bool, takesRedirect: Bool = false,
                          with send: (URLRequest) async throws -> (Data, HTTPURLResponse)) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await send(request)
        } catch let error as URLError {
            if error.code == .cancelled, !isWrite { throw CancellationError() }
            let neverSent: Set<URLError.Code> = [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed]
            throw isWrite && !neverSent.contains(error.code) ? JiraError.unconfirmed : .network(error.localizedDescription)
        }
        switch response.statusCode {
        case 200..<300: return (data, response)
        case 300..<400 where takesRedirect: return (data, response)
        case 401: throw JiraError.unauthorized
        case 403: throw JiraError.forbidden
        case 404: throw JiraError.notFound
        case 413: throw JiraError.comment(localized("이 사이트가 받는 크기보다 큽니다."))
        case 429:
            let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 120
            throw JiraError.rateLimited(retryAfter: min(max(wait, 1), 3600))
        case 400..<500: throw JiraError.api(Self.message(in: data) ?? "(\(response.statusCode))")
        default: throw JiraError.server(response.statusCode)
        }
    }

    private static func message(in data: Data) -> String? {
        struct Failure: Decodable { let errorMessages: [String]?; let errors: [String: String]? }
        guard let failure = try? JSONDecoder().decode(Failure.self, from: data) else { return nil }
        return failure.errorMessages?.first ?? failure.errors?.values.sorted().first
    }

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw JiraError.badResponse }
    }
}

// MARK: Replies

private struct GraphQLReply<T: Decodable>: Decodable {
    struct Problem: Decodable { let message: String? }
    let data: T?
    let errors: [Problem]?
}
private struct MarkData: Decodable {
    struct Notifications: Decodable {}
    let notifications: Notifications?
}
private struct UnreadData: Decodable {
    struct Notifications: Decodable { let unread: Feed? }
    struct Feed: Decodable { let nodes: [Node]; let pageInfo: InboxData.PageInfo? }
    struct Node: Decodable { let headNotification: Item }
    struct Item: Decodable { let notificationId: String; let timestamp: String? }
    let notifications: Notifications?
}
private struct InboxData: Decodable {
    struct Notifications: Decodable { let recent: Feed?; let unread: Feed? }
    struct Feed: Decodable { let nodes: [Node]; let pageInfo: PageInfo? }
    struct PageInfo: Decodable { let hasNextPage: Bool?; let endCursor: String? }
    struct Node: Decodable { let headNotification: InboxItem }
    let notifications: Notifications?
}
private struct InboxItem: Decodable {
    struct Content: Decodable {
        let type: String?; let message: String?; let url: String?; let bodyItems: [Body]?; let entity: Entity?; let actor: Person?
    }
    struct Body: Decodable { let document: Document? }
    struct Document: Decodable { let format: String?; let data: String? }
    struct Entity: Decodable { let title: String? }
    /// Nobody promises what these are, and one odd one mustn't cost the whole inbox.
    struct Attribute: Decodable {
        let key: String?, value: String?
        private enum Name: String, CodingKey { case key, value }

        init(from decoder: any Decoder) {
            let fields = try? decoder.container(keyedBy: Name.self)
            key = try? fields?.decode(String.self, forKey: .key); value = try? fields?.decode(String.self, forKey: .value)
        }
    }
    let notificationId: String; let timestamp: String?; let readState: String?; let category: String?; let content: Content
    let analyticsAttributes: [Attribute?]?

    /// The link of a reaction names the issue only. Which comment it was for stands here: ari:cloud:jira:SITE:comment/ID.
    var reactedComment: String? {
        guard content.type == "reacted", let object = analyticsAttributes?.compactMap(\.self).first(where: { $0.key == "objectResourceId" })?.value else { return nil }
        return object.wholeMatch(of: /ari:cloud:jira:.*comment\/(?:[0-9]+\/)?([0-9]+)/).map { String($0.output.1) }
    }
}
private struct Person: Decodable { let displayName: String?; let avatarURL: String?; let avatarUrls: [String: String]? }
private struct Named: Decodable { let name: String? }
private struct Status: Decodable {
    struct Category: Decodable { let key: String? }
    let name: String?; let statusCategory: Category?
}
private struct IssueReply: Decodable {
    struct Fields: Decodable {
        let summary: String?; let status: Status?; let assignee: Person?; let reporter: Person?
        let priority: Named?; let issuetype: Named?; let updated: String?; let duedate: String?; let parent: Parent?
    }
    struct Parent: Decodable {
        struct Fields: Decodable { let summary: String?; let status: Status? }
        let key: String; let fields: Fields?
    }
    struct Rendered: Decodable { let description: String? }
    let key: String; let fields: Fields; let renderedFields: Rendered?
}
private struct SearchReply: Decodable { let issues: [IssueReply] }
private struct CommentsReply: Decodable {
    struct Item: Decodable {
        let id: String; let author: Person?; let created: String?; let updated: String?; let renderedBody: String?
    }
    let comments: [Item]; let total: Int
}
