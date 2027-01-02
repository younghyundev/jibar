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
            TroubleNote(title: localized("작업을 불러오지 못했습니다"), advice: error.advice, reason: error.text) { TroubleButton(name: localized("다시 시도")) { Task { await model.refreshWorkAgain() } } }
        } else {
            ProgressView().controlSize(.small)
        }
    }
}
