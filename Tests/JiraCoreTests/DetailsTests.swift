import Foundation
import Testing
@testable import JiraCore

private let detailedJSON = """
{"key":"AB-1","fields":{"summary":"요약 <b>","status":{"name":"작업 중","statusCategory":{"key":"indeterminate"}},
"assignee":{"accountId":"u1","displayName":"이하늘"},"reporter":{"accountId":"u2","displayName":"박가람"},"priority":{"id":"3","name":"Medium"},
"labels":["web"],"components":[{"id":"10","name":"FE"}],"fixVersions":[],"duedate":"2026-12-31","created":"2026-12-01T09:00:00.000+0900",
"cf_1":"2026-12-24","cf_2":[{"name":"지난 스프린트","state":"closed"},{"name":"이번 스프린트","state":"active"},{"name":"옛 스프린트","state":"closed"}],
"parent":{"key":"AB-9","fields":{"summary":"상위","status":{"name":"대기"}}}},
"editmeta":{"fields":{
 "assignee":{"operations":["set"]},"reporter":{"operations":[]},"duedate":{"operations":["set"]},"labels":{"operations":["add","set","remove"]},
 "priority":{"operations":["set"],"allowedValues":[{"id":"2","name":"High"},{"id":"3","name":"Medium"}]},
 "components":{"required":true,"operations":["add","remove"],"allowedValues":[{"id":"10","name":"FE"},{"id":"11","name":"BE"}]},
 "fixVersions":{"operations":["set","add","remove"],"allowedValues":[{"id":"1","name":"옛","released":true,"archived":false},{"id":"2","name":"새","released":false,"archived":false}]},
 "cf_0":{"name":"다른 날짜","schema":{"custom":"x:datepicker"},"operations":["set"]},
 "cf_1":{"name":"시작 날짜","schema":{"custom":"x:datepicker"},"operations":["set"]},
 "cf_2":{"name":"스프린트","schema":{"custom":"x:gh-sprint"},"operations":["set"]}}},
"transitions":[{"id":"7","name":"시작","to":{"name":"작업 중"}},{"id":"8","name":"닫기","to":{"name":"완료"},"fields":{"resolution":{"required":true,"hasDefaultValue":false}}}]}
"""

@MainActor struct DetailsTests {
    let transport = FakeTransport()
    let model = AppModel()

