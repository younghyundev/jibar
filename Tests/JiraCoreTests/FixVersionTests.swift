import Foundation
import Testing
@testable import JiraCore

@MainActor @Suite struct FixVersionTests {
    private let transport = FakeTransport(), model = AppModel()
    private let search = "/rest/api/3/search/jql"
    private let found = #"{"issues":[{"key":"AB-1","fields":{"summary":"이것","status":{"name":"대기 중","statusCategory":{"key":"new"}},"assignee":null}},{"key":"AB-2","fields":{"summary":"둘","status":{"name":"완료","statusCategory":{"key":"done"}},"assignee":{"accountId":"p","displayName":"박가람"}}}]}"#

    private func open(versions: String = #"{"id":"7","name":"WEB 27.01.07","releaseDate":"2027-01-08","released":false}"#) async {
        transport.on("/rest/api/3/issue/AB-1", #"{"key":"AB-1","fields":{"summary":"요약","status":{"name":"완료","statusCategory":{"key":"done"}},"fixVersions":[\#(versions)]}}"#)
        transport.on("/rest/api/3/issue/AB-1/comment", #"{"total":0,"comments":[]}"#)
        if model.client == nil { model.connect(client(transport)) }
        model.openIssue(IssueLink(key: "AB-1"))
        #expect(await waitUntil { model.open?.isLoading == false })
    }

    private func jql(_ request: URLRequest) -> String? { URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "jql" }?.value }

    /// Without what stands in for the inbox.
    private var asked: [String] { transport.requests(search).compactMap(jql).filter { $0.hasPrefix("fixVersion") } }

    @Test func takesTheDayFromJiraAndNotFromTheName() async throws {
        await open(versions: #"{"id":"7","name":"WEB 27.01.07"},{"id":"8","name":"2.4.0","releaseDate":"2027-01-08","released":true},{"name":"번호 없음"}"#)
        let releases = try #require(model.open?.issue?.details.releases)
        #expect(releases.map(\.due) == [nil, "2027-01-08"] && releases.map(\.isReleased) == [false, true] && releases.map(\.name) == ["WEB 27.01.07", "2.4.0"])
    }

    @Test func looksAtTheVersionsOfTheOpenIssue() async throws {
        transport.on(search, found)
        await open()
        let version = try #require(model.open?.issue?.details.releases.first)
        #expect(await waitUntil { model.work(in: version)?.issues != nil })
        let work = try #require(model.work(in: version))
        // The open issue was done meanwhile.
        #expect(work.count("done") == 2 && work.count("new") == 0 && !work.isCut)
        #expect(work.assignees == ["AB-1": .nobody, "AB-2": .person("박가람")])
        transport.on("/rest/api/3/issue/AB-1", #"{"key":"AB-1","fields":{"summary":"요약","assignee":{"accountId":"p","displayName":"이하늘"},"fixVersions":[{"id":"7","name":"새 이름"}]}}"#)
        model.reloadIssue()
        #expect(await waitUntil { model.work(in: version)?.assignees["AB-1"] == .person("이하늘") })
        #expect(asked == ["fixVersion = 7 ORDER BY updated DESC"])
        // Known a moment ago, it isn't asked for again.
        model.showVersion(version)
        #expect(model.version == version && model.hasAside)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(asked.count == 1)
    }

    @Test func nothingIsAskedWithoutAVersion() async {
        await open(versions: "")
        try? await Task.sleep(for: .milliseconds(80))
        #expect(asked.isEmpty && model.open?.issue?.details.releases == [])
    }

    @Test func onlyOneStandsBesideTheIssue() async throws {
        transport.on(search, found)
        await open()
        let version = try #require(model.open?.issue?.details.releases.first)
        model.showVersion(version); model.showProfile(of: "p")
        #expect(model.version == nil && model.profile != nil)
        model.showVersion(version)
        #expect(model.version != nil && model.profile == nil)
        model.closeAside()
        #expect(!model.hasAside)
        model.showVersion(version); model.openIssue(IssueLink(key: "AB-2"))
        #expect(!model.hasAside)
    }

    @Test func aFailureIsToldAndWhatWasKnownStays() async throws {
        transport.on(search, 500, "{}")
        await open()
        let version = try #require(model.open?.issue?.details.releases.first)
        #expect(await waitUntil { model.work(in: version)?.error != nil } && model.work(in: version)?.issues == nil)
        transport.on(search, #"{"issues":[],"nextPageToken":"x"}"#)
        model.retryVersion(version)
        #expect(await waitUntil { model.work(in: version)?.issues == [] } && model.work(in: version)?.isCut == true && model.work(in: version)?.error == nil)
        transport.on(search, 500, "{}")
        model.retryVersion(version)
        #expect(await waitUntil { model.work(in: version)?.error != nil } && model.work(in: version)?.issues == [])
    }

    private nonisolated static func issues(_ keys: String...) -> String { #"{"issues":[\#(keys.map { #"{"key":"\#($0)","fields":{"summary":"","status":{"name":"","statusCategory":{"key":"new"}}}}"# }.joined(separator: ","))]}"# }
    private func keys(in version: FixVersion) -> [String]? { model.work(in: version)?.issues?.map(\.key) }

    /// Jira's search doesn't know of the change yet when the issue is read again.
    @Test func whatWasChangedIsAskedForAgain() async throws {
        transport.on(search, Self.issues("AB-2"))
        await open()
        let version = try #require(model.open?.issue?.details.releases.first), issue = try #require(model.open?.issue), account = try #require(model.client?.account)
        #expect(await waitUntil { keys(in: version) == ["AB-1", "AB-2"] })
        // One that was asked for before the change answers after it.
        transport.on(search) { _ in Thread.sleep(forTimeInterval: 0.3); return (200, Self.issues("AB-9")) }
        model.retryVersion(version)
        #expect(await waitUntil { asked.count == 2 })
        transport.on("PUT /rest/api/3/issue/AB-1", 204, "")
        transport.on(search, Self.issues("AB-1", "AB-2"))
        transport.on("/rest/api/3/issue/AB-1") { _ in (200, #"{"key":"AB-1","fields":{"summary":"요약","fixVersions":[{"id":"7","name":"WEB"}]}}"#) }
        await model.edit(.due(nil), of: issue, account: account)
        #expect(await waitUntil { asked.count == 3 })
        try? await Task.sleep(for: .milliseconds(400))
        #expect(keys(in: version) == ["AB-1", "AB-2"])
        // Taken out of the version, it isn't in there even while the search still has it.
        transport.on("/rest/api/3/issue/AB-1") { _ in (200, #"{"key":"AB-1","fields":{"summary":"요약","fixVersions":[]}}"#) }
        await model.edit(.version(Choice(id: "7", name: "WEB"), isOn: false), of: issue, account: account)
        #expect(keys(in: version) == ["AB-2"])
        model.showVersion(version)
        #expect(await waitUntil { asked.count == 4 })
    }

    /// The search still has the first one as it was, and the second is opened within the minute.
    @Test func aChangeIsStillCountedFromTheNextIssue() async throws {
        transport.on(search, Self.issues("AB-1", "AB-2"))
        await open()
        let version = try #require(model.open?.issue?.details.releases.first), issue = try #require(model.open?.issue), account = try #require(model.client?.account)
        transport.on("PUT /rest/api/3/issue/AB-1", 204, "")
        await model.edit(.due(nil), of: issue, account: account)
        #expect(await waitUntil { asked.count == 2 && model.work(in: version)?.count("done") == 1 })
        openSecond()
        #expect(await waitUntil { model.open?.issue?.key == "AB-2" })
        #expect(model.work(in: version)?.count("done") == 1 && keys(in: version) == ["AB-1", "AB-2"])
    }

    private func openSecond() {
        transport.on("/rest/api/3/issue/AB-2", #"{"key":"AB-2","fields":{"summary":"둘","fixVersions":[{"id":"7","name":"WEB"}]}}"#)
        transport.on("/rest/api/3/issue/AB-2/comment", #"{"total":0,"comments":[]}"#)
        model.openIssue(IssueLink(key: "AB-2"))
    }

    /// What the second one is waiting for when the change to the first is through.
    @Test func leavingWhileItIsSavedDoesNotStopTheNextOne() async throws {
        transport.on(search, 500, "{}")
        await open()
        let version = try #require(model.open?.issue?.details.releases.first), issue = try #require(model.open?.issue), account = try #require(model.client?.account), model = model
        #expect(await waitUntil { model.work(in: version)?.error != nil })
        transport.on("PUT /rest/api/3/issue/AB-1") { _ in Thread.sleep(forTimeInterval: 0.3); return (204, "") }
        transport.on(search) { _ in Thread.sleep(forTimeInterval: 0.6); return (200, Self.issues("AB-1", "AB-2")) }
        let saving = Task { await model.edit(.due(nil), of: issue, account: account) }
        #expect(await waitUntil { model.saving("AB-1") != nil })
        openSecond()
        _ = await saving.value
        #expect(await waitUntil { keys(in: version) == ["AB-1", "AB-2"] })
    }

    @Test func theLaterOfTwoTriesCounts() async throws {
        transport.on(search, 500, "{}")
        await open()
        let version = try #require(model.open?.issue?.details.releases.first)
        #expect(await waitUntil { model.work(in: version)?.error != nil })
        transport.on(search) { _ in Thread.sleep(forTimeInterval: 0.3); return (500, "{}") }
        model.retryVersion(version)
        #expect(model.work(in: version)?.error == nil && model.work(in: version)?.issues == nil)
        #expect(await waitUntil { asked.count == 2 })
        transport.on(search, Self.issues("AB-1"))
        model.retryVersion(version)
        #expect(await waitUntil { keys(in: version) == ["AB-1"] })
        try? await Task.sleep(for: .milliseconds(400))
        #expect(model.work(in: version)?.error == nil)
    }

    @Test func anotherAccountIsNotAskedForTheVersionsOfThisOne() async throws {
        transport.on(search) { _ in Thread.sleep(forTimeInterval: 0.2); return (200, Self.issues("AB-1")) }
        await open(versions: #"{"id":"7","name":"가"},{"id":"8","name":"나"}"#)
        let version = try #require(model.open?.issue?.details.releases.first), other = FakeTransport()
        model.connect(client(other, email: "other@b.c"))
        try? await Task.sleep(for: .milliseconds(500))
        #expect(model.work(in: version) == nil && !other.requests(search).contains { jql($0)?.hasPrefix("fixVersion") == true })
    }

    @Test func nothingComesInAfterALoginIsNeeded() async throws {
        // The answer waits for the login to end, however busy the Mac is.
        let ended = DispatchSemaphore(value: 0)
        transport.on(search) { _ in _ = ended.wait(timeout: .now() + 5); return (200, Self.issues("AB-1")) }
        await open()
        let version = try #require(model.open?.issue?.details.releases.first)
        #expect(await waitUntil { asked.count == 1 })
        model.requireLogin()
        ended.signal()
        try? await Task.sleep(for: .milliseconds(400))
        #expect(model.work(in: version) == nil)
    }

    @Test func onlyNumbersGetIntoASearchOrAnAddress() async throws {
        #expect(!JiraClient.isVersion("7 OR key = A") && !JiraClient.isVersion("") && JiraClient.isVersion("10234"))
        #expect(site.versionURL("10234", ofIssue: "AB-1")?.absoluteString == "https://example.atlassian.net/projects/AB/versions/10234")
        #expect(site.versionURL("../x", ofIssue: "AB-1") == nil)
        #expect(try await client(transport).work(in: "x").issues == [])
        #expect(transport.requests(search).isEmpty)
    }
}
