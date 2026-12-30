import Foundation

/// A month as a calendar shows it: whole weeks, with days of the months around it.
public struct MonthPage: Equatable, Sendable {
    /// Its first day.
    public let first: Date
    public let days: [Date]
    private let calendar: Calendar

    /// The calendar `JiraDay` counts in, with the weeks of the app's language.
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = AppLanguage.locale
        return calendar
    }

    public init(of date: Date, calendar: Calendar = Self.calendar) {
        self.calendar = calendar
        let first = calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 31
        let before = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        self.first = first
        days = (0..<(before + count + 6) / 7 * 7).compactMap { calendar.date(byAdding: .day, value: $0 - before, to: first) }
    }

    public func moved(by months: Int) -> MonthPage { MonthPage(of: calendar.date(byAdding: .month, value: months, to: first) ?? first, calendar: calendar) }
    public func contains(_ day: Date) -> Bool { calendar.isDate(day, equalTo: first, toGranularity: .month) }

    /// In the order of the columns.
    public var weekdays: [String] {
        let names = calendar.veryShortStandaloneWeekdaySymbols, start = calendar.firstWeekday - 1
        return Array(names[start...] + names[..<start])
    }

    public struct Quick: Equatable, Sendable { public let name: String, day: Date }

    /// The days asked for most. Each only once: on a Sunday the next Monday is tomorrow.
    public static func quick(from today: Date, calendar: Calendar = Self.calendar) -> [Quick] {
        let today = calendar.startOfDay(for: today)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
              let monday = calendar.nextDate(after: today, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime) else { return [] }
        return [Quick(name: localized("오늘").capitalized, day: today), Quick(name: localized("내일"), day: tomorrow)]
            + (calendar.isDate(monday, inSameDayAs: tomorrow) ? [] : [Quick(name: localized("다음 주 월요일"), day: monday)])
    }

    /// Issues that aren't done by the day they are due, as Jira writes it, without the issue `key`.
    public static func dues(_ issues: [Hit], except key: String) -> [String: [Hit]] {
        Dictionary(grouping: issues.filter { $0.key != key && $0.statusCategory != "done" && $0.due != nil }) { $0.due! }
    }
}
