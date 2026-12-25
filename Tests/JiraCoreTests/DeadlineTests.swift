import Foundation
import Testing
@testable import JiraCore

@Suite struct DeadlineTests {
    private let noon = JiraDay.date("2026-12-25")!.addingTimeInterval(12 * 3600)

    private func deadline(_ start: String?, _ due: String?) -> Deadline? { Deadline(start: start, due: due, today: noon) }

    @Test func countsWholeDaysWhateverTheHour() {
        #expect(deadline(nil, "2026-12-31")?.daysLeft == 6)
        #expect(deadline(nil, "2026-12-25")?.daysLeft == 0)
        #expect(deadline(nil, "2026-12-23")?.daysLeft == -2)
        #expect(Deadline(start: nil, due: "2026-12-26", today: noon.addingTimeInterval(11.9 * 3600))?.daysLeft == 1)
        #expect(deadline(nil, "2027-01-01")?.daysLeft == 7)
    }

    @Test func tellsHowMuchTimeIsGone() {
        #expect(deadline("2026-12-22", "2026-12-31")?.share == 1.0 / 3)
        #expect(deadline("2026-12-28", "2026-12-31")?.share == 0)
        #expect(deadline("2026-12-20", "2026-12-23")?.share == 1)
    }

    @Test func leavesOutWhatIsNotKnown() {
        #expect(deadline("2026-12-22", nil) == nil)
        #expect(deadline(nil, "soon") == nil)
        #expect(deadline(nil, "2026-12-31")?.share == nil)
        // Starting on the day it is due, or after it, there is no time to divide.
        #expect(deadline("2026-12-31", "2026-12-31")?.share == nil)
        #expect(deadline("2027-01-02", "2026-12-31")?.share == nil)
    }
}
