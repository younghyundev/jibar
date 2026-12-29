import Foundation
import Testing
@testable import JiraCore

private func item(_ field: String, _ old: String?, _ new: String?, from: String? = nil, to: String? = nil, id: String? = nil) -> IssueHistory.Item {
    IssueHistory.Item(field: field, fieldId: id ?? field, from: from, to: to, fromString: old, toString: new)
}
private func history(_ items: [IssueHistory.Item], by author: String? = "홍길동", at time: String = "2026-12-24T06:53:41.000Z") -> IssueHistory {
    IssueHistory(id: time + (author ?? ""), author: .init(displayName: author), created: time, items: items)
}

@Suite struct ChangeTests {
    private func lines(_ items: IssueHistory.Item...) -> [String] { history(items).changes.map(\.line) }

    @Test func tellsTheOldAndTheNewValue() {
        #expect(lines(item("status", "작업 중", "검수 중", from: "3", to: "4")) == ["상태 작업 중 → 검수 중"])
        #expect(lines(item("assignee", nil, "이하늘")) == ["담당자 이하늘"])
        #expect(lines(item("assignee", "이하늘", nil)) == ["담당자 이하늘 → 없음"])
        #expect(lines(item("labels", "", "web")) == ["레이블 web"])
    }

    @Test func writesDaysAsDays() {
        let year = Calendar.current.component(.year, from: .now)
        #expect(lines(item("duedate", "\(year)-12-24 00:00:00.0", "\(year)-12-31 00:00:00.0", from: "\(year)-12-24", to: "\(year)-12-31")) == ["기한 12월 24일 → 12월 31일"])
        // A date of the site's own, with a time.
        #expect(lines(item("Actual end", nil, "31/12월/99 9:00 오전", to: "\(year)-12-31T09:00:00+0900", id: "customfield_1")) == ["Actual end " + JiraDay.shortTime(JiraDate.parse("\(year)-12-31T09:00:00+0900")!)])
        #expect(JiraDay.shortTime(.now) != JiraDay.shortTime(.now.addingTimeInterval(3600)))
    }

    @Test func ofALongTextOnlyThatItChanged() {
        #expect(lines(item("description", "전", "후")) == ["본문 수정"])
        #expect(lines(item("메모", "가", String(repeating: "나", count: 200), id: "customfield_2")) == ["메모 수정"])
        #expect(lines(item("메모", nil, "한 줄\n두 줄", id: "customfield_2")) == ["메모 수정"])
        #expect(history([item("description", "전", "후")]).changes[0].value == nil)
        #expect(lines(item("summary", "옛 제목", "새 제목")) == ["제목 새 제목"])
    }

    @Test func putsTheValuesOfOneFieldTogether() {
        #expect(lines(item("Fix Version", "WEB 1", nil, from: "1", id: "fixVersions"), item("Fix Version", nil, "WEB 2", to: "2", id: "fixVersions")) == ["수정 버전 WEB 1 → WEB 2"])
        #expect(lines(item("Attachment", nil, "a.png", id: "attachment"), item("Attachment", nil, "b.png", id: "attachment")) == ["첨부 파일 a.png, b.png"])
        #expect(lines(item("대상 지역", "서울", nil, from: "1", id: "customfield_5")) == ["대상 지역 서울 삭제"])
        // The others may still be there.
        #expect(lines(item("Fix Version", "WEB 1", nil, from: "1", id: "fixVersions")) == ["수정 버전 WEB 1 삭제"])
    }

