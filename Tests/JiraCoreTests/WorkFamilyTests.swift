import Testing
@testable import JiraCore

@Suite struct WorkFamilyTests {
    private func hit(_ key: String, _ category: String = "new", under parent: String? = nil) -> Hit {
        Hit(key: key, summary: "제목 \(key)", type: nil, status: category, statusCategory: category, updated: nil,
            parent: parent.map { Hit.Parent(key: $0, summary: "상위 \($0)", status: "옛 상태", statusCategory: "new") })
    }
    private func shape(_ hits: [Hit]) -> [String] { WorkFamily.families(hits).map { "\($0.parent?.key ?? "-"): " + $0.issues.map(\.key).joined(separator: " ") } }

    @Test func putsIssuesUnderTheirParents() {
        #expect(shape([hit("A-1", under: "P-1"), hit("A-2"), hit("A-3", under: "P-2"), hit("A-4", under: "P-1")]) == ["P-1: A-1 A-4", "P-2: A-3", "-: A-2"])
        #expect(shape([]).isEmpty)
    }

    @Test func whatIsUnderWayComesFirst() {
        #expect(shape([hit("A-1", under: "P-1"), hit("A-2", "indeterminate"), hit("A-3", under: "P-2"), hit("A-4", "indeterminate", under: "P-2")])
                == ["P-2: A-4 A-3", "P-1: A-1", "-: A-2"])
    }

    /// Two statuses may be under way: each has its issues together, in the order the arrow keys take.
    @Test func groupsAFamilyByStatus() {
        func hit(_ key: String, _ status: String, _ category: String) -> Hit { Hit(key: key, summary: key, type: nil, status: status, statusCategory: category, updated: nil) }
        let families = WorkFamily.families([hit("A-1", "대기 중", "new"), hit("A-2", "작업 중", "indeterminate"), hit("A-3", "검수 중", "indeterminate"), hit("A-4", "작업 중", "indeterminate")])
        #expect(families.count == 1 && families[0].groups.map(\.status) == ["작업 중", "검수 중", "대기 중"])
        #expect(families[0].issues.map(\.key) == ["A-2", "A-4", "A-3", "A-1"])
        // Two projects, one name.
        let mixed = StatusGroup.groups([hit("A-1", "검토 대기", "new"), hit("B-1", "검토 대기", "indeterminate"), hit("A-2", "검토 대기", "new")])
        #expect(mixed.map(\.category) == ["indeterminate", "new"] && mixed.map { $0.issues.map(\.key) } == [["B-1"], ["A-1", "A-2"]])
    }

    @Test func aParentOfMineIsTheHeadWithItsOwnStatus() {
        let families = WorkFamily.families([hit("P-1", "indeterminate", under: "E-1"), hit("A-1", under: "P-1")])
        #expect(families.map(\.parent?.key) == ["P-1"] && families[0].parent?.status == "indeterminate" && families[0].issues.map(\.key) == ["A-1"])
    }

    /// Every issue is there once, however many levels of them are mine.
    @Test func noneIsLostNorTwice() {
        let hits = [hit("E-1"), hit("S-1", under: "E-1"), hit("T-1", under: "S-1"), hit("S-2", under: "E-2")]
        #expect(shape(hits) == ["S-1: T-1", "E-2: S-2", "-: E-1"])
        let deep = [hit("A"), hit("B", under: "A"), hit("C", under: "B"), hit("D", under: "C")]
        #expect(shape(deep) == ["A: B", "C: D"])
        #expect(shape(deep.reversed()) == ["C: D", "A: B"])
        #expect(shape(deep + [hit("E", under: "D")]) == ["B: C", "D: E", "-: A"])
        #expect(shape([hit("A", under: "B"), hit("B", under: "A")]) == ["A: B"])
    }
}
