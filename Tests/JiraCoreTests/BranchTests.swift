import Foundation
import Testing
@testable import JiraCore

private func work(_ items: [(String, String)]) -> String {
    "{\"issues\":[\(items.map { "{\"key\":\"\($0.0)\",\"fields\":{\"summary\":\"일\",\"status\":{\"name\":\"상태\",\"statusCategory\":{\"key\":\"\($0.1)\"}}}}" }.joined(separator: ","))]}"
}

@MainActor @Suite final class BranchTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "BranchTests-\(UUID().uuidString)")
    let transport = FakeTransport(), model = AppModel()

    init() {
        transport.on("/rest/api/3/project/search", #"{"values":[{"key":"AB"},{"key":"CD"}]}"#)
        transport.on("/rest/api/3/search/jql") { request in
            let query = request.url!.query()!
            let keys = ["AB-1", "AB-2", "CD-3"].filter(query.contains)
            return (200, "{\"issues\":[\(keys.map { "{\"key\":\"\($0)\",\"fields\":{\"summary\":\"제목 \($0)\"}}" }.joined(separator: ","))]}")
        }
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    private func write(_ text: String, _ path: String, daysAgo: Double = 0) throws {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-daysAgo * 86400)], ofItemAtPath: file.path)
    }

    private func repo(_ path: String, _ branch: String, daysAgo: Double) throws { try write("ref: refs/heads/\(branch)\n", "\(path)/.git/HEAD", daysAgo: daysAgo) }

    @Test func readsRepositoriesAndTheirWorktrees() throws {
        try repo("one", "feature/AB-1", daysAgo: 3)
        try repo("group/two", "main", daysAgo: 5)
        try repo("a/b/deep", "AB-9", daysAgo: 6)
        try repo("a/b/c/deeper", "AB-10", daysAgo: 0)
        try repo("one/inside", "AB-8", daysAgo: 0)
        // Used since the checkout.
        try write("x", "group/two/.git/logs/HEAD", daysAgo: 1)
        // In the folder, elsewhere, deleted, and with no branch.
        try write("ref: refs/heads/fix/CD-3\n", "one/.git/worktrees/w/HEAD", daysAgo: 2)
        try write(root.appending(path: "one-w/.git").path + "\n", "one/.git/worktrees/w/gitdir")
        try write("gitdir: \(root.appending(path: "one/.git/worktrees/w").path)\n", "one-w/.git")
        try write("ref: refs/heads/away\n", "one/.git/worktrees/v/HEAD", daysAgo: 4)
        try write("../../../../.hidden/far/.git\n", "one/.git/worktrees/v/gitdir")
        try write("gitdir: x\n", ".hidden/far/.git")
        try write("ref: refs/heads/gone\n", "one/.git/worktrees/g/HEAD")
        try write("/nowhere/.git\n", "one/.git/worktrees/g/gitdir")
        try write("0123456789abcdef\n", "three/.git/HEAD")
        let found = RepoBranch.scan(root)
        #expect(found.map(\.name) == ["main", "fix/CD-3", "feature/AB-1", "away", "AB-9"])
        #expect(found.map(\.folder) == ["two", "one-w", "one", "far", "deep"])
        #expect(RepoBranch.scan(root.appending(path: "one")).count == 3 && RepoBranch.scan(root.appending(path: "none")).isEmpty)
    }

    @Test func findsTheIssueInAName() {
        func key(_ name: String, _ projects: [String] = ["AB", "A_B", "WEB"]) -> String? { RepoBranch(folder: "", name: name, used: .now).key(projects: projects) }
        #expect(key("feature/AB-12-attach") == "AB-12" && key("fix_ab-7") == "AB-7" && key("a_b-3/AB-1") == "A_B-3")
        #expect(key("CAB-12") == nil && key("AB-x") == nil && key("main") == nil && key("AB-1", []) == nil)
        #expect(key("release/web-2026-12-24", ["AB"]) == nil)
        // A project beyond those that were read.
        func other(_ name: String) -> String? { RepoBranch(folder: "", name: name, used: .now).key(projects: ["AB"], areAll: false) }
        #expect(other("fix/OLD-5") == "OLD-5" && other("OLD-5/ab-1") == "AB-1" && other("web-2026") == nil)
    }

    @Test func aNameWithoutAnIssueGoesByTheLastCommitMadeThere() async throws {
        func log(_ entries: [(days: Double, what: String)]) -> String {
            entries.map { "0 1 A B <a@b.c> \(Int(Date.now.timeIntervalSince1970 - $0.days * 86400)) +0900\t\($0.what)\n" }.joined()
        }
        try repo("one", "login", daysAgo: 1)
        try write(log([(3, "branch: Created from main"), (2, "commit: ab-1 로그인"), (1.5, "commit (amend): CD-3 로그인"), (1, "commit: 오타"),
                       (0.5, "commit (merge): Merge branch 'AB-2'"), (0.4, "pull: AB-2")]), "one/.git/logs/refs/heads/login")
        // Its log is in the repository's folder.
        try write("ref: refs/heads/fix/menu\n", "one/.git/worktrees/w/HEAD", daysAgo: 2)
        try write(root.appending(path: "one-w/.git").path + "\n", "one/.git/worktrees/w/gitdir")
        try write("gitdir: \(root.appending(path: "one/.git/worktrees/w").path)\n", "one-w/.git")
        try write("../..\n", "one/.git/worktrees/w/commondir")
        try write(String(repeating: "x", count: 1 << 20) + "\n" + log([(2, "commit (initial): [AB-2] 메뉴")] + Array(repeating: (1, "pull: Fast-forward"), count: 1000)), "one/.git/logs/refs/heads/fix/menu")
        // Too long ago, and named otherwise.
        try repo("two", "main", daysAgo: 3); try write(log([(31, "commit: AB-4")]), "two/.git/logs/refs/heads/main")
        try repo("three", "AB-1", daysAgo: 4); try write(log([(1, "commit: AB-5")]), "three/.git/logs/refs/heads/AB-1")
        model.connect(client(transport))
        let all = try await model.branchIssues(in: root)
        #expect(all.map(\.key) == ["CD-3", "AB-2", "AB-1"])
        // What only looks like a key doesn't hide one of a known project.
        try write(log([(2, "commit: ab-7 로그인"), (1, "commit: UTF-8 인코딩")]), "one/.git/logs/refs/heads/login")
        let login = try #require(RepoBranch.scan(root).first { $0.name == "login" })
        #expect(login.key(projects: ["AB"], areAll: false) == "AB-7" && login.key(projects: ["CD"], areAll: false) == "UTF-8" && login.key(projects: ["CD"]) == nil)
        // The same when only the worktree is in the folder.
        let one = try await model.branchIssues(in: root.appending(path: "one-w"))
        #expect(one.map(\.key) == ["AB-2"])
    }

    @Test func withoutABranchMyWorkUnderWayComesFirst() async throws {
        transport.on("/rest/api/3/search/jql") { request in
            let query = request.url!.query()!
            return (200, query.contains("assignee") ? work([("CD-1", "indeterminate"), ("CD-2", "indeterminate"), ("CD-3", "indeterminate")])
                : query.contains("AB-1") ? work([("AB-1", "new")]) : work([]))
        }
        model.connect(client(transport))
        var folder: URL?
        let quick = QuickSearch(model) { folder }
        await quick.lookAtWork()
        #expect(quick.shown.map(\.key) == ["CD-1", "CD-2", "CD-3"] && quick.current.count == 3 && quick.branches.isEmpty)
        // A folder with none, then with one.
        folder = root
        await quick.lookAtWork()
        #expect(quick.shown.map(\.key) == ["CD-1", "CD-2", "CD-3"])
        try repo("one", "AB-1", daysAgo: 1)
        await quick.lookAtWork()
        #expect(quick.shown.map(\.key) == ["AB-1"] && quick.branches.count == 1)
        // What was under way before is not shown for another folder, nor once the branch is gone.
        folder = root.appending(path: "elsewhere"); quick.clear()
        #expect(quick.shown.isEmpty)
        folder = nil; quick.clear()
        #expect(quick.shown.isEmpty)
        folder = root
        await quick.lookAtWork()
        #expect(transport.requests("/rest/api/3/search/jql").contains { $0.url!.query()!.contains("maxResults=3") })
        // Another folder while it is open, with an issue marked.
        quick.move(by: 1); folder = root.appending(path: "elsewhere")
        transport.on("/rest/api/3/search/jql", 503, "")
        await quick.lookAtWork()
        #expect(quick.shown.isEmpty)
        folder = root; transport.on("/rest/api/3/search/jql", work([("AB-1", "new")]))
        await quick.lookAtWork()
        // Another login while it is open: what is listed is not that one's, nor may return open it.
        model.connect(client(transport, email: "x@y.z"))
        #expect(quick.shown.isEmpty)
        #expect(await quick.chosen() == nil)
        await quick.lookAtWork()
        #expect(quick.shown.map(\.key) == ["AB-1"])
    }

    @Test func theLastBranchesComeFirstAndOnce() async throws {
        for (index, name) in ["AB-1", "main", "x/AB-1", "CD-3", "AB-2", "AB-4"].enumerated() { try repo("r\(index)", name, daysAgo: Double(index)) }
        try repo("old", "AB-5", daysAgo: 40)
        model.connect(client(transport))
        let found = try await model.branchIssues(in: root)
        #expect(found.map(\.key) == ["AB-1", "CD-3", "AB-2", "AB-4"] && found.first?.branch.folder == "r0")
    }

    @Test func thePanelShowsThemAboveTheRecentOnes() async throws {
        try repo("one", "AB-1", daysAgo: 1); try repo("two", "AB-404", daysAgo: 2); try repo("three", "AB-2", daysAgo: 3)
        for key in ["AB-1", "CD-3"] {
            transport.on("/rest/api/3/issue/\(key)", issueJSON.replacingOccurrences(of: "AB-1", with: key)); transport.on("/rest/api/3/issue/\(key)/comment", commentsJSON)
        }
        model.connect(client(transport))
        for key in ["AB-1", "CD-3"] { model.openIssue(IssueLink(key: key)); #expect(await waitUntil { model.open?.isLoading == false }) }
        var folder: URL? = root
        let quick = QuickSearch(model) { folder }
        #expect(quick.shown.map(\.key) == ["CD-3", "AB-1"])
        quick.move(by: -1)
        await quick.lookAtWork()
        // The mark was moved, so nothing moves under it.
        #expect(quick.shown.map(\.key) == ["CD-3", "AB-1"] && quick.place == 0)
        quick.clear()
        // The one Jira doesn't know is left out.
        #expect(quick.shown.map(\.key) == ["AB-1", "AB-2", "CD-3"] && quick.shown.first?.summary == "제목 AB-1" && quick.branches.count == 2 && quick.place == 0)
        #expect(await quick.chosen()?.key == "AB-1")
        // Not among what is searched for.
        quick.text = "가"
        await quick.lookAtWork()
        #expect(quick.shown == quick.hits)
        folder = nil; quick.clear()
        #expect(quick.branches.isEmpty && quick.shown.count == 2)
        folder = root
        model.connect(client(transport, email: "x@y.z")); quick.clear()
        #expect(quick.branches.isEmpty)
    }

    @Test func anIssueThatIsMissingMakesRoomAndIsAskedForAgain() async throws {
        for (index, key) in ["AB-404", "AB-1", "AB-2", "CD-3"].enumerated() { try repo("r\(index)", key, daysAgo: Double(index)) }
        model.connect(client(transport))
        let quick = QuickSearch(model) { self.root }
        await quick.lookAtWork()
        #expect(quick.shown.map(\.key) == ["AB-1", "AB-2", "CD-3"] && quick.place == 0)
        transport.on("/rest/api/3/search/jql", "{\"issues\":[\(["AB-404", "AB-1", "AB-2"].map { "{\"key\":\"\($0)\",\"fields\":{\"summary\":\"새로\"}}" }.joined(separator: ","))]}")
        await quick.lookAtWork()
        #expect(quick.shown.map(\.key) == ["AB-404", "AB-1", "AB-2"] && quick.shown.first?.summary == "새로")
    }

    @Test func aLookThatWasOvertakenChangesNothing() async throws {
        try repo("a/one", "AB-1", daysAgo: 1); try repo("a/two", "AB-2", daysAgo: 2); try repo("b/one", "CD-3", daysAgo: 1)
        let gate = DispatchSemaphore(value: 0), sent = transport
        transport.on("/rest/api/3/search/jql") { request in
            let query = request.url!.query()!
            if query.contains("AB-1") { gate.wait() }
            return (200, #"{"issues":[{"key":"CD-3","fields":{"summary":"셋"}}]}"#)
        }
        func asked(_ key: String) -> Int { sent.requests("/rest/api/3/search/jql").count { $0.url!.query()!.contains(key) } }
        model.connect(client(transport))
        var folder = root.appending(path: "a")
        let quick = QuickSearch(model) { folder }
        let first = Task { await quick.lookAtWork() }
        #expect(await waitUntil { asked("AB-1") == 1 })
        folder = root.appending(path: "b")
        await quick.lookAtWork()
        #expect(quick.shown.map(\.key) == ["CD-3"])
        // Another login ends what is left of a look, too.
        gate.signal(); await first.value
        #expect(quick.shown.map(\.key) == ["CD-3"] && asked("AB-2") == 0)
        folder = root.appending(path: "a")
        let second = Task { await quick.lookAtWork() }
        #expect(await waitUntil { asked("AB-1") == 2 })
        model.connect(client(transport, email: "x@y.z"))
        gate.signal(); await second.value
        #expect(asked("AB-2") == 0)
        quick.clear()
        #expect(quick.branches.isEmpty)
    }

    @Test func aProjectThatIsNotListedNeedsAnAnswer() async throws {
        try repo("one", "release/WEB-2026-12-24", daysAgo: 1); try repo("two", "OLD-5", daysAgo: 2)
        let projects = (1...JiraClient.projectLimit).map { "{\"key\":\"P\($0)\"}" }.joined(separator: ",")
        transport.on("/rest/api/3/project/search", "{\"values\":[\(projects)]}")
        transport.on("/rest/api/3/search/jql", 500, "")
        model.connect(client(transport))
        let quick = QuickSearch(model) { self.root }
        await quick.lookAtWork()
        #expect(quick.branches.isEmpty)
        transport.on("/rest/api/3/search/jql", #"{"issues":[{"key":"OLD-5","fields":{"summary":"옛"}}]}"#)
        await quick.lookAtWork()
        #expect(quick.shown.map(\.key) == ["OLD-5"])
        // Renamed since.
        transport.on("/rest/api/3/search/jql", #"{"issues":[{"key":"OLD-5","fields":{"summary":"새"}}]}"#)
        await quick.lookAtWork()
        #expect(quick.shown.map(\.summary) == ["새"])
    }

    @Test func withoutAnAnswerWhatWasFoundStays() async throws {
        try repo("one", "AB-1", daysAgo: 1)
        transport.on("/rest/api/3/project/search", 500, "")
        model.connect(client(transport))
        let quick = QuickSearch(model) { self.root }
        await quick.lookAtWork()
        #expect(quick.branches.isEmpty)
        transport.on("/rest/api/3/project/search", #"{"values":[{"key":"AB"}]}"#); transport.on("/rest/api/3/search/jql", 500, "")
        await quick.lookAtWork()
        // By its branch until there is a title.
        #expect(quick.shown.map(\.summary) == ["AB-1"])
    }
}
