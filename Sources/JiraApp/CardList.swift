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
                VStack(alignment: .leading, spacing: 8) { content }.environment(\.isOverBackdrop, true).padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 10)
                    // What lies over an empty list has the whole width too.
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                NoticeCard(model: model, group: group, isOpen: group.id == current?.id, marksUnread: true) { model.select(group) } open: { model.select($0.id) }.id(group.id).transition(Motion.row)
            }
        }
        .animation(Motion.rows, value: model.notices.map(\.id))
        .task(id: model.lastLook) { await model.lookUpIssues(groups) }
        .overlay {
            if !model.hasLooked, let error = model.listError {
                TroubleNote(title: localized("알림을 불러오지 못했습니다"), advice: error.advice, reason: error.text) { TroubleButton(name: localized("다시 시도")) { Task { await model.refreshAgain() } } }
            } else if model.notices.isEmpty, model.listError == nil { Text(model.hasLooked ? "알림이 없습니다" : "알림을 불러오는 중…").foregroundStyle(.secondary) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.hasLooked || model.listError == nil, let text = model.listError?.text ?? (model.usesFallback ? localized("알림함을 읽지 못해 최근에 바뀐 내 티켓을 보여 줍니다. 일부 알림은 빠질 수 있습니다.") : nil) {
                NoteBar(text: text, isNews: model.listError != nil, isOnGlass: true).padding(.bottom, 8)
            }
        }
    }

    private func isOpen(_ group: NoticeGroup) -> Bool {
        group.key.map { $0 == model.open?.link.key } ?? (group.id == model.selectedID)
    }
}

/// My issues that aren't done, under their parents or under the status each has.
struct WorkList: View {
    let model: AppModel
    @AppStorage(WorkGrouping.key) private var grouping = WorkGrouping.parent

    var body: some View {
        let current = model.open?.link.key
        CardList(entries: entries, current: current, go: open) {
            switch grouping {
            case .parent:
                ForEach(model.workFamilies) { family in FamilyCard(model: model, family: family, openKey: current, open: open) }
            case .status:
                ForEach(model.workGroups) { group in WorkCard(model: model, group: group, openKey: current) { open($0.key) } }
            }
            if model.work?.count == JiraClient.workLimit {
                Text("최근에 바뀐 \(JiraClient.workLimit)개만 보여 줍니다.").scaledFont(12).foregroundStyle(.secondary)
            }
        }
        .overlay { WorkNote(model: model) }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if model.work != nil, let error = model.workError { NoteBar(text: error.text, isOnGlass: true).padding(.bottom, 8) }
                if let work = model.work, !work.isEmpty { WorkBar(count: work.count, grouping: $grouping) }
            }
        }
        .task { await model.refreshWork() }
    }

    /// From top to bottom.
    private var entries: [String] {
        switch grouping {
        case .parent: model.workFamilies.flatMap { [$0.parent?.key].compactMap(\.self) + $0.issues.map(\.key) }
        case .status: model.workGroups.flatMap(\.issues).map(\.key)
        }
    }

    private func open(_ key: String) { if key != model.open?.link.key { model.openIssue(IssueLink(key: key)) } }
}

enum WorkGrouping: String, CaseIterable {
    case parent, status
    static let key = "workGrouping"

    var name: LocalizedStringKey { switch self { case .parent: "상위 항목별"; case .status: "상태별" } }
}

/// How many there are and what they are put together by, in the window and under the menu bar.
struct WorkBar: View {
    let count: Int
    @Binding var grouping: WorkGrouping

    var body: some View {
        HStack(spacing: 4) {
            Text("작업 \(count)개").foregroundStyle(.secondary)
            Spacer()
            Menu {
                Picker("묶기", selection: $grouping) { ForEach(WorkGrouping.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    Text(grouping.name).fontWeight(.medium)
                    Image(systemName: "chevron.up.chevron.down").scaledFont(9).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .padding(.horizontal, 6).padding(.vertical, 3).contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("묶는 기준 바꾸기")
        }
        .scaledFont(11).padding(.leading, 16).padding(.trailing, 10).padding(.bottom, 4)
    }
}
