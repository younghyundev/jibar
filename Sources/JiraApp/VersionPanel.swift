import AppKit
import JiraCore
import SwiftUI

/// How far a version is, in the details and at the head of its own panel.
struct VersionSummary: View {
    let version: FixVersion
    let work: VersionWork?
    let today: Date
    var isHead = false
    /// Beside others, or where nothing else says which one it is.
    var hasName = true
    @AppStorage(Zoom.key) private var zoom = 1.0

    private var total: Int { work?.issues?.count ?? 0 }
    private var done: Int { work?.count("done") ?? 0 }
    private var hasBar: Bool { work?.issues.map { !$0.isEmpty && work?.isCut != true } ?? (work?.error == nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if hasName { Text(version.name).scaledFont(isHead ? 16 : 12, isHead ? .semibold : .medium).lineLimit(isHead ? 3 : 1).truncationMode(.middle).fixedSize(horizontal: false, vertical: isHead) }
            // While it loads, as high as what comes.
            if hasBar { bar(of: work) }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if let progress { Text(progress).scaledFont(11).monospacedDigit().foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 4)
                if let time { Text(time.text).scaledFont(11, time.isLate ? .semibold : .regular).foregroundStyle(time.isLate ? AnyShapeStyle(Color.late) : AnyShapeStyle(.secondary)).fixedSize() }
                if !isHead { Image(systemName: "chevron.right").scaledFont(9, .semibold).foregroundStyle(.secondary).accessibilityHidden(true) }
            }
        }
        // Heard with its name, also where the name is only seen above it.
        .accessibilityElement(children: .ignore).accessibilityLabel([version.name, progress, time?.text].compactMap { $0 }.joined(separator: ", "))
    }

    private var progress: String? {
        if let work, work.issues != nil { return work.isCut ? localized("티켓 \(total)개 이상") : total == 0 ? localized("포함된 티켓이 없습니다") : localized("\(total)개 중 \(done)개 완료") }
        // The head does not scroll, and an error may be long: the panel tells it below.
        if let error = work?.error { return isHead ? nil : error }
        return localized("불러오는 중")
    }

    private var time: (text: String, isLate: Bool)? {
        if version.isReleased { return (localized("배포됨"), false) }
        return Deadline(start: nil, due: version.due, today: today).map { ($0.text, $0.daysLeft < 0) }
    }

    private func bar(of work: VersionWork?) -> some View {
        Capsule().fill(.quaternary).overlay(alignment: .leading) {
            GeometryReader { space in
                HStack(spacing: 0) {
                    ForEach(["done", "indeterminate"], id: \.self) { category in
                        StatusLabel.color(category).frame(width: total == 0 ? 0 : space.size.width * Double(work?.count(category) ?? 0) / Double(total))
                    }
                }
            }
        }
        .clipShape(.capsule).frame(height: 4 * zoom).accessibilityHidden(true)
    }
}

/// A version in the place of the details: what is in it, by status.
struct VersionPanel: View {
    let model: AppModel
    /// As it was when this was opened.
    let shown: FixVersion
    let issue: Issue
    let close: () -> Void
    /// Esc may have something else to close first.
    let escape: () -> Void
    @State private var whole: Set<StatusGroup.ID> = []
    @State private var today = Date.now
    @State private var isScrolled = false
    private static let limit = 8

    private var version: FixVersion { issue.details.releases.first { $0.id == shown.id } ?? shown }

    private var work: VersionWork? { model.work(in: version) }

    var body: some View {
        // The head stays; only what is in the version moves under it.
        VStack(spacing: 0) {
            VersionSummary(version: version, work: work, today: today, isHead: true).padding(.horizontal, 20).padding(.top, 42).padding(.bottom, 12)
                .overlay(alignment: .topTrailing) { IconButton(name: localized("수정 버전 닫기"), icon: "xmark", size: 12, action: close).padding(6) }
                .overlay(alignment: .bottom) { Divider().opacity(isScrolled ? 1 : 0) }
            content
        }
        .background { EscapeKey(yields: { model.isWritingTitle }, action: escape) }
        .onNewDay { today = .now }
        .accessibilityElement(children: .contain).accessibilityLabel(localized("수정 버전 \(version.name)"))
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let issues = work?.issues {
                    ForEach(StatusGroup.groups(issues)) { group in DetailCard { list(group).padding(5) } }
                    if work?.isCut == true { Text("최근에 바뀐 \(issues.count)개만 보여 줍니다.").scaledFont(11).foregroundStyle(.secondary).padding(.horizontal, 8) }
                } else if work?.error == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 8) }
                if let error = work?.error { Text(error).scaledFont(11).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8) }
                if work?.error != nil { Button("다시 시도") { model.retryVersion(version) }.controlSize(.small).padding(.horizontal, 8) }
                if let url = model.client?.site.versionURL(version.id, ofIssue: issue.key) {
                    Button { openInBrowser(url) } label: {
                        Label("웹에서 보기", systemImage: "arrow.up.forward.app").scaledFont(12).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 6)
                    }
                    .buttonStyle(PressStyle()).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 12)
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { isScrolled = $1 }
    }

    @ViewBuilder private func list(_ group: StatusGroup) -> some View {
        let isWhole = whole.contains(group.id) || group.issues.count <= Self.limit + 1
        HStack(spacing: 5) {
            StatusTag(name: group.status, category: group.category)
            Text("\(group.issues.count)").scaledFont(11).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6).padding(.top, 5).padding(.bottom, 3).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        ForEach(isWhole ? group.issues : Array(group.issues.prefix(Self.limit))) { line($0) }
        if !isWhole {
            Button { withAnimation(Motion.move(0.28)) { _ = whole.insert(group.id) } } label: {
                Text("\(group.issues.count - Self.limit)개 더 보기").scaledFont(12).foregroundStyle(.tint).padding(.horizontal, 6).padding(.vertical, 4)
            }
            .buttonStyle(PressStyle())
        }
    }

    private func line(_ hit: Hit) -> some View {
        let isOpen = hit.key == issue.key, assigned = work?.assignees[hit.key]
        // The picture itself is hidden from VoiceOver.
        let assignee = switch assigned { case .person(let name, _): localized("담당자 \(name)"); case .nobody: localized("담당자 없음"); case nil: "" }
        return CardButton { if isOpen { close() } else { model.openIssue(IssueLink(key: hit.key)) } } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.summary.isEmpty ? hit.key : hit.summary).scaledFont(12, isOpen ? .semibold : .regular).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(hit.key).scaledFont(11).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if case .person(let name, let avatar) = assigned { Avatar(name: name, url: avatar, size: 20).help(name) }
            }
            .accessibilityElement(children: .combine)
        }
        .accessibilityAddTraits(isOpen ? .isSelected : []).accessibilityValue(assignee)
        .help("\(hit.key) \(hit.summary)").contextMenu { if let url = model.client?.site.issueURL(hit.key) { LinkButtons(url: url) } }
    }
}
