import JiraCore
import SwiftUI

/// Cards below each other in the window's left column. The arrow keys go from one entry to the next.
struct CardList<ID: Hashable & Sendable, Content: View>: View {
    /// What the arrow keys stop at, from top to bottom.
    let entries: [ID]
    let current: ID?
    let go: (ID) -> Void
    @ViewBuilder let content: Content
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                // Not lazy: `scrollTo` doesn't find an issue in a card that isn't there yet, and there are a hundred at most.
                VStack(alignment: .leading, spacing: 8) { content }.padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 10)
            }
            .focusable().focused($isFocused).focusEffectDisabled()
            // A click on a card is where the keys go on from.
            .simultaneousGesture(TapGesture().onEnded { isFocused = true })
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                guard key.modifiers.isDisjoint(with: [.command, .option, .control, .shift]), let next = entries.step(from: current, by: key.key == .upArrow ? -1 : 1) else { return .ignored }
                go(next)
                return .handled
            }
            .onChange(of: current) { if let current, isFocused { reader.scrollTo(current) } }
        }
    }
}

/// The notifications under the issues they are about.
struct NoticeList: View {
    let model: AppModel

    var body: some View {
        let groups = NoticeGroup.groups(model.notices), current = groups.first(where: isOpen)
        CardList(entries: groups.map(\.id), current: current?.id) { id in
            if let group = groups.first(where: { $0.id == id }) { model.select(group) }
        } content: {
            ForEach(groups) { group in
                NoticeCard(model: model, group: group, isOpen: group.id == current?.id, marksUnread: true) { model.select(group) } open: { model.select($0.id) }.id(group.id)
            }
        }
        .task(id: model.lastLook) { await model.lookUpIssues(groups) }
        .overlay {
            if model.notices.isEmpty, model.listError == nil { Text(model.hasLooked ? "알림이 없습니다" : "알림을 불러오는 중…").foregroundStyle(.secondary) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let text = model.listError ?? (model.usesFallback ? localized("알림함을 읽지 못해 최근에 바뀐 내 이슈를 보여 줍니다. 일부 알림은 빠질 수 있습니다.") : nil) {
                NoteBar(text: text).padding(.bottom, 8)
            }
        }
    }

    private func isOpen(_ group: NoticeGroup) -> Bool {
        group.key.map { $0 == model.open?.link.key } ?? (group.id == model.selectedID)
    }
}

/// My issues that aren't done, under the status each has.
struct WorkList: View {
    let model: AppModel

    var body: some View {
        let groups = model.workGroups, current = model.open?.link.key
        CardList(entries: groups.flatMap(\.issues).map(\.key), current: current) { model.openIssue(IssueLink(key: $0)) } content: {
            ForEach(groups) { group in
                WorkCard(model: model, group: group, openKey: current) { if $0.key != current { model.openIssue(IssueLink(key: $0.key)) } }
            }
            if model.work?.count == JiraClient.workLimit {
                Text("최근에 바뀐 \(JiraClient.workLimit)개만 보여 줍니다.").scaledFont(12).foregroundStyle(.secondary)
            }
        }
        .overlay { WorkNote(model: model) }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.work != nil, let error = model.workError { NoteBar(text: error).padding(.bottom, 8) }
        }
        .task { await model.refreshWork() }
    }
}
