import AppKit
import SwiftUI

extension Color {
    /// What is late or went wrong, as `--late` in `IssuePage`. The system's red is too light for small text.
    static let late = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 253 / 255, green: 152 / 255, blue: 145 / 255, alpha: 1) : NSColor(srgbRed: 174 / 255, green: 46 / 255, blue: 36 / 255, alpha: 1)
    })
}
