import JiraCore
import SwiftUI

/// What was changed in the issue, in the place of its details: by day, the latest first.
struct LogPanel: View {
    let model: AppModel
    let log: IssueLog
    let issue: Issue
    let close: () -> Void
    /// Esc may have something else to close first.
    let escape: () -> Void
    @State private var isScrolled = false
    @State private var today = Date.now

    var body: some View {
        // The head stays; the changes move under it.
        VStack(spacing: 0) {
            HStack {
                Text("변경 이력").scaledFont(14, .semibold).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                IconButton(name: localized("변경 이력 닫기"), icon: "xmark", size: 12, action: close)
            }
            .padding(.leading, 18).padding(6).overlay(alignment: .bottom) { Divider().opacity(isScrolled ? 1 : 0) }
            content
        }
        .background { EscapeKey(yields: { model.isWritingTitle }, action: escape) }
        .onNewDay { today = .now }
        .accessibilityElement(children: .contain).accessibilityLabel("변경 이력")
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let error = log.error {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).scaledFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("다시 시도", action: model.retryLog).controlSize(.small)
                    }
                    .padding(.horizontal, 8)
                } else if log.entries == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 8) }
                ForEach(log.days(createdBy: issue.details.creator, at: issue.details.created)) { day in
                    Text(name(of: day.id)).scaledFont(12, .medium).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.top, 4).accessibilityAddTraits(.isHeader)
                    DetailCard {
                        ForEach(day.entries) { entry in
                            if entry.id != day.entries.first?.id { Divider().padding(.leading, 40) }
                            line(entry)
                        }
                    }
                }
                if log.isCut { Text("최근 변경 \(IssueLog.limit)번까지만 보여 줍니다.").scaledFont(11).foregroundStyle(.secondary).padding(.horizontal, 6) }
            }
            .padding(.horizontal, 12).padding(.bottom, 12)
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { isScrolled = $1 }
    }

    /// `today` only makes this look again at midnight.
    private func name(of day: Date) -> String {
        _ = today
        let weekday = day.formatted(Date.FormatStyle(locale: AppLanguage.locale).weekday(.wide))
        return "\(nearDay(day).capitalized) · \(weekday)"
    }

    private func line(_ entry: IssueLog.Entry) -> some View {
        let author = entry.author?.name ?? localized("알 수 없는 사용자")
        return HStack(alignment: .top, spacing: 8) {
            Avatar(name: author, url: entry.author?.avatar, size: 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(author).scaledFont(12, .semibold).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(entry.date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: AppLanguage.locale))).scaledFont(11).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                if entry.changes.isEmpty { Text("티켓 만듦").scaledFont(12).foregroundStyle(.secondary) }
                ForEach(Array(entry.changes.enumerated()), id: \.offset) { _, change in text(of: change).scaledFont(12).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine).help(longTime(entry.date))
    }

    private func text(of change: Change) -> Text {
        guard let value = change.value else { return Text(change.line).foregroundStyle(.secondary) }
        let old = value.old.map { Text(verbatim: "\($0) → ").foregroundStyle(.secondary) } ?? Text(verbatim: "")
        return Text(verbatim: "\(change.field) ").foregroundStyle(.secondary) + old + Text(value.new).fontWeight(.medium)
    }
}
