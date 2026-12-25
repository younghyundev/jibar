import JiraCore
import SwiftUI

/// Where the repositories are whose branches name the issues being worked on.
struct FolderRow: View {
    let session: Session
    /// The working copies in the folder. Nil while they are counted.
    @State private var count: Int?
    @State private var isPicking = false

    var body: some View {
        LabeledContent("브랜치를 읽을 폴더") {
            HStack(spacing: 8) {
                if let folder = session.repoFolder { Text((folder.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle) }
                Button(session.repoFolder == nil ? "고르기…" : "바꾸기…") { isPicking = true }
                if session.repoFolder != nil {
                    Button("폴더 지우기", systemImage: "xmark.circle.fill") { session.repoFolder = nil }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("폴더 지우기")
                }
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { if case .success(let folder) = $0 { session.repoFolder = folder } }
        .task(id: session.repoFolder) {
            count = nil
            guard let folder = session.repoFolder else { return }
            let found = await Task.detached { RepoBranch.scan(folder).count }.value
            if !Task.isCancelled { count = found }
        }
        Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var note: String {
        guard session.repoFolder != nil else { return localized("Git 레포가 모인 폴더를 고르면, 최근에 쓴 브랜치의 티켓이 서치바 맨 위에 나옵니다. 고르지 않으면 진행 중인 내 작업이 나옵니다.") }
        guard let count else { return localized("브랜치를 찾는 중…") }
        return count == 0 ? localized("브랜치를 찾지 못했습니다. 레포는 이 폴더에서 세 단계 아래까지 찾습니다.") : localized("브랜치 \(count)개를 찾았습니다. 최근 30일 안에 쓴 것 가운데 이름이나 커밋 메시지에 티켓 번호가 있는 3개까지 보여 줍니다.")
    }
}