    @Test func knowsJirasOwnWays() {
        // Resolved by the change of status, and moved in the board.
        #expect(lines(item("resolution", nil, "Done"), item("status", "검수 중", "완료"), item("Rank", "", "Ranked higher", id: "customfield_3")) == ["상태 검수 중 → 완료"])
        #expect(lines(item("resolution", nil, "Done")) == ["해결 결과 Done"])
        // An issue keeps the sprints it was in.
        #expect(lines(item("Sprint", "S 1", "S 1, S 2", from: "1", to: "1, 2", id: "customfield_4")) == ["스프린트 S 1 → S 2"])
        #expect(lines(item("Sprint", "", "S 1", from: "", to: "1", id: "customfield_4")) == ["스프린트 S 1"])
        // Taken out of the current one, it isn't back in the last.
        #expect(lines(item("Sprint", "S 1, S 2", "S 1", from: "1, 2", to: "1", id: "customfield_4")) == ["스프린트 S 2 → 없음"])
        #expect(lines(item("Sprint", "S 1, S 2", "S 1, S 3", from: "1, 2", to: "1, 3", id: "customfield_4")) == ["스프린트 S 2 → S 3"])
        let many = (1...20).map { "Sprint \($0)" }
        #expect(lines(item("Sprint", many.dropLast().joined(separator: ", "), many.joined(separator: ", "), id: "customfield_4")) == ["스프린트 Sprint 19 → Sprint 20"])
        #expect(lines(item("Link", nil, "This issue relates to AB-2", from: "", to: "AB-2", id: "Link")) == ["연결된 이슈 AB-2"])
        #expect(lines(item("Link", nil, "This issue relates to AB-2", to: "AB-2", id: "Link")) == ["연결된 이슈 AB-2"])
    }

    private func changes(for notices: [Notice], in histories: [IssueHistory]) -> [Notice.ID: [Change]] { IssueHistory.matches(for: notices, in: histories).mapValues(\.changes) }
    private func notice(_ id: String, at time: String) -> Notice {
        Notice(id: id, source: .inbox, date: JiraDate.parse("2026-12-24T06:53:\(time)Z"), isRead: false, message: "", actor: "홍길동", title: "", excerpt: nil, url: nil, issue: nil)
    }

    @Test func findsTheChangeOfTheSamePersonAtTheSameTime() {
        let mine = history([item("status", "가", "나")])
        let others = [history([item("status", "나", "다")], by: "이하늘"), history([item("priority", "1", "2")], at: "2026-12-24T06:53:39.000Z"), mine]
        #expect(changes(for: [notice("n", at: "41.400")], in: others) == ["n": mine.changes])
        #expect(changes(for: [notice("n", at: "40.500")], in: [mine]) == ["n": mine.changes])
        #expect(changes(for: [notice("n", at: "46.000")], in: [mine]).isEmpty)
        #expect(changes(for: [notice("n", at: "41.400")], in: [history([item("status", "가", "나")], by: nil)]).isEmpty)
    }

    @Test func aNewPlaceInTheBoardHidesNothing() {
        let moved = history([item("Rank", "", "Ranked higher", id: "customfield_3")], at: "2026-12-24T06:53:41.300Z"), mine = history([item("status", "가", "나")])
        #expect(changes(for: [notice("n", at: "41.400")], in: [moved, mine]) == ["n": mine.changes])
    }

    @Test func oneChangeRightAfterAnotherIsNotToldTwice() {
        let first = history([item("duedate", "가", "나")], at: "2026-12-24T06:53:10.000Z"), second = history([item("assignee", "다", "라")], at: "2026-12-24T06:53:11.000Z")
        // Both came nearer to the second change.
        #expect(changes(for: [notice("a", at: "11.200"), notice("b", at: "11.500")], in: [second, first]) == ["a": first.changes, "b": second.changes])
        // The second change isn't there yet, or was only a new place in the board.
        #expect(changes(for: [notice("a", at: "10.200"), notice("b", at: "11.500")], in: [first]) == ["a": first.changes])
        // The later one came nearer to the first change.
        let later = history([item("assignee", "다", "라")], at: "2026-12-24T06:53:10.600Z")
        #expect(changes(for: [notice("a", at: "10.100"), notice("b", at: "10.200")], in: [later, first]) == ["a": first.changes, "b": later.changes])
        #expect(changes(for: [notice("a", at: "10.100"), notice("b", at: "10.200")], in: [first]).count == 1)
    }

    @Test func aBannerTellsAFewOfThem() {
        var notice = BannerStyle.sample(actor: "홍길동", message: "님이 작업을 업데이트했습니다", title: "제목", excerpt: "")
        notice = Notice(id: "n", source: .inbox, date: nil, isRead: false, message: notice.message, actor: notice.actor, title: "제목", excerpt: nil, url: nil, issue: nil)
        notice.changes = (1...5).map { Change(field: "칸 \($0)", old: nil, new: "값") }
        #expect(BannerStyle.full.text(for: notice) == .init(title: "홍길동 님이 작업을 업데이트했습니다", subtitle: "제목", body: "칸 1 값\n칸 2 값\n칸 3 값\n외 2개"))
        #expect(BannerStyle.short.text(for: notice).body.isEmpty && !BannerStyle.hidden.text(for: notice).body.contains("값"))
    }
}

