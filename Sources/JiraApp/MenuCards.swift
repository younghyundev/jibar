import JiraCore
import SwiftUI

/// The tabs with the count as a mark. To VoiceOver they are the usual ones.
struct MenuTabs: View {
    /// Lets through what is behind the window, as the cards below it do.
    private static let chosen = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .controlColor : NSColor(white: 1, alpha: 0.6) })
    @Binding var tab: AppModel.Tab
    let unread: String?
    @AppStorage(Zoom.key) private var zoom = 1.0
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) { part(.notices, localized("알림"), count: unread); part(.work, localized("내 작업")) }
            // Behind both names, so that it slides under them. They don't move: one that gets bolder would fade out meanwhile.
            .background { RoundedRectangle(cornerRadius: 6).fill(Self.chosen).matchedGeometryEffect(id: tab, in: space, isSource: false).animation(Motion.move(), value: tab) }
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
            .matchedGeometryEffect(id: part, in: space)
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
    /// Of its text only the strong one does: the secondary one would be too faint to read.
    private func opacity(_ isRead: Bool) -> Double { marksUnread && isRead && !isOpen && contrast == .standard ? 0.65 : 1 }

    var body: some View {
        let issue = group.key.flatMap(model.issue)
        DetailCard {
            VStack(alignment: .leading, spacing: 0) {
                CardButton(action: openAll) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(group.title).scaledFont(13, marksUnread && unread.isEmpty ? .regular : .semibold).lineLimit(1).opacity(opacity(unread.isEmpty))
                            if marksUnread, !unread.isEmpty { Spacer(minLength: 0); Circle().fill(.tint).frame(width: 8, height: 8).accessibilityLabel("안 읽음") }
                        }
                        if let key = group.key {
                            KeyLine(key: key, issue: issue)
                        }
                    }
                }
                .help(group.title).contextMenu { menu(unread, url: group.key.flatMap { model.client?.site.issueURL($0) } ?? group.notices[0].url) }
                ForEach(showsAll ? group.notices[...] : group.notices.prefix(Self.lineLimit)) { notice in
                    CardButton { open(notice) } label: { NoticeLine(notice: notice, isMarked: marksUnread && !notice.isRead && unread.count < group.notices.count, strength: opacity(notice.isRead)) }
                        .accessibilityValue(notice.isRead ? "" : "안 읽음")
                        .contextMenu { menu(notice.isRead ? [] : [notice], url: notice.url) }.transition(Motion.row)
                }
                if !showsAll, group.notices.count > Self.lineLimit {
                    CardButton { withAnimation(Motion.move(0.28)) { showsAll = true } } label: { Text("알림 \(group.notices.count - Self.lineLimit)개 더 보기").scaledFont(11).foregroundStyle(.secondary) }
                }
            }
            .padding(4)
        }
        // What was read steps back softly.
        .animation(Motion.fade(), value: unread.count)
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
    /// Nil when it isn't known.
    let status: String?
    let category: String?

    init(key: String, issue: Hit?) { self.init(key: key, status: issue?.status, category: issue?.statusCategory) }
    init(key: String, status: String?, category: String?) { self.key = key; self.status = status; self.category = category }

    var body: some View {
        HStack(spacing: 5) {
            if status?.isEmpty == false { Circle().fill(StatusLabel.color(category)).frame(width: 7, height: 7) }
            Text([key, status].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
        }
        .scaledFont(11).foregroundStyle(.secondary)
    }
}

/// Who did or said what, and when.
private struct NoticeLine: View {
    let notice: Notice
    /// Unread among read ones.
    let isMarked: Bool
    /// Of the strong text.
    let strength: Double

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if let actor = notice.actor { Avatar(name: actor, url: notice.avatar).opacity(strength) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    text.scaledFont(12).lineLimit(2)
                    Spacer(minLength: 4)
                    if let date = notice.date { Text(recentTime(date)).scaledFont(10).monospacedDigit().foregroundStyle(.secondary).fixedSize() }
                    if isMarked { Circle().fill(.tint).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 } }
                }
                if showsValues { ChangeList(changes: notice.changes, strength: strength) }
                // Not what the one who reacted wrote.
                if notice.kind == .reaction, let comment = notice.excerpt {
                    Text(comment).scaledFont(11).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 8)
                        .overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 2) }
                }
            }
        }
    }

    private var showsValues: Bool { notice.changes.count > 1 || notice.changes.first?.value != nil }

    private var text: Text {
        let said = notice.kind == .reaction ? nil : notice.excerpt
        guard let actor = notice.actor else { return strong(said ?? notice.message) }
        // A long name would leave no room for what was said.
        let name = strong(actor.count > 12 ? actor.prefix(12) + "…" : actor).fontWeight(.semibold)
        if showsValues { return name }
        if let change = notice.changes.first { return name + Text(verbatim: "  ") + Text(change.line).foregroundStyle(.secondary) }
        // Jira's sentence goes on after the name.
        return name + Text(verbatim: said == nil ? " " : "  ") + strong(said ?? notice.message)
    }

    private func strong(_ text: String) -> Text { Text(text).foregroundStyle(.primary.opacity(strength)) }
}

/// What an update changed, a line for each field. Where that is too narrow, the field stands above its values.
private struct ChangeList: View {
    let changes: [Change]
    /// Of the new values.
    let strength: Double

