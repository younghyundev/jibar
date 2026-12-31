import Foundation
import Testing
@testable import JiraCore

@MainActor @Suite struct IssueLogTests {
    let transport = FakeTransport()
    let model = AppModel()
    nonisolated static let path = "/rest/api/3/issue/AB-1/changelog"

    nonisolated private static func history(_ id: Int, _ time: String, _ items: String, author: String = #"{"accountId":"u1","displayName":"박가람","avatarUrls":{"48x48":"https://a.atl-paas.net/p/48"}}"#) -> String {
        #"{"id":"\#(id)","author":\#(author),"created":"\#(time)","items":[\#(items)]}"#
    }
    nonisolated private static func item(_ field: String, _ old: String?, _ new: String?) -> String {
        func text(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
        return #"{"field":"\#(field)","fieldId":"\#(field)","from":null,"fromString":\#(text(old)),"to":null,"toString":\#(text(new))}"#
    }
    nonisolated private static func reply(_ values: [String], total: Int) -> String { #"{"values":[\#(values.joined(separator: ","))],"total":\#(total)}"# }

    private func open(updated: String? = nil) async {
        transport.on("/rest/api/3/issue/AB-1", updated.map { issueJSON.replacingOccurrences(of: "2026-12-23T11:32:51.311+0900", with: $0) } ?? issueJSON)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        if model.client == nil { model.connect(client(transport)); model.openIssue(IssueLink(key: "AB-1")) } else { model.reloadIssue() }
        #expect(await waitUntil { model.open?.isLoading == false })
    }

    @Test func theLatestComesFirstUnderItsDay() async throws {
        let rank = #"{"field":"Rank","fieldId":"customfield_1","from":"","fromString":"","to":"","toString":"Ranked higher"}"#
        transport.on(Self.path, Self.reply([
            Self.history(1, "2026-12-20T10:00:00.000+0900", Self.item("summary", "옛 제목", "새 제목")), Self.history(2, "2026-12-21T09:00:00.000+0900", rank),
            Self.history(3, "2026-12-23T09:00:00.000+0900", Self.item("status", "대기 중", "작업 중"), author: "null"), Self.history(4, "2026-12-23T11:00:00.000+0900", Self.item("description", "a", "b"))], total: 4))
        await open()
        model.showLog()
        #expect(model.log?.entries == nil && model.hasAside)
        #expect(await waitUntil { model.log?.entries != nil })
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
        let creator = Choice(id: "u2", name: "최바다"), days = try #require(model.log).days(createdBy: creator, at: JiraDate.parse("2026-12-20T08:00:00.000+0900"), in: calendar)
        #expect(days.map { $0.entries.map(\.id) } == [["4", "3"], ["1", "created"]])
        #expect(days[0].entries[0].author?.name == "박가람" && days[0].entries[0].author?.avatar != nil && days[0].entries[1].author == nil)
        // Here the old title is what one looks for. A notification has no room for it.
        #expect(days[1].entries[0].changes == [Change(field: "제목", old: "옛 제목", new: "새 제목")] && days[1].entries[1].author == creator && days[1].entries[1].changes.isEmpty)
        #expect(days[0].entries[0].changes.first?.value == nil)
    }

    @Test func ofAVeryLongOneTheEndIsRead() async throws {
        transport.on(Self.path) { request in
            let start = request.url!.query()!.contains("startAt=140")
            return (200, Self.reply([Self.history(start ? 239 : 1, "2026-12-23T09:00:00.000+0900", Self.item("status", "가", "나"))], total: 240).replacingOccurrences(of: "\"total\"", with: "\"isLast\":\(start),\"total\""))
        }
        let log = try await client(transport).log(of: "AB-1")
        #expect(log.isCut && log.entries?.map(\.id) == ["239"] && transport.requests(Self.path).count == 2)
        // Its beginning isn't among those.
        #expect(log.days(createdBy: nil, at: .now).flatMap(\.entries).count == 1)
    }

    @Test func shortPagesAreReadToTheEnd() async throws {
        transport.on(Self.path) { request in
            let isRest = request.url!.query()!.contains("startAt=2")
            let ids = isRest ? [3] : [1, 2]
            return (200, #"{"values":[\#(ids.map { Self.history($0, "2026-12-2\($0)T09:00:00.000+0900", Self.item("status", "가", "나")) }.joined(separator: ","))],"total":3,"isLast":\#(isRest)}"#)
        }
        let log = try await client(transport).log(of: "AB-1")
        #expect(log.entries?.map(\.id) == ["3", "2", "1"] && !log.isCut)
    }

    @Test func aFailureCanBeTriedAgain() async {
        transport.on(Self.path, 502, "")
        await open(); model.showLog()
        #expect(await waitUntil { model.log?.error != nil })
        transport.on(Self.path, Self.reply([], total: 0))
        model.retryLog()
        #expect(await waitUntil { model.log?.entries == [] && model.log?.error == nil })
    }

    @Test func itIsReadAgainWhenTheIssueChanges() async {
        transport.on(Self.path, Self.reply([], total: 0))
        await open(); model.showLog()
        #expect(await waitUntil { model.log?.entries != nil })
        await open()
        #expect(transport.requests(Self.path).count == 1)
        await open(updated: "2026-12-24T11:32:51.311+0900")
        #expect(await waitUntil { transport.requests(Self.path).count == 2 })
    }

    @Test func onlyOneThingStandsBesideTheIssue() async {
        transport.on(Self.path, Self.reply([], total: 0))
        await open(); model.showLog()
        model.showProfile(of: "557058:0a1b2c3d-0000-4000-8000-000000000001")
        #expect(model.log == nil && model.profile != nil)
        model.showLog()
        #expect(model.log != nil && model.profile == nil)
        model.closeAside()
        #expect(!model.hasAside)
        model.showLog(); model.openIssue(IssueLink(key: "AB-2"))
        #expect(model.log == nil)
    }
}