    init() {
        transport.on("/rest/api/3/issue/AB-1", detailedJSON)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        transport.on("PUT /rest/api/3/issue/AB-1", 204, "")
        transport.on("POST /rest/api/3/issue/AB-1/transitions", 204, "")
        transport.on("/rest/api/3/search/jql", #"{"issues":[]}"#)
        model.connect(client(transport))
    }

    private func openIssue() async throws -> Details {
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.issue != nil })
        return try #require(model.open?.issue).details
    }

    private func save(_ edit: Edit) async {
        guard let issue = model.open?.issue, let account = model.client?.account else { return }
        await model.edit(edit, of: issue, account: account)
    }

    @Test func readsWhatThereIsAndWhatMayChange() async throws {
        let details = try await openIssue()
        #expect(details.assignee == Choice(id: "u1", name: "이하늘") && details.reporter?.name == "박가람" && details.priority?.name == "Medium")
        #expect(details.labels == ["web"] && details.components.map(\.name) == ["FE"] && details.versions.isEmpty)
        #expect(details.start == "2026-12-24" && details.due == "2026-12-31" && details.sprint == "이번 스프린트")
        #expect(details.parent?.key == "AB-9" && details.created != nil)
        #expect(details.editable == [.assignee, .priority, .labels, .components, .versions, .start, .due])
        #expect(details.priorities.count == 2 && details.allComponents.count == 2 && details.needsComponent)
        #expect(details.openVersions.map(\.name) == ["새"])
        #expect(details.moves.map(\.status) == ["작업 중", "완료"] && details.moves.map(\.needsMore) == [false, true])
        #expect(Details(issue: [:]) == Details())
    }

    /// A category Jira doesn't tell comes last, and nothing is lost or put in another order within a group.
    @Test func sortsTheStepsByWhatTheyLeadTo() {
        func step(_ id: String, _ category: String?) -> [String: Any] {
            ["id": id, "name": id, "to": ["name": id, "statusCategory": category.map { ["key": $0] } as Any]]
        }
        let steps = [step("완료", "done"), step("?", nil), step("검수", "indeterminate"), step("보류", "new"), step("새것", "undefined"), step("취소", "done"), step("할 일", "new")]
        let groups = Details(issue: ["transitions": steps]).moves.byCategory
        #expect(groups.map(\.category) == ["new", "indeterminate", "done", nil])
        #expect(groups.map { $0.moves.map(\.id) } == [["보류", "할 일"], ["검수"], ["완료", "취소"], ["?", "새것"]])
        #expect([Move]().byCategory.isEmpty)
    }

    @Test(arguments: [("Urgent", "medium.svg", PriorityLevel.urgent), ("No priority", "medium.svg", PriorityLevel.none), ("Highest", nil, .highest), ("가장 높음", "highest_new.svg", .highest),
                      ("낮음", "low_new.svg?size=small", .low), ("High", "low_new.svg", .high), ("P1", "medium.svg", nil), ("P2", nil, nil), ("P3", "blocker_new.svg", nil), ("P4", "urgent_new.svg", nil)] as [(String, String?, PriorityLevel?)])
    func knowsHowPressingAPriorityIs(name: String, icon: String?, level: PriorityLevel?) {
        let item: [String: Any] = ["id": "1", "name": name, "iconUrl": icon.map { "https://x.atlassian.net/images/icons/priorities/\($0)" } as Any]
        let details = Details(issue: ["fields": ["priority": item], "editmeta": ["fields": ["priority": ["allowedValues": [item]]]]])
        #expect(details.priority?.level == level && details.priorities.map(\.level) == [level])
    }

    @Test(arguments: [
        (Edit.assignee(nil), #"{"fields":{"assignee":null}}"#),
        (.assignee(Choice(id: "u3", name: "")), #"{"fields":{"assignee":{"accountId":"u3"}}}"#),
        (.reporter(Choice(id: "u3", name: "")), #"{"fields":{"reporter":{"accountId":"u3"}}}"#),
        (.priority(Choice(id: "2", name: "")), #"{"fields":{"priority":{"id":"2"}}}"#),
        (.label("a", isOn: true), #"{"update":{"labels":[{"add":"a"}]}}"#),
        (.component(Choice(id: "11", name: ""), isOn: false), #"{"update":{"components":[{"remove":{"id":"11"}}]}}"#),
        (.version(Choice(id: "2", name: ""), isOn: true), #"{"update":{"fixVersions":[{"add":{"id":"2"}}]}}"#),
        (.start("2026-12-25"), #"{"fields":{"cf_1":"2026-12-25"}}"#),
        (.due(nil), #"{"fields":{"duedate":null}}"#),
    ]) func sendsOnlyTheChange(edit: Edit, body: String) async throws {
        _ = try await openIssue()
        await save(edit)
        let sent = try #require(transport.requests("PUT /rest/api/3/issue/AB-1").first)
        #expect(NSDictionary(dictionary: FakeTransport.body(sent)) == (try JSONSerialization.jsonObject(with: Data(body.utf8)) as? NSDictionary))
        // Read before, to compare, and after, to show what Jira has now.
        #expect(transport.requests("/rest/api/3/issue/AB-1").count == 3)
        #expect(model.saving("AB-1") == nil && model.editError("AB-1") == nil)
    }

    @Test func movesThroughTheWorkflow() async throws {
        let details = try await openIssue()
        await save(.move(details.moves[0]))
        let sent = try #require(transport.requests("POST /rest/api/3/issue/AB-1/transitions").first)
        #expect((FakeTransport.body(sent)["transition"] as? [String: String]) == ["id": "7"])
    }

    @Test(arguments: [(400, "골라야"), (403, "권한"), (500, "확인하지 못했습니다")]) func aFailedEditSaysSoAndShowsWhatIsThere(status: Int, says: String) async throws {
        _ = try await openIssue()
        transport.on("PUT /rest/api/3/issue/AB-1", status, #"{"errors":{"components":"하나는 골라야 합니다"}}"#)
        await save(.due(nil))
        #expect(model.editError("AB-1")?.contains(says) == true && model.saving("AB-1") == nil)
        #expect(model.open?.issue?.details.due == "2026-12-31" && transport.requests("/rest/api/3/issue/AB-1").count == 3)
    }

    @Test func anEditOfAnIssueLeftBehindDoesNotTouchTheNextOne() async throws {
        _ = try await openIssue()
        transport.on("/rest/api/3/issue/AB-2", issueJSON.replacingOccurrences(of: "AB-1", with: "AB-2"))
        transport.on("/rest/api/3/issue/AB-2/comment", commentsJSON)
        let model = model
        transport.on("PUT /rest/api/3/issue/AB-1") { _ in
            DispatchQueue.main.sync { MainActor.assumeIsolated { model.openIssue(IssueLink(key: "AB-2")) } }
            return (400, "{}")
        }
        await save(.due(nil))
        #expect(model.open?.link.key == "AB-2" && model.editError("AB-2") == nil && model.failedElsewhere == ["AB-1"])
    }

    @Test func aChangeGoesToTheIssueAndAccountItWasChosenFor() async throws {
        _ = try await openIssue()
        let issue = try #require(model.open?.issue), account = try #require(model.client?.account)
        transport.on("/rest/api/3/issue/AB-2", issueJSON.replacingOccurrences(of: "AB-1", with: "AB-2"))
        transport.on("/rest/api/3/issue/AB-2/comment", commentsJSON)
        model.openIssue(IssueLink(key: "AB-2"))
        #expect(await waitUntil { model.open?.issue != nil })
        await model.edit(.due(nil), of: issue, account: account)
        #expect(transport.requests("PUT /rest/api/3/issue/AB-1").count == 1 && transport.requests("PUT /rest/api/3/issue/AB-2").isEmpty)
        model.connect(client(transport, email: "other@b.c"))
        await model.edit(.due(nil), of: issue, account: account)
        #expect(transport.requests("PUT /rest/api/3/issue/AB-1").count == 1)
    }

    @Test func oneChangeAtATimeAlsoAfterComingBack() async throws {
        _ = try await openIssue()
        let issue = try #require(model.open?.issue), account = try #require(model.client?.account), model = model
        transport.on("PUT /rest/api/3/issue/AB-1") { _ in Thread.sleep(forTimeInterval: 0.1); return (204, "") }
        let first = Task { await model.edit(.due(nil), of: issue, account: account) }
        #expect(await waitUntil { model.saving("AB-1") != nil })
        model.openIssue(IssueLink(key: "AB-1"))
        await model.edit(.due("2026-12-30"), of: issue, account: account)
        #expect(model.saving("AB-1") == .due(nil))
        _ = await first.value
        #expect(transport.requests("PUT /rest/api/3/issue/AB-1").count == 1 && model.saving("AB-1") == nil)
    }

    @Test func anIssueThatMovedCanStillBeChanged() async throws {
        transport.on("/rest/api/3/issue/OLD-1", detailedJSON)
        transport.on("/rest/api/3/issue/OLD-1/comment", commentsJSON)
        model.openIssue(IssueLink(key: "OLD-1"))
        #expect(await waitUntil { model.open?.isLoading == false })
        await save(.due(nil))
        #expect(model.saving("AB-1") == nil && transport.requests("/rest/api/3/issue/OLD-1").count == 2 && transport.requests("PUT /rest/api/3/issue/AB-1").count == 1)
    }

    @Test func withoutTheCommentsTheIssueIsStillUpToDate() async throws {
        _ = try await openIssue()
        #expect(await waitUntil { model.open?.isLoading == false })
        let transport = transport
        transport.on("PUT /rest/api/3/issue/AB-1") { _ in
            transport.on("/rest/api/3/issue/AB-1", detailedJSON.replacingOccurrences(of: "2026-12-31", with: "2026-12-30"))
            return (204, "")
        }
        transport.on("/rest/api/3/issue/AB-1/comment", 500, "")
        await save(.due("2026-12-30"))
        #expect(model.open?.issue?.details.due == "2026-12-30" && model.open?.error != nil && model.open?.comments != nil)
    }

    @Test func whatSomeoneElseChangedMeanwhileIsNotOverwritten() async throws {
        _ = try await openIssue()
        transport.on("/rest/api/3/issue/AB-1", detailedJSON.replacingOccurrences(of: "2026-12-31", with: "2027-01-15"))
        await save(.due("2026-12-30"))
        #expect(transport.requests("PUT /rest/api/3/issue/AB-1").isEmpty && model.editError("AB-1")?.contains("다른 사람") == true)
        #expect(model.open?.issue?.details.due == "2027-01-15")
        // Another field, or an item of a list, is no conflict.
        await save(.label("app", isOn: true))
        #expect(transport.requests("PUT /rest/api/3/issue/AB-1").count == 1 && model.editError("AB-1") == nil)
    }

    @Test func twoStartDatesAreNotGuessedBetween() {
        let field: [String: Any] = ["name": "시작 날짜", "schema": ["custom": "x:datepicker"], "operations": ["set"]]
        #expect(!Details(issue: ["editmeta": ["fields": ["a": field, "b": field]]]).hasStart)
    }

    @Test func aLookGoesOnWhenTheViewThatAskedCloses() async {
        transport.on("/rest/api/3/search/jql") { _ in Thread.sleep(forTimeInterval: 0.05); return (200, #"{"issues":[]}"#) }
        let asked = Task { await model.refreshWork() }
        asked.cancel()
        await asked.value
        #expect(model.work != nil)
    }

    @Test func aListThatOnlyTakesSetIsNotOffered() {
        let meta: [String: Any] = ["editmeta": ["fields": ["fixVersions": ["operations": ["set"]], "priority": ["operations": ["add", "remove"]]]]]
        #expect(Details(issue: meta).editable.isEmpty)
    }

    @Test func aLookUnderWayIsRepeatedAfterAChange() async {
        #expect(await waitUntil { !transport.requests("/rest/api/3/search/jql").isEmpty })
        let before = transport.requests("/rest/api/3/search/jql").count, model = model
        transport.on("/rest/api/3/search/jql") { _ in Thread.sleep(forTimeInterval: 0.1); return (200, #"{"issues":[]}"#) }
        let first = Task { await model.refreshWork() }
        #expect(await waitUntil { transport.requests("/rest/api/3/search/jql").count == before + 1 })
        await model.refreshWork(again: true)
        _ = await first.value
        #expect(transport.requests("/rest/api/3/search/jql").count == before + 2)
    }

    @Test func myWorkSaysWhenJiraAskedToWait() async {
        transport.on("/rest/api/3/search/jql", 429, "")
        await model.refreshWork()
        await model.refreshWork()
        #expect(model.work == nil && model.workError?.text.contains("잠시") == true)
    }

    @Test func findsPeople() async throws {
        _ = try await openIssue()
        let answer = #"[{"accountId":"u1","displayName":"이하늘","active":true,"accountType":"atlassian"},{"accountId":"b","displayName":"봇","accountType":"app"},{"accountId":"x","displayName":"떠난 이","active":false}]"#
        transport.on("/rest/api/3/user/assignable/search", answer)
        transport.on("/rest/api/3/user/search", answer)
        #expect(try await model.people("이", assignableTo: "AB-1") == [Choice(id: "u1", name: "이하늘")])
        #expect(transport.requests("/rest/api/3/user/assignable/search")[0].url!.query()!.contains("issueKey=AB-1"))
        #expect(try await model.people("이", assignableTo: nil).count == 1)
    }

    @Test func readsLabelsOnce() async throws {
        transport.on("/rest/api/3/label", #"{"values":["a","b"]}"#)
        #expect(try await model.knownLabels() == ["a", "b"])
        #expect(try await model.knownLabels() == ["a", "b"] && transport.requests("/rest/api/3/label").count == 1)
    }

    @Test func myWorkIsGroupedByStatus() async {
        func issue(_ key: String, _ status: String, _ category: String) -> String {
            "{\"key\":\"\(key)\",\"fields\":{\"summary\":\"s\",\"status\":{\"name\":\"\(status)\",\"statusCategory\":{\"key\":\"\(category)\"}}}}"
        }
        transport.on("/rest/api/3/search/jql", "{\"issues\":[\([issue("A-1", "대기 중", "new"), issue("A-2", "작업 중", "indeterminate"), issue("A-3", "검수 중", "indeterminate"), issue("A-4", "작업 중", "indeterminate")].joined(separator: ","))]}")
        await model.refreshWork()
        #expect(model.workGroups.map(\.status) == ["작업 중", "검수 중", "대기 중"])
        #expect(model.workGroups.first?.issues.map(\.key) == ["A-2", "A-4"])
        transport.on("/rest/api/3/search/jql", 500, "")
        await model.refreshWork()
        #expect(model.work?.count == 4 && model.workError != nil)
    }

    @Test func days() {
        #expect(JiraDay.date("2026-12-24").map(JiraDay.text) == "2026-12-24" && JiraDay.date("x") == nil)
    }
}

struct ThreadTests {
    private func comment(_ id: String, _ parent: String? = nil) -> JiraCore.Comment {
        Comment(id: id, author: "나", created: nil, edited: false, body: .jira("<p>\(id)</p>"), parentID: parent)
    }

    @Test func repliesSitUnderTheirComment() {
        let threads = CommentThread.threads([comment("1"), comment("2"), comment("3", "1"), comment("4", "0"), comment("5", "3"), comment("6", "0")])
        #expect(threads.map { $0.first?.id } == [nil, "1", "2"])
        #expect(threads.map { $0.replies.map(\.id) } == [["4", "6"], ["3", "5"], []])
        // Two that name each other are still shown.
        #expect(CommentThread.threads([comment("1", "2"), comment("2", "1")]).flatMap(\.replies).count == 2)
    }

    @Test func thePageIndentsRepliesAndKeepsBodiesInOrder() {
        let issue = Issue(key: "AB-1", summary: "<i>제목", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil,
                          reporter: nil, updated: nil, description: .jira("<p>설명</p>"))
        let page = IssuePage.page(issue: issue, comments: CommentPage(comments: [comment("1"), comment("2"), comment("3", "1")], total: 3), focus: nil, site: site)
        #expect(page.bodies == ["<p>설명</p>", "<p>1</p>", "<p>3</p>", "<p>2</p>"])
        #expect(page.html.contains("<h1 class=\"title\">&lt;i&gt;제목</h1>"))
        let replies = page.html.range(of: "<div class=\"replies\">")!, third = page.html.range(of: "comment-3")!, second = page.html.range(of: "comment-2")!
        #expect(replies.lowerBound < third.lowerBound && third.lowerBound < second.lowerBound)
    }

    @Test func daysStandAboveTheThreadsThatBeganOnThem() {
        let calendar = Calendar.current, now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26))!
        func said(_ id: String, _ parent: String? = nil, year: Int = 2026, day: Int) -> JiraCore.Comment {
            JiraCore.Comment(id: id, author: "가", created: calendar.date(from: DateComponents(year: year, month: 12, day: day, hour: 9, minute: 5)), edited: id == "4", body: .jira(id), parentID: parent)
        }
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil, reporter: nil, updated: nil, description: .jira(""))
        let comments = [said("1", year: 2025, day: 31), said("2", day: 24), said("3", day: 24), said("4", "2", day: 25), said("5", "2", day: 24), comment("6")]
        let html = IssuePage.page(issue: issue, comments: CommentPage(comments: comments, total: 6), focus: nil, site: site, now: now).html
        #expect(html.matches(of: /<h3 class="day">(.*?)<\/h3>/).map { String($0.output.1) } == ["2025년 12월 31일 수요일", "12월 24일 목요일"])
        #expect(html.matches(of: /<time title="(.*?)">(.*?)<\/time>/).map { String($0.output.2) } == ["오전 9:05", "오전 9:05", "어제 오전 9:05 · 수정됨", "오전 9:05", "오전 9:05"])
        #expect(html.contains("title=\"2026년 12월 25일 오전 9:05\""))
    }

    /// The same comments before and after midnight, over the turn of a year.
    @Test func todayAndYesterdayHaveAWordBesideTheDate() {
        let calendar = Calendar.current
        func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))! }
        func said(_ id: String, _ date: Date, to parent: String? = nil) -> JiraCore.Comment { JiraCore.Comment(id: id, author: "가", created: date, edited: false, body: .jira(id), parentID: parent) }
        let issue = Issue(key: "AB-1", summary: "", type: nil, status: "", statusCategory: nil, priority: nil, assignee: nil, reporter: nil, updated: nil, description: .jira(""))
        let comments = [said("1", at(2026, 12, 29, 9)), said("2", at(2026, 12, 31, 14, 10), to: "1"), said("3", at(2026, 12, 30, 0)), said("4", at(2026, 12, 31, 23, 59))]
        func shown(_ now: Date) -> (days: [String], times: [String]) {
            let html = IssuePage.page(issue: issue, comments: CommentPage(comments: comments, total: 4), focus: nil, site: site, now: now).html
            return (html.matches(of: /<h3 class="day">(.*?)<\/h3>/).map { String($0.output.1) }, html.matches(of: /<time title="(.*?)">(.*?)<\/time>/).map { String($0.output.2) })
        }
        let before = shown(at(2026, 12, 31, 23, 59)), after = shown(at(2027, 1, 1, 0))
        #expect(before.days == ["12월 29일 화요일", "어제 · 12월 30일 수요일", "오늘 · 12월 31일 목요일"] && before.times == ["오전 9:00", "오늘 오후 2:10", "오전 12:00", "오후 11:59"])
        #expect(after.days == ["2026년 12월 29일 화요일", "2026년 12월 30일 수요일", "어제 · 2026년 12월 31일 목요일"] && after.times[1] == "어제 오후 2:10")
        #expect(shown(at(2026, 12, 31, 12)).times[1] == "오늘 오후 2:10" && shown(at(2027, 1, 2, 9)).times[1] == "2026년 12월 31일 오후 2:10")
    }

    @Test func readsTheParentOfAReply() async throws {
        let transport = FakeTransport()
        transport.on("/rest/api/3/issue/AB-1/comment", #"{"total":2,"comments":[{"id":"8","parentId":7,"renderedBody":"답"},{"id":"7","renderedBody":"글"}]}"#)
        #expect(try await client(transport).comments("AB-1").comments.map(\.parentID) == [nil, "7"])
    }
}