    /// Two fields of a site may have the same name.
    private var shown: [(offset: Int, element: Change)] { Array(changes.prefix(Change.limit).enumerated()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ViewThatFits(in: .horizontal) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 3) {
                    ForEach(shown, id: \.offset) { _, change in GridRow { name(change); value(change) } }
                }
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(shown, id: \.offset) { _, change in
                        VStack(alignment: .leading, spacing: 1) {
                            name(change)
                            // Each on its own, so that a long old value doesn't hide the new one.
                            if let value = change.value, let old = value.old {
                                Text(old).foregroundStyle(.secondary)
                                (arrow + new(value.new)).lineLimit(2)
                            } else { value(change).lineLimit(2) }
                        }
                    }
                }
            }
            .scaledFont(12).lineLimit(1)
            if changes.count > Change.limit { Text("외 \(changes.count - Change.limit)개").scaledFont(11).foregroundStyle(.secondary) }
        }
    }

    private func name(_ change: Change) -> some View { Text(change.field).foregroundStyle(.secondary) }

    private var arrow: Text { Text(verbatim: "→ ").foregroundStyle(.secondary) }
    private func new(_ text: String) -> Text { Text(text).fontWeight(.medium).foregroundStyle(.primary.opacity(strength)) }

    private func value(_ change: Change) -> Text {
        guard let value = change.value else { return Text("수정됨").foregroundStyle(.secondary) }
        return value.old.map { Text(verbatim: "\($0) ").foregroundStyle(.secondary) + arrow + new(value.new) } ?? new(value.new)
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
                    WorkLine(model: model, hit: hit, isOpen: hit.key == openKey, hasDivider: hit.id != group.issues.first?.id) { open(hit) }
                }
            }
            .padding(4)
        }
    }
}

/// My issues of one parent, under it and the status each has.
struct FamilyCard: View {
    let model: AppModel
    let family: WorkFamily
    var openKey: String?
    let open: (String) -> Void

    var body: some View {
        DetailCard {
            VStack(alignment: .leading, spacing: 0) {
                if let parent = family.parent {
                    CardButton { open(parent.key) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) { Text(parent.summary.isEmpty ? parent.key : parent.summary).scaledFont(13, .semibold).lineLimit(1); Spacer(minLength: 0); count }
                            KeyLine(key: parent.key, status: parent.status, category: parent.statusCategory)
                        }
                    }
                    .background(.tint.opacity(parent.key == openKey ? 0.14 : 0), in: .rect(cornerRadius: 6))
                    .help("\(parent.key) \(parent.summary)").accessibilityAddTraits(parent.key == openKey ? [.isHeader, .isSelected] : .isHeader)
                    .contextMenu { if let url = model.client?.site.issueURL(parent.key) { LinkButtons(url: url) } }.id(parent.key)
                } else {
                    HStack(spacing: 6) { Text("상위 항목 없음").scaledFont(12).foregroundStyle(.secondary); Spacer(minLength: 0); count }
                        .padding(.horizontal, 6).padding(.vertical, 5).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                }
                ForEach(family.groups) { group in
                    Divider().padding(.horizontal, 6)
                    HStack(spacing: 6) {
                        StatusTag(name: group.status, category: group.category).help(group.status)
                        Text("\(group.issues.count)").scaledFont(11).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 6).padding(.top, 7).padding(.bottom, 2).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                    ForEach(group.issues) { hit in WorkLine(model: model, hit: hit, isOpen: hit.key == openKey, hasDivider: false) { open(hit.key) } }
                }
            }
            .padding(4)
        }
    }

    @ViewBuilder private var count: some View {
        if family.issues.count > 1 { Text("\(family.issues.count)").scaledFont(11).monospacedDigit().foregroundStyle(.secondary) }
    }
}

/// A status in the colors it has in an issue's text.
struct StatusTag: View {
    let name: String
    let category: String?

    var body: some View {
        Text(name).scaledFont(11, .medium).lineLimit(1).padding(.horizontal, 5).padding(.vertical, 1.5).background(Self.fill(category), in: .rect(cornerRadius: 4))
    }

    /// As `--s-blue` and the others in `IssuePage`.
    private static func fill(_ category: String?) -> Color {
        let (light, dark) = switch category { case "done": (0xbaf3db, 0x164b35); case "indeterminate": (0xcfe1fd, 0x123263); default: (0xdddee1, 0x4b4d51) }
        return Color(nsColor: NSColor(name: nil) {
            let hex = $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

private struct WorkLine: View {
    let model: AppModel
    let hit: Hit
    let isOpen: Bool
    let hasDivider: Bool
    let open: () -> Void

    var body: some View {
        // One view for each issue: the list scrolls to the first, which would be the line above it.
        VStack(alignment: .leading, spacing: 0) {
            if hasDivider { Divider().padding(.horizontal, 6) }
            CardButton(action: open) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(hit.summary).scaledFont(12).lineLimit(1)
                    Spacer(minLength: 0)
                    if hit.statusCategory != "done", let deadline = Deadline(start: nil, due: hit.due) {
                        Text(deadline.text).scaledFont(11, deadline.daysLeft < 0 ? .semibold : .regular)
                            .foregroundStyle(deadline.daysLeft < 0 ? AnyShapeStyle(Color.late) : AnyShapeStyle(.secondary)).fixedSize()
                    }
                }
            }
            .background(.tint.opacity(isOpen ? 0.14 : 0), in: .rect(cornerRadius: 6))
            .help("\(hit.key) \(hit.summary)").accessibilityAddTraits(isOpen ? .isSelected : [])
            .contextMenu { if let url = model.client?.site.issueURL(hit.key) { LinkButtons(url: url) } }
        }
        .id(hit.key)
    }
}

/// Lights up under the pointer.
struct CardButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) { label.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 5) }
            // As wide as the card, it would shake that if it shrank.
            .buttonStyle(PressStyle(fill: AnyShapeStyle(.primary.opacity(0.07)), scale: 1))
    }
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
