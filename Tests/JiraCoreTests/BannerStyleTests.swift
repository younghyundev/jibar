import Testing
@testable import JiraCore

@Suite struct BannerStyleTests {
    private let notice = BannerStyle.sample(actor: "홍길동", message: "님이 댓글을 남겼습니다", title: "AB-1 제목", excerpt: "비밀 내용")

    @Test func fullTellsEverything() {
        #expect(BannerStyle.full.text(for: notice) == .init(title: "홍길동 님이 댓글을 남겼습니다", subtitle: "AB-1 제목", body: "비밀 내용"))
    }

    @Test func shortLeavesOutWhatWasWritten() {
        #expect(BannerStyle.short.text(for: notice) == .init(title: "홍길동 님이 댓글을 남겼습니다", subtitle: "AB-1 제목", body: ""))
    }

    @Test func hiddenGivesNothingAway() {
        #expect(BannerStyle.hidden.text(for: notice) == .init(title: "Jibar", subtitle: "", body: "새 알림이 있습니다"))
    }
}
