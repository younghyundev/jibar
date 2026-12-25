import JiraCore
import SwiftUI

/// The issues below the open one, with how far they are.
struct ChildIssues: View {
    let model: AppModel
    /// Nil while they are looked for.
    let issues: [Hit]?
    /// Asked for apart, up to a limit.
    let isSearched: Bool

    var body: some View {
        if let issues {
            // More may be there; then nobody knows how many are done.
            let isCut = isSearched && issues.count >= JiraClient.childLimit
            if !issues.isEmpty {
                DetailCard {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            DetailName(localized("하위 항목"))
                            Spacer(minLength: 8)
                            if !isCut {
                                let done = issues.count { $0.statusCategory == "done" }
                                Text("\(done)/\(issues.count)").scaledFont(11).monospacedDigit().foregroundStyle(.secondary)
                                    .accessibilityLabel("하위 항목 \(done)개 완료, 전체 \(issues.count)개")
                            }
                        }
                        .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 2)
                        IssueRows(model: model, issues: issues, name: localized("하위 항목"))
                        if isCut { Text("먼저 만든 \(JiraClient.childLimit)개만 보여 줍니다.").scaledFont(11).foregroundStyle(.secondary).padding(6) }
                    }
                    .padding(4)
                }
            }
        } else {
            DetailCard {
                HStack { DetailName(localized("하위 항목")); Spacer(minLength: 8); ProgressView().controlSize(.small).accessibilityLabel("하위 항목을 불러오는 중") }.padding(10)
            }
        }
    }
}

/// The issues linked to the open one, under what links them.
struct LinkedIssues: View {
    let model: AppModel
    let groups: [LinkGroup]

    var body: some View {
        if !groups.isEmpty {
            DetailCard {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        DetailName(group.name).padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 2)
                        IssueRows(model: model, issues: group.issues, name: group.name)
                    }
                }
                .padding(4)
            }
        }
    }
}

/// Issues below each other; a click opens one. What is done comes last and steps back.
private struct IssueRows: View {
    let model: AppModel
    let issues: [Hit]
    /// What they are to the open issue, for VoiceOver.
    let name: String
    private static let limit = 5
    @State private var showsAll = false

    var body: some View {
        let sorted = issues.openFirst
        VStack(alignment: .leading, spacing: 0) {
            ForEach(showsAll ? sorted[...] : sorted.prefix(Self.limit)) { issue in
                CardButton { model.openIssue(IssueLink(key: issue.key)) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.summary.isEmpty ? issue.key : issue.summary).scaledFont(12).lineLimit(2).multilineTextAlignment(.leading)
                            .foregroundStyle(issue.statusCategory == "done" ? .secondary : .primary)
                        KeyLine(key: issue.key, issue: issue)
                    }
                }
                .help("\(issue.key) \(issue.summary)")
                .contextMenu { if let url = model.client?.site.issueURL(issue.key) { LinkButtons(url: url) } }
            }
            if !showsAll, sorted.count > Self.limit {
                CardButton { showsAll = true } label: { Text("\(sorted.count - Self.limit)개 더 보기").scaledFont(11).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(name)
    }
}
