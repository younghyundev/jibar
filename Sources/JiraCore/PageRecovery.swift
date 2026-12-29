import Foundation

/// Whether to load a page again after WebKit's process ended and left it empty. That also happens when the
/// system only wants the memory back, so what is long ago doesn't count.
public struct PageRecovery: Sendable {
    private static let window: TimeInterval = 60, limit = 2
    private var ends: [Date] = []

    public init() {}

    public mutating func triesAgain(at now: Date = .now) -> Bool {
        ends = ends.filter { now.timeIntervalSince($0) < Self.window } + [now]
        return ends.count <= Self.limit
    }
}
