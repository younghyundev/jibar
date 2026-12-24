import JiraCore
import SwiftUI

/// Notifications or my issues, in the window's sidebar and in the menu bar.
struct TabPicker: View {
    @Binding var tab: AppModel.Tab
    let unread: String?

    var body: some View {
        Picker("보기", selection: $tab) {
            Text(unread.map { "알림 \($0)" } ?? "알림").tag(AppModel.Tab.notices)
            Text("내 작업").tag(AppModel.Tab.work)
        }
        .pickerStyle(.segmented).labelsHidden()
    }
}

/// My issues that aren't done, under the status each has.
struct WorkList: View {
    let model: AppModel

    var body: some View {
        List(selection: Binding(get: { model.open?.link.key }, set: { key in
            if let key, key != model.open?.link.key { model.openIssue(IssueLink(key: key)) }
        })) {
            ForEach(model.workGroups) { group in
                Section {
                    ForEach(group.issues) { hit in
                        HitRow(hit: hit, showsStatus: false).tag(hit.key).contextMenu {
                            if let url = model.client?.site.issueURL(hit.key) { Button("브라우저에서 열기") { openInBrowser(url) } }
                        }
                    }
                } header: { WorkHeader(group: group) }
            }
            if model.work?.count == JiraClient.workLimit {
                Text("최근에 바뀐 \(JiraClient.workLimit)개만 보여 줍니다.").scaledFont(12).foregroundStyle(.secondary)
            }
        }
        .overlay { WorkNote(model: model) }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.work != nil, let error = model.workError { NoteBar(text: error) }
        }
        .task { await model.refreshWork() }
    }
}

struct WorkHeader: View {
    let group: StatusGroup

    var body: some View {
        HStack(spacing: 8) {
            StatusLabel(name: group.status, category: group.category)
            Text("\(group.issues.count)").foregroundStyle(.secondary).monospacedDigit()
        }
        .scaledFont(12).padding(.vertical, 4).accessibilityElement(children: .combine)
    }
}

/// Stands in for the list while there is none.
struct WorkNote: View {
    let model: AppModel

    var body: some View {
        if let work = model.work {
            if work.isEmpty { Text("맡은 작업이 없습니다").foregroundStyle(.secondary) }
        } else if let error = model.workError {
            Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(16)
        } else {
            ProgressView().controlSize(.small)
        }
    }
}
