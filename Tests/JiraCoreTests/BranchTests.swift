import Foundation
import Testing
@testable import JiraCore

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
        try repo("a/b/deep", "AB-9", daysAgo: 0)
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
        #expect(found.map(\.name) == ["main", "fix/CD-3", "feature/AB-1", "away"])
        #expect(found.map(\.folder) == ["two", "one-w", "one", "far"])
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
        await quick.lookAtBranches()
        // The mark was moved, so nothing moves under it.
        #expect(quick.shown.map(\.key) == ["CD-3", "AB-1"] && quick.place == 0)
        quick.clear()
        // The one Jira doesn't know is left out.
        #expect(quick.shown.map(\.key) == ["AB-1", "AB-2", "CD-3"] && quick.shown.first?.summary == "제목 AB-1" && quick.branches.count == 2 && quick.place == 0)
        #expect(await quick.chosen()?.key == "AB-1")
        // Not among what is searched for.
        quick.text = "가"
        await quick.lookAtBranches()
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
        await quick.lookAtBranches()
        #expect(quick.shown.map(\.key) == ["AB-1", "AB-2", "CD-3"] && quick.place == 0)
        transport.on("/rest/api/3/search/jql", "{\"issues\":[\(["AB-404", "AB-1", "AB-2"].map { "{\"key\":\"\($0)\",\"fields\":{\"summary\":\"새로\"}}" }.joined(separator: ","))]}")
        await quick.lookAtBranches()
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
        let first = Task { await quick.lookAtBranches() }
        #expect(await waitUntil { asked("AB-1") == 1 })
        folder = root.appending(path: "b")
        await quick.lookAtBranches()
        #expect(quick.shown.map(\.key) == ["CD-3"])
        // Another login ends what is left of a look, too.
        gate.signal(); await first.value
        #expect(quick.shown.map(\.key) == ["CD-3"] && asked("AB-2") == 0)
        folder = root.appending(path: "a")
        let second = Task { await quick.lookAtBranches() }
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
        await quick.lookAtBranches()
        #expect(quick.branches.isEmpty)
        transport.on("/rest/api/3/search/jql", #"{"issues":[{"key":"OLD-5","fields":{"summary":"옛"}}]}"#)
        await quick.lookAtBranches()
        #expect(quick.shown.map(\.key) == ["OLD-5"])
        // Renamed since.
        transport.on("/rest/api/3/search/jql", #"{"issues":[{"key":"OLD-5","fields":{"summary":"새"}}]}"#)
        await quick.lookAtBranches()
        #expect(quick.shown.map(\.summary) == ["새"])
    }

    @Test func withoutAnAnswerWhatWasFoundStays() async throws {
        try repo("one", "AB-1", daysAgo: 1)
        transport.on("/rest/api/3/project/search", 500, "")
        model.connect(client(transport))
        let quick = QuickSearch(model) { self.root }
        await quick.lookAtBranches()
        #expect(quick.branches.isEmpty)
        transport.on("/rest/api/3/project/search", #"{"values":[{"key":"AB"}]}"#); transport.on("/rest/api/3/search/jql", 500, "")
        await quick.lookAtBranches()
        // By its branch until there is a title.
        #expect(quick.shown.map(\.summary) == ["AB-1"])
    }
}
