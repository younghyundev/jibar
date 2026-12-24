import Foundation
import Testing
@testable import JiraCore

@Suite struct BannerTests {
    private func notice(_ type: String, _ category: String = "direct", _ message: String = "", comment: Bool = false, mentions: String? = nil) async throws -> Notice {
        let transport = FakeTransport()
        let mention = mentions.map { #"{\"type\":\"mention\",\"attrs\":{\"id\":\"\#($0)\",\"text\":\"@나\"}}"# } ?? ""
        let item = """
        {"headNotification":{"notificationId":"a","timestamp":"2026-12-24T06:53:41.041Z","readState":"unread","category":"\(category)","content":{"type":"\(type)","message":"\(message)",
         "url":"https://example.atlassian.net/browse/AB-1\(comment ? "?focusedCommentId=7" : "")","bodyItems":[{"document":{"format":"ADF","data":"{\\"type\\":\\"doc\\",\\"content\\":[{\\"type\\":\\"paragraph\\",\\"content\\":[\(mention)]}]}"}}]}}}
        """
        transport.on("JiraAppInbox", #"{"data":{"notifications":{"recent":{"nodes":[\#(item)]},"unread":{"nodes":[]}}}}"#)
        return try #require(try await client(transport).inbox(cloudID: "c").notices.first)
    }

    @Test func tellsTheKinds() async throws {
        #expect(try await notice("mentioned", comment: true).kind == .mention)
        #expect(try await notice("created", comment: true).kind == .comment)
        #expect(try await notice("updated", "watching", "스토리에서 댓글을 업데이트했습니다", comment: true).kind == .comment)
        #expect(try await notice("updated", "direct", "귀하에게 작업을 할당했습니다").kind == .assignment)
        #expect(try await notice("updated", "direct", "assigned a task to you").kind == .assignment)
        // Someone else's.
        #expect(try await notice("updated", "watching", "작업을 다시 할당했습니다").kind == .change)
        #expect(try await notice("updated", "direct", "작업을 업데이트했습니다").kind == .change)
        #expect(try await notice("reacted").kind == .reaction)
        #expect(try await notice("created", "direct", "기한이 오늘까지인 3개의 항목이 있습니다").kind == .other)
        #expect(try await notice("something new").kind == .other)
    }

    @Test func aNewCommentThatMentionsMeIsAMention() async throws {
        let new = try await notice("created", "watching", comment: true, mentions: "me")
        #expect(new.kind(for: "me") == .mention && new.kind(for: "you") == .comment)
        // Not known yet: it comes when either kind is wanted.
        #expect(BannerFilter(muted: [.mention]).wants(new, me: nil) && BannerFilter(muted: [.comment]).wants(new, me: nil))
        #expect(BannerFilter(mutesWatching: true).wants(new, me: nil) && !BannerFilter(muted: [.comment, .mention]).wants(new, me: nil))
        // A new issue isn't a comment.
        #expect(!BannerFilter(muted: [.other]).wants(try await notice("created", mentions: "you"), me: nil))
        #expect(try await notice("updated", comment: true, mentions: "me").kind(for: "me") == .comment)
        #expect(try await notice("created", comment: true).kind(for: nil) == .comment)
    }

    @Test func leavesOutWhatIsMuted() async throws {
        let comment = try await notice("created", "watching", comment: true), change = try await notice("updated"), mention = try await notice("created", "watching", comment: true, mentions: "me")
        #expect([comment, change, mention].allSatisfy { BannerFilter().wants($0, me: "me") })
        let muted = BannerFilter(muted: [.comment])
        #expect(!muted.wants(comment, me: "me") && muted.wants(change, me: "me") && muted.wants(mention, me: "me"))
        let direct = BannerFilter(mutesWatching: true)
        #expect(!direct.wants(comment, me: "me") && direct.wants(change, me: "me") && direct.wants(mention, me: "me"))
        #expect(!BannerFilter(muted: [.mention]).wants(mention, me: "me"))
    }

    @Test func aSearchResultAlwaysComes() {
        let found = Notice(id: "search:AB-1", source: .search, date: nil, isRead: true, message: "", actor: nil, title: "", excerpt: nil, url: nil, issue: nil)
        #expect(BannerFilter(muted: Set(NoticeKind.allCases), mutesWatching: true).wants(found, me: nil))
    }
}
