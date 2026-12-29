import Foundation

/// With a mouse, macOS keeps every scroll bar in sight unless told otherwise. Three of them side by side are more than the text between them.
enum ScrollBars {
    private static let key = "AppleShowScrollBars"

    /// For this app alone, and not against the choice "Always" in the system's settings. Before the first scroll bar is made.
    static func hideWhenIdle() {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: key) != "Always" else { return }
        defaults.setVolatileDomain(defaults.volatileDomain(forName: UserDefaults.argumentDomain).merging([key: "WhenScrolling"]) { given, _ in given }, forName: UserDefaults.argumentDomain)
    }
}
