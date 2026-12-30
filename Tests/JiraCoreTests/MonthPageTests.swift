import Foundation
import Testing
@testable import JiraCore

@Suite struct MonthPageTests {
    private func day(_ text: String) throws -> Date { try #require(JiraDay.date(text)) }
    private var sundayFirst: Calendar { var calendar = Calendar(identifier: .gregorian); calendar.firstWeekday = 1; return calendar }
    private var mondayFirst: Calendar { var calendar = Calendar(identifier: .gregorian); calendar.firstWeekday = 2; return calendar }

    @Test func fillsWholeWeeks() throws {
        // January 2027 begins on a Friday.
        let page = MonthPage(of: try day("2027-01-14"), calendar: sundayFirst)
        #expect(page.days.map(JiraDay.text).first == "2026-12-27" && page.days.map(JiraDay.text).last == "2027-02-06" && page.days.count == 42)
        #expect(!page.contains(page.days[4]) && page.contains(page.days[5]) && JiraDay.text(page.first) == "2027-01-01")
        let monday = MonthPage(of: try day("2027-01-14"), calendar: mondayFirst)
        #expect(JiraDay.text(monday.days[0]) == "2026-12-28" && monday.days.count == 35)
        // February 2026 fits four weeks exactly.
        #expect(MonthPage(of: try day("2026-02-10"), calendar: sundayFirst).days.count == 28)
    }

    @Test func theColumnsAreNamedInTheirOrder() throws {
        let sunday = MonthPage(of: try day("2027-01-14"), calendar: sundayFirst), monday = MonthPage(of: try day("2027-01-14"), calendar: mondayFirst)
        #expect(sunday.weekdays.count == 7 && Array(sunday.weekdays[1...]) + [sunday.weekdays[0]] == monday.weekdays)
    }

    @Test func goesOverTheYear() throws {
        let page = MonthPage(of: try day("2026-12-31"), calendar: sundayFirst)
        #expect(JiraDay.text(page.moved(by: 1).first) == "2027-01-01" && page.moved(by: 1).moved(by: -1) == page)
    }

    @Test(arguments: [("2026-12-30", ["2026-12-30", "2026-12-31", "2027-01-04"]), ("2027-01-04", ["2027-01-04", "2027-01-05", "2027-01-11"]), ("2027-01-03", ["2027-01-03", "2027-01-04"])])
    func offersTheNearDaysOnce(today: String, days: [String]) throws {
        #expect(MonthPage.quick(from: try day(today).addingTimeInterval(15 * 3600), calendar: sundayFirst).map { JiraDay.text($0.day) } == days)
    }

    /// Where the clocks change at midnight, that Sunday has no 0:00.
    @Test func mondayIsThereOnceWhenTheClocksChange() throws {
        var calendar = sundayFirst
        calendar.timeZone = try #require(TimeZone(identifier: "America/Havana"))
        let sunday = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12)))
        #expect(MonthPage.quick(from: sunday, calendar: calendar).count == 2)
    }

    @Test func knowsWhatElseIsDue() {
        func hit(_ key: String, _ due: String?, _ category: String = "new") -> Hit { Hit(key: key, summary: key, type: nil, status: category, statusCategory: category, updated: nil, due: due) }
        let dues = MonthPage.dues([hit("A-1", "2026-12-31"), hit("A-2", "2026-12-31"), hit("A-3", nil), hit("A-4", "2026-12-31", "done"), hit("A-5", "2027-01-02")], except: "A-2")
        #expect(dues.mapValues { $0.map(\.key) } == ["2026-12-31": ["A-1"], "2027-01-02": ["A-5"]])
    }
}
