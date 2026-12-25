import JiraCore
import SwiftUI

/// The tabs with the count as a mark. To VoiceOver they are the usual ones.
struct MenuTabs: View {
    @Binding var tab: AppModel.Tab
    let unread: String?
    @AppStorage(Zoom.key) private var zoom = 1.0

    var body: some View {
        HStack(spacing: 2) { part(.notices, localized("알림"), count: unread); part(.work, localized("내 작업")) }
            .padding(2).background(.primary.opacity(0.07), in: .rect(cornerRadius: 8))
            .accessibilityRepresentation { TabPicker(tab: $tab, unread: unread) }
    }

    private func part(_ part: AppModel.Tab, _ name: String, count: String? = nil) -> some View {
        Button { tab = part } label: {
            HStack(spacing: 5) {
                Text(name).scaledFont(12, tab == part ? .semibold : .regular)
                if let count {
                    Text(count).scaledFont(10, .semibold).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 5).frame(minWidth: 16 * zoom, minHeight: 15 * zoom).background(.tint, in: .capsule)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24 * zoom)
            .background(tab == part ? AnyShapeStyle(Color(nsColor: .controlColor)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// An issue with what is new in it. Its top opens it with all of that, a line the one it shows.
struct NoticeCard: View {
    let model: AppModel
    let group: NoticeGroup
    var isOpen = false
    /// Where read ones are too, those that aren't stand out.
    var marksUnread = false
    let openAll: () -> Void
    let open: (Notice) -> Void
    static let lineLimit = 3
    @State private var showsAll = false
    @Environment(\.colorSchemeContrast) private var contrast

    private var unread: [Notice] { group.notices.filter { !$0.isRead } }
    /// What was read steps back, but not where it is open, nor where more contrast is asked for.
    private func opacity(_ isRead: Bool) -> Double { marksUnread && isRead && !isOpen && contrast == .standard ? 0.65 : 1 }

    var body: some View {
        let issue = group.key.flatMap(model.issue)
        DetailCard {
            VStack(alignment: .leading, spacing: 0) {
                CardButton(action: openAll) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(group.title).scaledFont(13, marksUnread && unread.isEmpty ? .regular : .semibold).lineLimit(1)
                            if marksUnread, !unread.isEmpty { Spacer(minLength: 0); Circle().fill(.tint).frame(width: 8, height: 8).accessibilityLabel("안 읽음") }
                        }
                        if let key = group.key {
                            KeyLine(key: key, issue: issue)
                        }
                    }
                }
                .help(group.title).contextMenu { menu(unread, url: group.key.flatMap { model.client?.site.issueURL($0) } ?? group.notices[0].url) }
                .opacity(opacity(unread.isEmpty))
                ForEach(showsAll ? group.notices[...] : group.notices.prefix(Self.lineLimit)) { notice in
                    CardButton { open(notice) } label: { NoticeLine(notice: notice, isMarked: marksUnread && !notice.isRead && unread.count < group.notices.count) }
                        .accessibilityValue(notice.isRead ? "" : "안 읽음")
                        .contextMenu { menu(notice.isRead ? [] : [notice], url: notice.url) }.opacity(opacity(notice.isRead))
                }
                if !showsAll, group.notices.count > Self.lineLimit {
                    CardButton { showsAll = true } label: { Text("알림 \(group.notices.count - Self.lineLimit)개 더 보기").scaledFont(11).foregroundStyle(.secondary) }
                }
            }
            .padding(4)
        }
        .overlay { if isOpen { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2) } }
        .accessibilityElement(children: .contain).accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

private extension NoticeCard {
    @ViewBuilder func menu(_ unread: [Notice], url: URL?) -> some View {
        if !unread.isEmpty { Button("읽음으로 표시") { Task { await model.markRead(unread.map(\.id)) } } }
        if let url { LinkButtons(url: url) }
    }
}

/// An issue's key with its status, as far as that is known.
struct KeyLine: View {
    let key: String
    let issue: Hit?

    var body: some View {
        HStack(spacing: 5) {
            if let issue { Circle().fill(StatusLabel.color(issue.statusCategory)).frame(width: 7, height: 7) }
            Text([key, issue?.status].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
        }
        .scaledFont(11).foregroundStyle(.secondary)
    }
}

/// Who did or said what, and when.
private struct NoticeLine: View {
    let notice: Notice
    /// Unread among read ones.
    let isMarked: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if let actor = notice.actor { Avatar(name: actor, url: notice.avatar) }
            text.scaledFont(12).lineLimit(2)
            Spacer(minLength: 4)
            if let date = notice.date { Text(recentTime(date)).scaledFont(10).monospacedDigit().foregroundStyle(.secondary).fixedSize() }
            if isMarked { Circle().fill(.tint).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 } }
        }
    }

    private var text: Text {
        let said = Text(notice.excerpt ?? notice.message)
        guard let actor = notice.actor else { return said }
        // A long name would leave no room for what was said.
        return Text(actor.count > 12 ? actor.prefix(12) + "…" : actor[...]).fontWeight(.semibold) + Text("  ") + said
    }
}

/// My issues of one status.
struct WorkCard: View {
    let model: AppModel
    let group: StatusGroup
    var openKey: String?
    let open: (Hit) -> Void

    var body: some View {
        DetailCard {
            VStack(alignment: .leading, spacing: 0) {
                WorkHeader(group: group).padding(.horizontal, 6).padding(.top, 2)
                ForEach(group.issues) { hit in
                    // One view for each issue: the list scrolls to the first, which would be the line above it.
                    VStack(alignment: .leading, spacing: 0) {
                        if hit.id != group.issues.first?.id { Divider().padding(.horizontal, 6) }
                        CardButton { open(hit) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(hit.summary).scaledFont(12).lineLimit(1)
                                Spacer(minLength: 0)
                                if hit.statusCategory != "done", let deadline = Deadline(start: nil, due: hit.due) {
                                    Text(deadline.text).scaledFont(11, deadline.daysLeft < 0 ? .semibold : .regular)
                                        .foregroundStyle(deadline.daysLeft < 0 ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).fixedSize()
                                }
                            }
                        }
                        .background(.tint.opacity(hit.key == openKey ? 0.14 : 0), in: .rect(cornerRadius: 6))
                        .help("\(hit.key) \(hit.summary)").accessibilityAddTraits(hit.key == openKey ? .isSelected : [])
                        .contextMenu { if let url = model.client?.site.issueURL(hit.key) { LinkButtons(url: url) } }
                    }
                    .id(hit.key)
                }
            }
            .padding(4)
        }
    }
}

/// Lights up under the pointer.
struct CardButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            label.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 5)
                .background(.primary.opacity(isOver ? 0.07 : 0), in: .rect(cornerRadius: 6)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isOver = $0 }
    }
}

extension Deadline {
    var text: String { daysLeft == 0 ? localized("오늘까지") : daysLeft > 0 ? localized("\(daysLeft)일 남음") : localized("\(-daysLeft)일 지남") }
}

/// Within the hour as minutes, then as the time of today, then as the day.
func recentTime(_ date: Date, now: Date = .now) -> String {
    let minutes = Int(now.timeIntervalSince(date) / 60)
    return switch minutes {
    case ..<0: shortTime(date)
    case 0: localized("방금")
    case 1..<60: localized("\(minutes)분 전")
    default: Calendar.current.isDateInYesterday(date) ? localized("어제") : shortTime(date)
    }
}
