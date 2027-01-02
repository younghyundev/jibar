import JiraCore
import SwiftUI

/// What was written in banners and couldn't be sent.
struct UnsentReplies: View {
    let model: AppModel
    let key: String
    /// Whether the comment field can take one; nil where there is no field.
    let isFree: Bool?
    /// One went into the field.
    var resumed: () -> Void = {}
    private static let limit = 2

    var body: some View {
        let answers = model.unsentReplies(key)
        ForEach(answers.prefix(Self.limit)) { row($0) }
        if answers.count > Self.limit { Text("보내지 못한 답글이 \(answers.count - Self.limit)개 더 있습니다.").scaledFont(12).foregroundStyle(.secondary) }
    }

    private func row(_ answer: Unsent) -> some View {
        let canResume = isFree == true && model.canResume(key)
        return VStack(alignment: .leading, spacing: 6) {
            Label(answer.isUnconfirmed ? "올라갔는지 확인하지 못한 답글" : "알림에서 보내지 못한 답글", systemImage: "exclamationmark.triangle").foregroundStyle(Color.late).scaledFont(12)
            if let reply = answer.reply {
                HStack(spacing: 4) { Avatar(name: reply.author, url: reply.avatar); Text("\(reply.author)에게 답글") }.scaledFont(12).foregroundStyle(.secondary)
            }
            Text(answer.text).scaledFont(13).lineLimit(3).help(answer.text)
            if let error = answer.error { Text(error).scaledFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                if isFree != nil { Button("이어서 쓰기") { model.resume(answer, in: key); resumed() }.disabled(!canResume) }
                Button("복사") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(answer.text, forType: .string) }
                Button("지우기", role: .destructive) { model.drop(answer, in: key) }
                if isFree != nil, !canResume { Text("쓰던 글을 먼저 보내거나 지우세요.").scaledFont(12).foregroundStyle(.secondary) }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8)).accessibilityElement(children: .contain)
    }
}
