import Foundation
import Testing
@testable import JiraCore

@Suite struct IssueQueryTests {
    @Test func keysNumbersAndWords() {
        let key = IssueQuery(" ab-12 ", projects: ["AB"]), number = IssueQuery("12", projects: ["AB", "CD"])
        #expect(key?.byKey == "key in (\"AB-12\") ORDER BY updated DESC" && key?.byTitle == nil)
        #expect(number?.byKey == "key in (\"AB-12\", \"CD-12\") ORDER BY updated DESC" && number?.byTitle == "summary ~ \"12*\" ORDER BY updated DESC")
        #expect(IssueQuery("등원 인정", projects: ["AB"])?.byTitle == "summary ~ \"등원*\" AND summary ~ \"인정*\" ORDER BY updated DESC")
        #expect(IssueQuery("a\" OR x ~ \\", projects: [])?.byTitle == "summary ~ \"a*\" AND summary ~ \"OR*\" AND summary ~ \"x*\" ORDER BY updated DESC")
        #expect(IssueQuery(" -\"* ", projects: ["AB"]) == nil)
    }
}

@MainActor @Suite struct SearchTests {
    let transport = FakeTransport(), model = AppModel()

    init() async {
        transport.on("/rest/api/3/project/search", #"{"values":[{"key":"AB"}]}"#)
        transport.on("/rest/api/3/issue/AB-1", issueJSON)
        transport.on("/rest/api/3/issue/AB-1/comment", commentsJSON)
        found("CD-9", "AB-1", key: "AB-1")
        model.connect(client(transport))
    }
    private func found(_ keys: String..., key: String? = nil) {
        func reply(_ keys: [String]) -> String {
            "{\"issues\":[\(keys.map { "{\"key\":\"\($0)\",\"fields\":{\"summary\":\"s\"}}" }.joined(separator: ","))]}"
        }
        let byTitle = reply(keys), byKey = reply(key.map { [$0] } ?? [])
        transport.on("/rest/api/3/search/jql") { (200, $0.url!.query()!.contains("jql=key") ? byKey : byTitle) }
    }

    /// Without the list's own requests: with no inbox here, it asks for the recent issues.
    private var typedSearches: Int {
        transport.requests("/rest/api/3/search/jql").count { !$0.url!.query()!.contains("jql=updated") }
    }

    @Test func aNumberGoesToItsIssue() async {
        model.query = "1"
        await model.goToQuery()
        #expect(model.hits?.map(\.key) == ["AB-1", "CD-9"] && model.open?.link.key == "AB-1")
    }

    @Test func aKeyOrLinkGoesStraightThere() async {
        model.query = "ab-1"
        await model.goToQuery()
        #expect(model.open?.link.key == "AB-1")
        model.query = "https://example.atlassian.net/browse/AB-7?focusedCommentId=5"
        await model.goToQuery()
        #expect(model.open?.link == IssueLink(key: "AB-7", commentID: "5") && typedSearches == 0)
    }

    @Test func aLateAnswerIsDropped() async {
        let model = model
        transport.on("/rest/api/3/search/jql") { _ in
            DispatchQueue.main.sync { MainActor.assumeIsolated { model.query = "새 검색" } }
            return (200, #"{"issues":[{"key":"AB-1","fields":{}}]}"#)
        }
        model.query = "옛 검색"
        await model.goToQuery()
        #expect(model.hits == nil && model.open == nil)
    }

    @Test func aClickWhileWaitingWins() async {
        let model = model
        transport.on("/rest/api/3/search/jql") { _ in
            DispatchQueue.main.sync { MainActor.assumeIsolated { model.openIssue(IssueLink(key: "AB-5")) } }
            return (200, #"{"issues":[{"key":"AB-1","fields":{}}]}"#)
        }
        model.query = "가"
        await model.goToQuery()
        #expect(model.open?.link.key == "AB-5" && model.hits?.count == 1)
    }

    @Test func theSameSearchRunsOnce() async {
        transport.on("/rest/api/3/search/jql") { _ in
            Thread.sleep(forTimeInterval: 0.1) // Long enough for the second to come while the first runs.
            return (200, #"{"issues":[{"key":"CD-9","fields":{}}]}"#)
        }
        model.query = "가"
        async let first: Void = model.goToQuery()
        async let second: Void = model.search()
        _ = await (first, second)
        #expect(typedSearches == 1 && model.open?.link.key == "CD-9")
        await model.goToQuery()
        #expect(typedSearches == 1)
    }

    @Test func onlyANumberNeedsTheProjects() async {
        transport.on("/rest/api/3/project/search", 503, "")
        model.query = "가"
        await model.search()
        #expect(model.hits?.count == 2)
        model.query = "1"
        await model.search()
        #expect(model.hits == nil && model.searchError != nil)
    }

    @Test func aPastedLinkListsItsIssue() async {
        model.query = "https://example.atlassian.net/browse/AB-1"
        await model.search()
        #expect(model.hits?.map(\.key) == ["AB-1"])
    }

    @Test func oldHitsAreMarked() async {
        model.query = "가"
        await model.search()
        #expect(!model.isAwaitingHits)
        model.query = "나"
        #expect(model.isAwaitingHits)
    }

    @Test func emptyAndFailedSearches() async {
        model.query = "가"
        await model.search()
        #expect(model.hits?.count == 2)
        transport.on("/rest/api/3/search/jql", 503, "")
        await model.search()
        #expect(model.hits == nil && model.searchError != nil && !model.isAwaitingHits)
        model.query = " "
        await model.search()
        #expect(model.hits == nil && model.searchError == nil)
        transport.on("/rest/api/3/search/jql", 400, #"{"errorMessages":["없음"]}"#)
        model.query = "zz-1"
        await model.search()
        #expect(model.hits == [] && model.searchError == nil)
    }
}
