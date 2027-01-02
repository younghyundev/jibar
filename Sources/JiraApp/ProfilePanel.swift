import AppKit
import JiraCore
import SwiftUI
import WebKit

/// A person in the place of the details: what they did in this issue, and what else they have to do.
struct ProfilePanel: View {
    let model: AppModel
    let profile: Profile
    let issue: Issue
    let comments: CommentPage?
    let read: (String) -> Void
    let close: () -> Void
    /// Esc may have something else to close first.
    let escape: () -> Void
    @State private var showsAllComments = false
    @State private var showsWork = false
    @State private var showsAllWork = false
    @State private var isScrolled = false
    private static let commentLimit = 3, workLimit = 8

    var body: some View {
        // The way out stays; the rest moves under it.
        VStack(spacing: 0) {
            IconButton(name: localized("프로필 닫기"), icon: "xmark", size: 12, action: close).padding(6).frame(maxWidth: .infinity, alignment: .trailing)
                .overlay(alignment: .bottom) { Divider().opacity(isScrolled ? 1 : 0) }
            content
        }
        .background { EscapeKey(yields: { model.isWritingTitle }, action: escape) }
        .accessibilityElement(children: .contain).accessibilityLabel(profile.person.name.isEmpty ? localized("프로필") : localized("\(profile.person.name) 프로필"))
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                head
                DetailCard { here.padding(12) }
                DetailCard { others }
                if let url = model.client?.site.profileURL(profile.person.id) {
                    Button { openInBrowser(url) } label: {
                        Label("웹에서 프로필 보기", systemImage: "arrow.up.forward.app").scaledFont(12).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 6)
                    }
                    .buttonStyle(PressStyle()).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 12)
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { isScrolled = $1 }
    }

    private var head: some View {
        VStack(spacing: 8) {
            Avatar(name: profile.person.name, url: profile.person.avatar.map(AvatarURL.large), small: profile.person.avatar, size: 72)
            Text(profile.person.name.isEmpty ? localized("알 수 없는 사용자") : profile.person.name).redacted(reason: profile.isNaming ? .placeholder : []).scaledFont(16, .semibold).multilineTextAlignment(.center).textSelection(.enabled).accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity).padding(.bottom, 4)
    }

    // MARK: In this issue

    @ViewBuilder private var here: some View {
        let own = (comments?.comments ?? []).filter { $0.authorID == profile.person.id }.reversed() as [Comment]
        let count = own.isEmpty ? nil : comments?.olderCount == 0 ? localized("댓글 \(own.count)개") : localized("최근 댓글 \(own.count)개")
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("이 티켓에서").scaledFont(13, .semibold).fixedSize()
                Spacer(minLength: 0)
                Text((issue.roles(of: profile.person.id) + [count].compactMap(\.self)).joined(separator: ", ")).scaledFont(12).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            if own.isEmpty, let comments { Text(comments.olderCount == 0 ? localized("남긴 댓글이 없습니다") : localized("최근 댓글에는 남긴 글이 없습니다")).scaledFont(12).foregroundStyle(.secondary) }
            ForEach(showsAllComments ? own : Array(own.prefix(Self.commentLimit))) { comment in quote(comment).transition(Motion.row) }
            if !showsAllComments, own.count > Self.commentLimit { more(own.count - Self.commentLimit) { showsAllComments = true }.padding(.leading, 3) }
        }
    }

    private func quote(_ comment: Comment) -> some View {
        Button { read(comment.id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(comment.excerpt ?? localized("글이 없는 댓글")).scaledFont(12).lineLimit(2).foregroundStyle(comment.excerpt == nil ? .secondary : .primary)
                if let date = comment.created { Text(recentTime(date)).scaledFont(11).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).padding(.vertical, 6)
        }
        .buttonStyle(ControlStyle(radius: 7, rest: 0.05)).help("이 댓글로 가기")
    }

    private func more(_ count: Int, show: @escaping () -> Void) -> some View {
        Button { withAnimation(Motion.move(0.28), show) } label: { Text("\(count)개 더 보기").scaledFont(12).foregroundStyle(.tint).padding(.horizontal, 6).padding(.vertical, 4) }.buttonStyle(PressStyle())
    }

    // MARK: Other issues

    @ViewBuilder private var others: some View {
        let work = profile.others(than: issue.key)
        if !work.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                CardButton { withAnimation(Motion.move(0.28)) { showsWork.toggle() } } label: { summary(work) }
                    .accessibilityValue(showsWork ? localized("펼침") : localized("접힘"))
                // These are from before.
                if let error = profile.error { HStack(spacing: 8) { Text(error).scaledFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 0); again }.padding(6) }
                if showsWork {
                    Divider().padding(.horizontal, 6)
                    ForEach(showsAllWork ? work : Array(work.prefix(Self.workLimit))) { line($0) }
                    if !showsAllWork, work.count > Self.workLimit { more(work.count - Self.workLimit) { showsAllWork = true } }
                    if profile.work?.count == JiraClient.workLimit {
                        Text("최근에 바뀐 \(JiraClient.workLimit)개만 보여 줍니다.").scaledFont(11).foregroundStyle(.secondary).padding(6)
                    }
                }
            }
            .padding(5).clipped()
        } else {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("다른 티켓").scaledFont(13, .semibold)
                    if let text = profile.error ?? (profile.work == nil ? nil : localized("진행 중인 다른 티켓이 없습니다")) { Text(text).scaledFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
                if profile.error != nil { again } else if profile.work == nil { ProgressView().controlSize(.small) }
            }
            .padding(12)
        }
    }

    private var again: some View { Button("다시 시도") { model.showProfile(of: profile.person.id) }.controlSize(.small) }

    private func summary(_ work: [Hit]) -> some View {
        let late = work.count { Deadline(start: nil, due: $0.due).map { $0.daysLeft < 0 } ?? false }
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("다른 티켓").scaledFont(13, .semibold)
                Text("\(work.count)").scaledFont(12).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").scaledFont(10, .semibold).foregroundStyle(.secondary).rotationEffect(.degrees(showsWork ? 180 : 0)).accessibilityHidden(true)
            }
            if !showsWork {
                Flow(spacing: 8) {
                    ForEach(StatusGroup.groups(work)) { group in
                        HStack(spacing: 4) { StatusTag(name: group.status, category: group.category); Text("\(group.issues.count)").scaledFont(11).monospacedDigit().foregroundStyle(.secondary) }
                    }
                    if late > 0 { Text("기한 초과 \(late)").scaledFont(11, .semibold).foregroundStyle(Color.late).padding(.vertical, 1.5) }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func line(_ hit: Hit) -> some View {
        CardButton { model.openIssue(IssueLink(key: hit.key)) } label: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.summary.isEmpty ? hit.key : hit.summary).scaledFont(12).lineLimit(1)
                    Text(hit.key).scaledFont(11).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    StatusTag(name: hit.status, category: hit.statusCategory)
                    if let deadline = Deadline(start: nil, due: hit.due) {
                        Text(deadline.text).scaledFont(11, deadline.daysLeft < 0 ? .semibold : .regular).foregroundStyle(deadline.daysLeft < 0 ? AnyShapeStyle(Color.late) : AnyShapeStyle(.secondary))
                    }
                }
                .fixedSize()
            }
        }
        .help("\(hit.key) \(hit.summary)").contextMenu { if let url = model.client?.site.issueURL(hit.key) { LinkButtons(url: url) } }
    }
}

/// Esc in this window, but not while something is written: there it has a meaning of its own.
struct EscapeKey: NSViewRepresentable {
    /// Something is written on the page, which looks like no text field from here.
    let yields: () -> Bool
    let action: () -> Void

    func makeNSView(context: Context) -> Listener { Listener() }
    func updateNSView(_ view: Listener, context: Context) { view.action = action; view.yields = yields }
    static func dismantleNSView(_ view: Listener, coordinator: ()) { view.stop() }

    final class Listener: NSView {
        var action: () -> Void = {}
        var yields: () -> Bool = { false }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]), let window, event.window === window, window.attachedSheet == nil, !(window.firstResponder is NSText), !(window.firstResponder is WKWebView && yields()) else { return event }
                action()
                return nil
            }
        }

        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
    }
}
