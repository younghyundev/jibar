import Testing
@testable import JiraCore

@Suite struct ShortcutTests {
    @Test func whichWillDo() {
        func isFine(_ key: Int, _ held: Shortcut.Modifiers) -> Bool { Shortcut(keyCode: key, modifiers: held).problem == nil }
        #expect(Shortcut.standard.problem == nil)
        #expect(isFine(49, .option) && isFine(96, []) && isFine(38, [.option, .shift]))
        // Typed, or the same in every app.
        #expect(!isFine(38, []) && !isFine(38, .shift) && !isFine(8, .command) && !isFine(8, .control) && !isFine(49, .command) && !isFine(0, .option))
    }

    @Test func whatAppsShareWithShift() {
        func isFine(_ key: Int, _ held: Shortcut.Modifiers) -> Bool { Shortcut(keyCode: key, modifiers: held).problem == nil }
        #expect(!isFine(6, [.shift, .command]) && !isFine(123, [.shift, .option]) && !isFine(48, [.shift, .control]))
        #expect(!isFine(3, [.control, .command]) && !isFine(53, [.option, .command]) && isFine(3, [.control, .option, .command]))
        #expect(isFine(49, [.shift, .command]) && isFine(6, [.shift, .control]) && isFine(6, [.shift, .control, .command]) && isFine(123, [.control, .command]))
    }

    @Test func savedAndReadBack() {
        let one = Shortcut(keyCode: 49, modifiers: [.control, .shift])
        #expect(Shortcut(saved: one.saved) == one)
        for text in ["", "controlCommand", "38", "38-99", "500-9", "8-8", "-1-9", "38-9-1"] { #expect(Shortcut(saved: text) == nil) }
    }

    @Test func shownAsOnTheKeyboard() {
        #expect(Shortcut.standard.text(letter: "j") == "⌃⌘J")
        #expect(Shortcut(keyCode: 49, modifiers: [.command, .shift, .option, .control]).text(letter: " ") == "⌃⌥⇧⌘Space")
        #expect(Shortcut(keyCode: 96, modifiers: []).text(letter: nil) == "F5")
    }
}
