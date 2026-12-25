import Foundation
import Observation
import Testing
@testable import JiraCore

@MainActor @Suite struct NoticeGroupTests {
    let transport = FakeTransport()
    let model = AppModel()

    private func start(_ items: [(id: String, state: String)], connects: Bool = true) async {
        transport.on("/_edge/tenant_info", #"{"cloudId":"cloud"}"#)
        transport.on("JiraAppInbox", inbox(items))
        transport.on("/rest/api/3/issue/AB-1", issueJSON)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        transport.on("JiraAppMarkRead", #"{"data":{"notifications":{"markNotificationsByIdsAsRead":"ok"}}}"#)
        guard connects else { return }
        model.connect(client(transport))
        #expect(await waitUntil { model.notices.count == items.count })
    }

    private func notice(_ id: String, _ key: String?) -> Notice {
        Notice(id: id, source: .inbox, date: nil, isRead: false, message: "", actor: nil, title: "제목 \(id)", excerpt: nil, url: nil, issue: key.map { IssueLink(key: $0) })
    }

    @Test func puttingTogetherKeepsTheOrder() {
        let groups = NoticeGroup.groups([notice("a", "AB-1"), notice("b", nil), notice("c", "AB-2"), notice("d", "AB-1"), notice("e", nil)])
        #expect(groups.map(\.key) == ["AB-1", nil, "AB-2", nil])
        #expect(groups.map { $0.notices.map(\.id) } == [["a", "d"], ["b"], ["c"], ["e"]])
        #expect(groups[0].title == "제목 a" && NoticeGroup.groups([]).isEmpty)
    }

    @Test func arrowKeysStopAtTheEnds() {
        let ids = ["a", "b", "c"]
        #expect(ids.step(from: "a", by: 1) == "b" && ids.step(from: "b", by: -1) == "a")
        #expect(ids.step(from: "c", by: 1) == nil && ids.step(from: "a", by: -1) == nil)
        #expect(ids.step(from: nil, by: 1) == "a" && ids.step(from: "gone", by: -1) == "c" && [String]().step(from: nil, by: 1) == nil)
    }

    @Test func theOpenIssueIsKnownBest() async {
        await start([("a", "unread")])
        transport.on("/rest/api/3/search/jql", #"{"issues":[{"key":"AB-1","fields":{"summary":"s","status":{"name":"대기 중","statusCategory":{"key":"new"}}}}]}"#)
        await model.lookUpIssues(NoticeGroup.groups(model.notices))
        #expect(model.issue("AB-1")?.status == "대기 중" && model.issue("AB-2") == nil)
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.issue("AB-1")?.status == "작업 중" })
        // Also after another one is opened.
        model.openIssue(IssueLink(key: "AB-2"))
        #expect(model.issue("AB-1")?.status == "작업 중")
    }

    @Test func whoAskedTooEarlyHearsThatAllCanBeMarked() async {
        await confirmation { heard in
            #expect(withObservationTracking { model.canMarkAll } onChange: { heard() } == false)
            await start([("a", "unread")])
        }
        #expect(model.canMarkAll)
    }

    @Test func openingAGroupReadsAllOfIt() async {
        await start([("a", "unread"), ("b", "unread")])
        model.select(NoticeGroup.groups(model.notices)[0])
        #expect(await waitUntil { model.unreadCount == 0 && model.open?.issue != nil })
        #expect(model.selectedID == "a" && model.open?.focus == "77")
        // In one request: after another login there is nothing left to send.
        let asked = transport.requests("JiraAppMarkRead").map { (FakeTransport.body($0)["variables"] as? [String: Any])?["ids"] as? [String] }
        #expect(asked == [["a", "b"]])
    }

    @Test func aGroupThatCouldNotBeMarkedIsUnreadAgain() async {
        await start([("a", "unread"), ("b", "unread")])
        transport.on("JiraAppMarkRead", 500, "")
        model.select(NoticeGroup.groups(model.notices)[0])
        #expect(await waitUntil { model.listError != nil })
        #expect(model.unreadCount == 2)
    }

    @Test func aLookThatFailedDoesNotCount() async {
        transport.on("/_edge/tenant_info", 500, "")
        model.connect(client(transport))
        #expect(await waitUntil { model.listError != nil && !model.isRefreshing })
        transport.on("/rest/api/3/search/jql", 500, "")
        await model.refreshWork()
        await start([("a", "unread")], connects: false)
        transport.on("/rest/api/3/search/jql", #"{"issues":[]}"#)
        let before = transport.requests("JiraAppInbox").count
        // Two views ask; both wait for the one answer.
        async let first: Void = model.refreshIfOld()
        async let second: Void = model.refreshIfOld()
        _ = await (first, second)
        #expect(model.notices.map(\.id) == ["a"] && model.listError == nil)
        #expect(transport.requests("JiraAppInbox").count == before + 1)
        // The work that was looked at before is read again too.
        #expect(await waitUntil { model.work != nil })
    }

    @Test func looksUpTheIssuesAndKeepsThemWhenThatFails() async {
        await start([("a", "unread")])
        let groups = NoticeGroup.groups(model.notices + [notice("x", nil), notice("y", "nonsense\" OR 1")])
        transport.on("/rest/api/3/search/jql", #"{"issues":[{"key":"AB-1","fields":{"summary":"s","duedate":"2026-12-31","status":{"name":"검수 중","statusCategory":{"key":"indeterminate"}}}}]}"#)
        await model.lookUpIssues(groups)
        #expect(model.issues["AB-1"]?.status == "검수 중" && model.issues["AB-1"]?.due == "2026-12-31")
        #expect(transport.requests("/rest/api/3/search/jql").last?.url?.query()?.contains("nonsense") == false)
        // Another window, or the same one again, has nothing to ask until the list is read again.
        let asked = transport.requests("/rest/api/3/search/jql").count
        await model.lookUpIssues(groups)
        #expect(transport.requests("/rest/api/3/search/jql").count == asked)
        await model.refresh()
        for status in [500, 400] {
            transport.on("/rest/api/3/search/jql", status, "{}")
            await model.lookUpIssues(groups)
            #expect(model.issues["AB-1"] != nil)
        }
        #expect(transport.requests("/rest/api/3/search/jql").count == asked + 2)
        // It is gone, or not for me any more.
        transport.on("/rest/api/3/search/jql", #"{"issues":[]}"#)
        await model.lookUpIssues(groups)
        #expect(model.issues["AB-1"] == nil)
    }

    @Test func aLateAnswerDoesNotReplaceANewerOne() async {
        await start([("a", "unread")])
        let groups = NoticeGroup.groups(model.notices), path = "/rest/api/3/search/jql"
        func answer(_ status: String) -> String { #"{"issues":[{"key":"AB-1","fields":{"summary":"s","status":{"name":"\#(status)","statusCategory":{"key":"new"}}}}]}"# }
        let old = answer("전"), new = answer("후"), asked = transport.requests(path).count
        transport.on(path) { _ in Thread.sleep(forTimeInterval: 0.3); return (200, old) }
        async let late: Void = model.lookUpIssues(groups)
        #expect(await waitUntil { transport.requests(path).count == asked + 1 })
        transport.on(path, new)
        await model.refresh()
        await model.lookUpIssues(groups)
        #expect(model.issues["AB-1"]?.status == "후")
        await late
        #expect(model.issues["AB-1"]?.status == "후")
    }

    @Test func aNewIntervalCountsWhileTheWorkIsBeingRead() async {
        await start([("a", "unread")])
        transport.on("/rest/api/3/search/jql", #"{"issues":[]}"#)
        await model.refreshWork()
        #expect(await waitUntil { !transport.requests("/rest/api/3/myself").isEmpty })
        try? await Task.sleep(for: .milliseconds(50))
        transport.on("/rest/api/3/search/jql") { _ in Thread.sleep(forTimeInterval: 0.15); return (200, #"{"issues":[]}"#) }
        let work = transport.requests("/rest/api/3/search/jql").count
        model.interval = 600
        #expect(await waitUntil { transport.requests("/rest/api/3/search/jql").count == work + 1 })
        let before = transport.requests("JiraAppInbox").count
        model.interval = 300
        #expect(await waitUntil { transport.requests("JiraAppInbox").count == before + 1 })
    }

    @Test func aNewIntervalLooksAtOnce() async {
        await start([("a", "unread")])
        // The first look is over once the account is known and the wait began.
        #expect(await waitUntil { !transport.requests("/rest/api/3/myself").isEmpty })
        try? await Task.sleep(for: .milliseconds(50))
        let before = transport.requests("JiraAppInbox").count
        model.interval = 600
        #expect(await waitUntil { transport.requests("JiraAppInbox").count == before + 1 })
        model.interval = 600
        try? await Task.sleep(for: .milliseconds(50))
        #expect(transport.requests("JiraAppInbox").count == before + 1)
    }

    @Test func aFreshListIsNotReadAgain() async {
        await start([("a", "unread")])
        let before = transport.requests("JiraAppInbox").count
        await model.refreshIfOld()
        #expect(transport.requests("JiraAppInbox").count == before)
    }
}