/// Does this while Jira's answer is awaited, however long it takes.
private func whileWaiting(_ work: @escaping @MainActor @Sendable () async -> Void) {
    let done = DispatchSemaphore(value: 0)
    Task { @MainActor in await work(); done.signal() }
    _ = done.wait(timeout: .now() + 10)
}

@MainActor @Suite struct ChangeLookupTests {
    let transport = FakeTransport()
    let model = AppModel()
    private let path = "POST /rest/api/3/issue/bulkfetch"

    private func update(_ id: String, at time: String = "2026-12-24T06:53:41.400Z", state: String = "unread") -> String {
        #"{"headNotification":{"notificationId":"\#(id)","timestamp":"\#(time)","readState":"\#(state)","category":"watching","content":{"type":"updated","message":"홍길동 님이 작업을 업데이트했습니다","url":"https://example.atlassian.net/browse/AB-1","bodyItems":[],"entity":{"title":"제목"},"actor":{"displayName":"홍길동"}}}}"#
    }
    private func look(_ updates: String...) {
        transport.on("JiraAppInbox", #"{"data":{"notifications":{"recent":{"nodes":[\#(updates.joined(separator: ","))]},"unread":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}"#)
    }
    private func answer(_ histories: (id: Int, minute: Int, to: String)...) -> String {
        let histories = histories.map { #"{"id":"\#($0.id)","author":{"displayName":"홍길동"},"created":"2026-12-24T15:\#($0.minute):41.000+0900","items":[{"field":"status","fieldId":"status","from":"1","to":"2","fromString":"대기 중","toString":"\#($0.to)"}]}"# }
        return #"{"issues":[{"key":"AB-1","changelog":{"histories":[\#(histories.joined(separator: ","))]}}]}"#
    }
    private let later = "2026-12-24T06:55:41.300Z"
    private func start(_ updates: String...) async {
        transport.on("/_edge/tenant_info", #"{"cloudId":"cloud"}"#)
        look(updates.joined(separator: ","))
        model.connect(client(transport))
        #expect(await waitUntil { model.hasLooked && !model.isRefreshing })
    }

    @Test func fillsTheListAndTheBannersOnce() async {
        transport.on(path, answer((1, 53, "작업 중")))
        var fresh: [Notice] = []
        model.onNew = { fresh += $0 }
        await start(update("a"))
        let first = Change(field: "상태", old: "대기 중", new: "작업 중"), second = Change(field: "상태", old: "대기 중", new: "완료")
        #expect(model.notices.map(\.changes) == [[first]] && model.notices[0].sentence == "홍길동 님이 작업을 업데이트했습니다")
        await model.refresh()
        #expect(transport.requests(path).count == 1 && model.notices[0].changes == [first] && fresh.isEmpty)
        look(update("b", at: later), update("a"))
        transport.on(path, answer((2, 55, "완료"), (1, 53, "작업 중")))
        await model.refresh()
        #expect(fresh.map(\.id) == ["b"] && fresh[0].changes == [second] && model.notices.map(\.changes) == [[second], [first]])
        #expect(transport.requests(path).count == 2 && FakeTransport.body(transport.requests(path)[0])["issueIdsOrKeys"] as? [String] == ["AB-1"])
    }

    @Test func oneChangeIsNotToldAgainAtALaterLook() async {
        transport.on(path, answer((1, 53, "작업 중")))
        var fresh: [Notice] = []
        model.onNew = { fresh += $0 }
        await start(update("a"))
        look(update("b"), update("a"))
        await model.refresh()
        #expect(fresh.map(\.id) == ["b"] && model.notices.map(\.changes.count) == [0, 1])
    }

    @Test func bringsInTheRestWhenTheLastWasReadMeanwhile() async {
        transport.on(path, answer((1, 53, "작업 중")))
        transport.on("JiraAppMarkRead", #"{"data":{"notifications":{"markNotificationsByIdsAsRead":"ok"}}}"#)
        await start()
        transport.on("JiraAppInbox", #"{"data":{"notifications":{"recent":{"nodes":[\#(update("a"))]},"unread":{"pageInfo":{"hasNextPage":true},"nodes":[]}}}}"#)
        let model = model, looks = transport.requests("JiraAppInbox").count
        transport.on(path) { [text = answer((1, 53, "작업 중"))] _ in
            whileWaiting { await model.markRead("a") }
            return (200, text)
        }
        await model.refresh()
        #expect(transport.requests("JiraAppInbox").count == looks + 2 && !model.isRefreshing && model.unreadCount == 0)
    }

    @Test func withoutAnAnswerTheNoticeStillComes() async {
        transport.on(path, 500, "{}")
        var fresh: [Notice] = []
        model.onNew = { fresh += $0 }
        await start(update("a"))
        look(update("b"), update("a"))
        await model.refresh()
        #expect(fresh.map(\.id) == ["b"] && fresh[0].changes.isEmpty && model.listError == nil && model.phase == .ready)
        // The next banners don't wait for one that doesn't answer.
        #expect(transport.requests(path).count == 1)
    }

    @Test func asksAgainOnlyWhileTheHistoryMayBeLate() async {
        transport.on(path, #"{"issues":[]}"#)
        await start(update("a"))
        await model.refresh()
        #expect(transport.requests(path).count == 1)
        look(update("b", at: Date.now.ISO8601Format()))
        await model.refresh(); await model.refresh()
        #expect(transport.requests(path).count == 3)
    }

    @Test func aBannerDoesNotComeForWhatWasReadMeanwhile() async {
        transport.on(path, answer((1, 53, "작업 중")))
        var fresh: [Notice] = []
        model.onNew = { fresh += $0 }
        await start(update("a"))
        look(update("b"), update("a"))
        transport.on("JiraAppMarkRead", #"{"data":{"notifications":{"markNotificationsByIdsAsRead":"ok"}}}"#)
        let model = model
        transport.on(path) { [answer = answer((1, 53, "작업 중"))] _ in
            whileWaiting { await model.markRead("b") }
            return (200, answer)
        }
        await model.refresh()
        #expect(model.notices.first { $0.id == "b" }?.isRead == true && fresh.isEmpty)
    }

    @Test func aLookGivenUpDoesNotStopTheNext() async {
        transport.on(path) { _ in throw URLError(.cancelled) }
        await start(update("a"))
        transport.on(path, answer((1, 53, "작업 중")))
        await model.refresh()
        #expect(model.notices.map(\.changes.count) == [1])
    }

    @Test func whenJiraAsksForSilenceNothingIsAsked() async {
        transport.on(path, 429, "{}")
        await start(update("a"))
        await model.refresh()
        #expect(transport.requests(path).count == 1 && transport.requests("JiraAppInbox").count == 1 && model.notices.count == 1)
    }

    @Test func anAnswerToAnEarlierLoginIsDropped() async {
        transport.on(path, answer((1, 53, "작업 중")))
        var fresh: [Notice] = []
        model.onNew = { fresh += $0 }
        await start(update("a"))
        look(update("b"), update("a"))
        let model = model, other = FakeTransport(), next = client(other, email: "x@y.z")
        transport.on(path) { [answer = answer((1, 53, "작업 중"))] _ in
            whileWaiting { model.connect(next) }
            return (200, answer)
        }
        await model.refresh()
        #expect(fresh.isEmpty && model.notices.isEmpty && model.client?.account == next.account)
    }

    @Test(arguments: [("홍길동 님이 바꿨습니다", "님이 바꿨습니다"), ("누가 바꿨습니다", "누가 바꿨습니다"), ("홍길동", "")])
    func theNameIsNotSaidTwice(said: String, left: String) async throws {
        look(update("a").replacingOccurrences(of: "홍길동 님이 작업을 업데이트했습니다", with: said))
        let notice = try #require(try await client(transport).inbox(cloudID: "c").notices.first)
        #expect(notice.message == left && notice.actor == "홍길동")
        #expect(notice.sentence.components(separatedBy: "홍길동").count == 2)
    }

    @Test func aCommentIsNotLookedUp() async {
        transport.on("/_edge/tenant_info", #"{"cloudId":"cloud"}"#)
        transport.on("JiraAppInbox", inbox([("a", "unread")]))
        model.connect(client(transport))
        #expect(await waitUntil { model.hasLooked && !model.isRefreshing })
        #expect(transport.requests(path).isEmpty && model.notices[0].message == "댓글을 남겼습니다")
    }
}
