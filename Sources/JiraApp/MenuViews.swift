import JiraCore
import SwiftUI

struct MenuPanel: View {
    let session: Session
    /// How high it may be.
    let room: CGFloat
    let close: () -> Void
    /// Its height, and whether that is because rows came or went.
    let resized: (CGFloat, Bool) -> Void
    @State private var tab = AppModel.Tab.notices
    @State private var tabChange = Date.distantPast
    @State private var top: CGFloat?
    @State private var middle: CGFloat?
    @State private var bottom: CGFloat?
    /// Of the middle, what scrolls.
    @State private var list: CGFloat?
    @AppStorage(Zoom.key) private var zoom = 1.0
    /// The same choice as in the main window.
    @AppStorage(WorkGrouping.key) private var grouping = WorkGrouping.parent
    private var model: AppModel { session.model }
    /// Leaves room for what stands above and below the list, so that its buttons are always within reach.
    private var listLimit: CGFloat {
        var around = 220 * max(1, zoom)
        // What the list was before something else took its place says nothing.
        if let height, let list, height > list { around = height - list }
        return min(440, max(44, room - around))
    }

    /// How high the parts want to be. The window goes there, and what the middle has of it meanwhile is all that shows.
    private var height: CGFloat? { if let top, let middle, let bottom { top + middle + bottom } else { nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if model.phase != .needsLogin {
                    HStack(spacing: 4) {
                        MenuTabs(tab: $tab, unread: model.unreadText)
                        IconButton(name: localized("새로고침"), icon: "arrow.clockwise", size: 13, action: session.refreshList)
                    }
                    .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 8)
                    UpdateNote(session: session)
                }
            }
            .fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { top = $0 }
            VStack(alignment: .leading, spacing: 0) {
                if model.phase == .needsLogin { Text("로그인이 필요합니다").padding(16) } else {
                    switch tab {
                    case .notices: notices
                    case .work: work
                    }
                }
            }
            .arrives(at: tab == .notices ? 0 : 1)
            .fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { middle = $0 }
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 2) {
                    OpenButton(action: show)
                    Spacer()
                    IconButton(name: localized("설정"), icon: "gearshape", size: 13) { session.showSettings(); close() }
                    MoreMenu(session: session)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
            }
            .fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottom = $0 }
        }
        .onChange(of: height, initial: true) {
            guard let height else { return }
            // Rows go before the gap closes; what another tab shows is there at once.
            resized(height, Date.now.timeIntervalSince(tabChange) > 0.1)
        }
        .onChange(of: tab) { tabChange = .now }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.isOverBackdrop, true)
        .background(Backdrop(radius: 12))
        .task { await model.refreshIfOld() }
    }

    @ViewBuilder private var notices: some View {
        let unread = model.notices.filter { !$0.isRead }
        VStack(alignment: .leading, spacing: 0) { notices(unread) }.animation(Motion.rows, value: unread.isEmpty)
    }

    @ViewBuilder private func notices(_ unread: [Notice]) -> some View {
        if unread.isEmpty {
            // Only once all is known to be read.
            if model.hasLooked, !model.isMarkingAll, model.listError == nil, !model.usesFallback, !model.hasMoreUnread {
                AllRead(underWay: model.underWay) { tab = .work }.task { if model.work == nil { await model.refreshWork() } }.transition(Motion.row)
            } else if !model.hasLooked, let error = model.listError {
                TroubleNote(title: localized("알림을 불러오지 못했습니다"), advice: error.advice, reason: error.text) { TroubleButton(name: localized("다시 시도")) { Task { await model.refreshAgain() } } }
            } else {
                Text(model.isMarkingAll ? localized("읽음으로 바꾸는 중…") : model.listError?.text ?? (!model.hasLooked ? localized("알림을 불러오는 중…") : model.usesFallback ? localized("알림함을 읽지 못해 안 읽은 알림을 알 수 없습니다") : localized("안 읽은 알림을 더 불러오는 중…")))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(16).announces(model.isMarkingAll ? "" : model.listError?.text ?? "")
            }
        } else {
            if let error = model.listError { NoteBar(text: error.text, isOnGlass: true) }
            let groups = NoticeGroup.groups(unread)
            let lines = groups.map { min($0.notices.count, NoticeCard.lineLimit) }.reduce(0, +)
            MenuList(guess: CGFloat(lines * 28 + groups.count * 58) * zoom, limit: listLimit, shown: $list) {
                ForEach(groups) { group in
                    NoticeCard(model: model, group: group) {
                        model.tab = .notices; model.select(group); show()
                    } open: { notice in model.tab = .notices; model.select(notice.id); show() }.transition(Motion.row)
                }
            }
            .animation(Motion.rows, value: unread.map(\.id)).transition(Motion.row)
            .task(id: model.lastLook) {
                // What is old may be about to change. Then this starts again with what is new.
                let look = model.lastLook
                await model.refreshIfOld()
                if look == model.lastLook, !Task.isCancelled { await model.lookUpIssues(groups) }
            }
            MarkAllBar(model: model, isCentered: true).padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 10).transition(Motion.row)
        }
    }

    @ViewBuilder private var work: some View {
        VStack(spacing: 0) {
            if model.work != nil, let error = model.workError { NoteBar(text: error.text, isOnGlass: true) }
            if let work = model.work, !work.isEmpty {
                WorkBar(count: work.count, grouping: $grouping)
                MenuList(guess: workHeight, limit: listLimit, shown: $list) {
                    switch grouping {
                    case .parent: ForEach(model.workFamilies) { family in FamilyCard(model: model, family: family, open: openWork) }
                    case .status: ForEach(model.workGroups) { group in WorkCard(model: model, group: group) { hit in openWork(hit.key) } }
                    }
                }
            } else {
                WorkNote(model: model).frame(maxWidth: .infinity, minHeight: 64)
            }
        }
        .task { await model.refreshWork() }
    }

    /// About how high the list is.
    private var workHeight: CGFloat {
        let lines = (model.work?.count ?? 0) * 26
        let families = model.workFamilies, heads = grouping == .parent ? families.count * 56 + families.map(\.groups.count).reduce(0, +) * 27 : model.workGroups.count * 39
        return CGFloat(lines + heads) * zoom
    }

    private func openWork(_ key: String) { model.tab = .work; model.openIssue(IssueLink(key: key)); show() }

    private func show() {
        // In this order: once the menu's window is gone, this app has less of a claim to come forward.
        session.showWindow()
        close()
    }
}

