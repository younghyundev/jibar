import JiraCore
import SwiftUI

/// Picks a day with one click, and shows on which days other issues of mine are due.
struct DayPicker: View {
    let day: Date?
    /// Also when the day it has can't be read.
    let canClear: Bool
    /// My other issues by the day they are due.
    let dues: [String: [Hit]]
    /// Nil takes the day away.
    let save: (Date?) -> Void
    @State private var month: MonthPage
    @State private var hovered: Date?
    /// Where the arrow keys are, once one was pressed.
    @State private var cursor: Date?
    @FocusState private var isFocused: Bool
    @AppStorage(Zoom.key) private var zoom = 1.0
    @State private var today = Date.now
    private let calendar = MonthPage.calendar
    private static let nameLimit = 3

    init(day: Date?, canClear: Bool, dues: [String: [Hit]], save: @escaping (Date?) -> Void) {
        self.day = day; self.canClear = canClear; self.dues = dues; self.save = save
        _month = State(initialValue: MonthPage(of: day ?? .now))
    }

    private func isDay(_ one: Date, _ other: Date?) -> Bool { other.map { calendar.isDate(one, inSameDayAs: $0) } ?? false }
    /// Shown only while return is the calendar's.
    private var place: Date? { isFocused ? cursor : nil }
    private func mine(_ day: Date) -> [Hit] { dues[JiraDay.text(day)] ?? [] }
    private func label(_ date: Date) -> String {
        let count = mine(date).count
        return [date.formatted(JiraDay.style.year().month().day().weekday(.wide)), isDay(date, today) ? localized("오늘") : nil, count > 0 ? localized("내 티켓 \(count)개") : nil].compactMap(\.self).joined(separator: ", ")
    }

    /// With large letters it can be higher than the screen.
    private var isTall: Bool {
        var height = 266.0
        if !dues.isEmpty { height += 68 }
        if canClear { height += 24 }
        return 90 + height * zoom > limit
    }
    private var limit: Double {
        guard let screen = NSApp.keyWindow?.screen ?? NSScreen.main else { return 700 }
        return Double(screen.visibleFrame.height) - 60
    }

    var body: some View {
        Group {
            if isTall {
                ScrollViewReader { place in
                    // Return saves the keyboard's day, so that has to be in sight.
                    ScrollView { content }.frame(height: limit).onChange(of: cursor) { if let cursor { place.scrollTo(cursor) } }
                }
            } else { content }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in today = .now }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) { ForEach(MonthPage.quick(from: today), id: \.name, content: quick) }
            HStack(spacing: 2) {
                Text(month.first.formatted(JiraDay.style.year().month(.wide))).scaledFont(13, .semibold).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                IconButton(name: localized("이전 달"), icon: "chevron.left", size: 12) { turn(-1) }
                IconButton(name: localized("다음 달"), icon: "chevron.right", size: 12) { turn(1) }
            }
            .padding(.leading, 8)
            grid
            if !dues.isEmpty { Divider(); names }
            if canClear {
                Divider()
                Button { save(nil) } label: { Text("지우기").scaledFont(12).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 4) }
                    .buttonStyle(PressStyle()).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(12).frame(width: 276 * max(1, zoom))
    }

    private func quick(_ quick: MonthPage.Quick) -> some View {
        Button { save(quick.day) } label: {
            Text(quick.name).scaledFont(12, .medium).lineLimit(1).fixedSize().padding(.horizontal, 9).frame(minHeight: 26 * zoom)
                .overlay { if isDay(quick.day, day) { RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 1.5) } }
        }
        .buttonStyle(ControlStyle()).onHover { hover(quick.day, $0) }
        .accessibilityAddTraits(isDay(quick.day, day) ? .isSelected : [])
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
            ForEach(Array(month.weekdays.enumerated()), id: \.offset) { Text($1).scaledFont(11).foregroundStyle(.secondary).frame(height: 20 * zoom).accessibilityHidden(true) }
            ForEach(month.days, id: \.self, content: cell)
        }
        // One stop for the keyboard, on its own: return on a button beside it is that button's.
        .focusable().focusEffectDisabled().focused($isFocused)
        .onMoveCommand(perform: move)
        .onKeyPress(.return) {
            guard let cursor else { return .ignored }
            save(cursor)
            return .handled
        }
        .onAppear { isFocused = true }
    }

    private func cell(_ date: Date) -> some View {
        let isChosen = isDay(date, day), isToday = isDay(date, today), count = mine(date).count
        return Button { save(date) } label: {
            Text("\(calendar.component(.day, from: date))").scaledFont(12, isChosen || isToday ? .semibold : .regular).monospacedDigit()
                .foregroundStyle(isChosen ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : month.contains(date) ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(width: 30 * zoom, height: 30 * zoom)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 2) { ForEach(0..<min(count, 2), id: \.self) { _ in Circle().frame(width: 3.5, height: 3.5) } }
                        .foregroundStyle(isChosen ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.secondary)).padding(.bottom, 3)
                }
        }
        .focusable(false).buttonStyle(DayStyle(isChosen: isChosen, hasRing: isDay(date, place) || isToday && !isChosen, isStrong: isDay(date, place)))
        .onHover { hover(date, $0) }
        .accessibilityLabel(label(date))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var names: some View {
        let shown = hovered ?? cursor ?? day ?? today, issues = mine(shown)
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(JiraDay.short(shown))에 끝나는 내 티켓 \(issues.count)개").scaledFont(11).foregroundStyle(.secondary)
            ForEach(issues.prefix(issues.count > Self.nameLimit ? Self.nameLimit - 1 : Self.nameLimit)) { Text($0.summary).scaledFont(12).lineLimit(1).truncationMode(.tail).help("\($0.key) \($0.summary)") }
            if issues.count > Self.nameLimit { Text("외 \(issues.count - Self.nameLimit + 1)개").scaledFont(12).foregroundStyle(.secondary) }
        }
        // As high for every day, so that nothing moves under the pointer.
        .frame(maxWidth: .infinity, minHeight: 68 * zoom, alignment: .topLeading).padding(.horizontal, 8).accessibilityElement(children: .combine)
    }

    private func hover(_ date: Date, _ isOver: Bool) { if isOver { hovered = date } else if hovered == date { hovered = nil } }

    /// The keyboard's day would be out of sight, and return would still save it.
    private func turn(_ months: Int) { month = month.moved(by: months); cursor = nil; hovered = nil }

    private func move(_ direction: MoveCommandDirection) {
        let step = switch direction { case .left: -1; case .right: 1; case .up: -7; case .down: 7; @unknown default: 0 }
        // From a day that can be seen; in a month without one its first day comes first.
        let start = cursor ?? [day, today].compactMap(\.self).first(where: month.contains)
        guard let next = start.map({ calendar.date(byAdding: .day, value: step, to: calendar.startOfDay(for: $0)) }) ?? month.first else { return }
        cursor = next; hovered = nil
        if !month.contains(next) { month = MonthPage(of: next) }
        // The keyboard stays on the calendar as a whole, so the day is said.
        AccessibilityNotification.Announcement(label(next)).post()
    }
}

private struct DayStyle: ButtonStyle {
    let isChosen: Bool
    let hasRing: Bool
    /// Where the keyboard is, not today.
    let isStrong: Bool
    @State private var isOver = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(isOver || configuration.isPressed ? 0.1 : 0)), in: .rect(cornerRadius: 8))
            .overlay { if hasRing { RoundedRectangle(cornerRadius: 8).strokeBorder(isStrong ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary), lineWidth: 1.5) } }
            .contentShape(.rect).onHover { isOver = $0 }
    }
}
