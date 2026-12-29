import Foundation
import Testing
@testable import JiraCore

@Suite struct PageRecoveryTests {
    @Test func triesAgainTwice() {
        var recovery = PageRecovery(), now = Date.now
        let tries = (0..<5).map { _ in now += 5; return recovery.triesAgain(at: now) }
        #expect(tries == [true, true, false, false, false])
    }

    @Test func whatIsLongAgoDoesNotCount() {
        var recovery = PageRecovery(), now = Date.now
        let tries = (0..<8).map { _ in now += 40; return recovery.triesAgain(at: now) }
        #expect(!tries.contains(false))
    }
}