/// Nothing is left to read. What is under way comes next.
private struct AllRead: View {
    let underWay: Int?
    let showWork: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Dinosaur.picture(width: 56)
            Text("모두 확인했습니다").scaledFont(13, .semibold).padding(.top, 12)
            if let underWay, underWay > 0 {
                Button(action: showWork) {
                    HStack(spacing: 4) { Text("작업 중인 티켓 \(underWay)개 보기"); Image(systemName: "chevron.right").scaledFont(9, .semibold).accessibilityHidden(true) }
                        .scaledFont(12).foregroundStyle(.tint).padding(.horizontal, 8).padding(.vertical, 5).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity).padding(.top, 20).padding(.bottom, 16)
    }
}

/// As high as its rows, up to a limit.
private struct MenuList<Content: View>: View {
    /// Until they are drawn.
    let guess: CGFloat
    let limit: CGFloat
    @Binding var shown: CGFloat?
    @ViewBuilder let content: Content
    @State private var height: CGFloat?

    var body: some View {
        ScrollView {
            // Not lazy: what is guessed for rows not drawn depends on the height, which would never settle.
            VStack(alignment: .leading, spacing: 8) { content }.padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 8).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                // The first is no change: until then it was a guess.
                withAnimation(height == nil ? nil : Motion.rows) { height = new }
            }
        }
        .frame(height: min(height ?? guess, limit)).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shown = $0 }
        // Else it would show up while the rows are still on their way.
        .scrollIndicators((height ?? guess) > limit ? .automatic : .never).scrollClipDisabled((height ?? guess) <= limit)
    }
}

/// Asks once more in its own place: a dialog would close the menu bar's window.
struct MarkAllBar: View {
    let model: AppModel
    var isCentered = false
    @State private var isAsking = false

    var body: some View {
        HStack(spacing: 8) {
            if model.isMarkingAll {
                ProgressView().controlSize(.small)
                Text("읽음으로 바꾸는 중…").foregroundStyle(.secondary)
            } else if isAsking, model.canMarkAll {
                Text("\(model.unreadText ?? "")개를 모두 읽음으로 바꿀까요?").fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("취소") { isAsking = false }
                Button("바꾸기") { isAsking = false; Task { await model.markAllRead() } }.buttonStyle(.borderedProminent)
            } else if model.canMarkAll {
                if !isCentered { Text("안 읽은 알림 \(model.unreadText ?? "")").foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                Button("모두 읽음", systemImage: "checkmark.circle") { isAsking = true }.buttonStyle(.plain).foregroundStyle(.secondary)
                if isCentered { Spacer(minLength: 0) }
            }
        }
        .scaledFont(12)
    }
}

struct IconButton: View {
    let name: String
    let icon: String
    var size: CGFloat = 15
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label(name, systemImage: icon).labelStyle(.iconOnly).font(.system(size: size)).frame(width: 32, height: 28) }
            .buttonStyle(PressStyle()).help(name)
    }
}

private struct OpenButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label("Jibar 열기", systemImage: "macwindow").font(.system(size: 12, weight: .medium)).padding(.horizontal, 8).frame(height: 28) }
            .buttonStyle(PressStyle(scale: 0.97))
    }
}

private struct MoreMenu: View {
    let session: Session

    var body: some View {
        Menu {
            if session.updater.version != nil { Button("업데이트 확인…", action: session.checkForUpdate) }
            Button("Jibar 종료") { NSApp.terminate(nil) }
        } label: {
            Label("더 보기", systemImage: "ellipsis").labelStyle(.iconOnly).font(.system(size: 13)).frame(width: 32, height: 28).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("더 보기")
    }
}
