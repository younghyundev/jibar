import Foundation

/// How a day an issue is due looks from today.
public struct Deadline: Equatable, Sendable {
    /// Below zero once it has passed.
    public let daysLeft: Int
    /// How much of the time since the start is gone, from 0 to 1. Nil without a start before it.
    public let share: Double?

    public var text: String { daysLeft == 0 ? localized("오늘까지") : daysLeft > 0 ? localized("\(daysLeft)일 남음") : localized("\(-daysLeft)일 지남") }

    /// The days as Jira writes them.
    public init?(start: String?, due: String?, today: Date = .now) {
        // The time zone `JiraDay` reads days in.
        let calendar = Calendar(identifier: .gregorian)
        func days(to text: String?) -> Int? {
            text.flatMap(JiraDay.date).flatMap { calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: $0)).day }
        }
        guard let left = days(to: due) else { return nil }
        daysLeft = left
        share = days(to: start).flatMap { start in
            start < left ? min(1, max(0, Double(-start) / Double(left - start))) : nil
        }
    }
}
