import JiraCore
import SwiftUI

/// Fills the place of what could not be read: what failed, what to do about it, and the buttons for that.
struct TroubleNote<Actions: View>: View {
    let title: String
    let advice: String
    /// All that is known, under the pointer.
    var reason: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Image(systemName: "exclamationmark.triangle").scaledFont(26).foregroundStyle(.secondary).padding(.bottom, 9).accessibilityHidden(true)
                Text(title).scaledFont(13, .semibold)
                Text(advice).scaledFont(12).foregroundStyle(.secondary).padding(.top, 4)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine).help(reason ?? "")
            Flow(spacing: 6) { actions }.padding(.top, 11)
        }
        .padding(16).frame(maxWidth: .infinity)
        .announces("\(title). \(advice)")
    }
}

/// A gray button as those of the details.
struct TroubleButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(name).scaledFont(12, .medium).padding(.horizontal, 10).padding(.vertical, 5) }.buttonStyle(ControlStyle())
    }
}

extension View {
    /// Says it to whoever doesn't see it turn up here.
    func announces(_ text: String) -> some View {
        onChange(of: text, initial: true) { if !text.isEmpty { AccessibilityNotification.Announcement(text).post() } }
    }
}
