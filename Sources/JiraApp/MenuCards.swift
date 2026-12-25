import JiraCore
import SwiftUI

/// The tabs as in the menu bar's window, with the count as a mark. To VoiceOver they are the usual ones.
struct MenuTabs: View {
    @Binding var tab: AppModel.Tab
    let unread: String?
    @AppStorage(Zoom.key) private var zoom = 1.0

    var body: some View {
        HStack(spacing: 2) { part(.notices, "알림", count: unread); part(.work, "내 작업") }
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
    let group: NoticeGroup
    /// What the issue is like now. Nil until it is known.
    let issue: Hit?
    let openAll: () -> Void
    let open: (Notice) -> Void
    static let lineLimit = 3

    var body: some View {
        DetailCard {
            VStack(alignment: .leading, spacing: 0) {
                CardButton(action: openAll) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.title).scaledFont(13, .semibold).lineLimit(1)
                        if let key = group.key {
                            HStack(spacing: 5) {
                                if let issue { Circle().fill(StatusLabel.color(issue.statusCategory)).frame(width: 7, height: 7) }
                                Text([key, issue?.status].compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
                            }
                            .scaledFont(11).foregroundStyle(.secondary)
                        }
                    }
                }
                .help(group.title)
                ForEach(group.notices.prefix(Self.lineLimit)) { notice in CardButton { open(notice) } label: { NoticeLine(notice: notice) } }
                if group.notices.count > Self.lineLimit {
                    Text("알림 \(group.notices.count - Self.lineLimit)개 더").scaledFont(11).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 4)
                }
            }
            .padding(4)
        }
    }
}

/// Who did or said what, and when.
private struct NoticeLine: View {
    let notice: Notice

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if let actor = notice.actor { Avatar(name: actor, url: notice.avatar) }
            text.scaledFont(12).lineLimit(2)
            Spacer(minLength: 4)
            if let date = notice.date { Text(recentTime(date)).scaledFont(10).monospacedDigit().foregroundStyle(.secondary).fixedSize() }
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
    let group: StatusGroup
    let open: (Hit) -> Void

    var body: some View {
        DetailCard {
            VStack(alignment: .leading, spacing: 0) {
                WorkHeader(group: group).padding(.horizontal, 6).padding(.top, 2)
                ForEach(group.issues) { hit in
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
                    .help("\(hit.key) \(hit.summary)")
                }
            }
            .padding(4)
        }
    }
}

/// Lights up under the pointer.
private struct CardButton<Label: View>: View {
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
    var text: String { daysLeft == 0 ? "오늘까지" : daysLeft > 0 ? "\(daysLeft)일 남음" : "\(-daysLeft)일 지남" }
}

/// Within the hour as minutes, then as the time of today, then as the day.
func recentTime(_ date: Date, now: Date = .now) -> String {
    let minutes = Int(now.timeIntervalSince(date) / 60)
    return switch minutes {
    case ..<0: shortTime(date)
    case 0: "방금"
    case 1..<60: "\(minutes)분 전"
    default: Calendar.current.isDateInYesterday(date) ? "어제" : shortTime(date)
    }
}
