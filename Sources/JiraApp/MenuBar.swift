import AppKit
import JiraCore
import SwiftUI

/// The dinosaur in the menu bar and the window under it. Not `MenuBarExtra`: on macOS 26 its window stays as tall as it once was, with the content afloat in the middle.
@MainActor
final class MenuBar: NSObject {
    private let session: Session
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var shown: (count: String?, mark: UnreadMark)?
    private lazy var window = MenuWindow(session: session) { [weak self] in self?.item.button?.highlight(false) }

    init(session: Session) {
        self.session = session
        super.init()
        item.button?.image = Dinosaur.menuImage
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        showCount()
        // The mark may have been changed in the settings.
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged), name: UserDefaults.didChangeNotification, object: nil)
    }

    /// Comes on the thread of the change.
    @objc private nonisolated func defaultsChanged() { Task { @MainActor in showMark() } }

    /// Now and after every change.
    private func showCount() {
        let count = withObservationTracking { session.model.unreadText } onChange: { [weak self] in
            Task { @MainActor in self?.showCount() }
        }
        showMark()
        item.button?.setAccessibilityLabel(count.map { localized("Jibar, 안 읽은 알림 \($0)개") } ?? "Jibar")
        NSApp.dockTile.badgeLabel = count
    }

    private func showMark() {
        let count = session.model.unreadText, mark = count == nil ? .none : UnreadMark.chosen
        guard shown?.count != count || shown?.mark != mark else { return }
        shown = (count, mark)
        switch mark {
        case .count: item.button?.title = count ?? ""
        case .dot: item.button?.attributedTitle = NSAttributedString(string: "●", attributes: [.foregroundColor: NSColor.systemRed, .font: NSFont.systemFont(ofSize: 8), .baselineOffset: 2])
        case .none: item.button?.title = ""
        }
    }

    @objc func toggle() {
        guard let button = item.button, let bar = button.window else { return }
        if window.isVisible { return window.close() }
        // The click that ended it, on the dinosaur itself.
        guard !window.hasJustClosed else { return }
        window.show(under: bar.convertToScreen(button.convert(button.bounds, to: nil)), on: bar.screen)
        // After the button has let go of the click.
        DispatchQueue.main.async { [self] in button.highlight(window.isVisible) }
    }
}

/// As tall as its content, always, and hung from the menu bar.
final class MenuWindow: NSPanel {
    private static let width: CGFloat = 360, gap: CGFloat = 5
    private let session: Session
    private let closed: () -> Void
    private var top = NSPoint.zero
    /// Down to the end of the screen.
    private var room: CGFloat = 0
    private var closing: Date?

    init(session: Session, closed: @escaping () -> Void) {
        self.session = session; self.closed = closed
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        isReleasedWhenClosed = false; hidesOnDeactivate = false; animationBehavior = .utilityWindow
        title = "Jibar"
    }

    override var canBecomeKey: Bool { true }
    var hasJustClosed: Bool { closing.map { Date.now.timeIntervalSince($0) < 0.2 } ?? false }

    func show(under button: NSRect, on screen: NSScreen?) {
        let area = (screen ?? NSScreen.screens.first { $0.frame.intersects(button) } ?? NSScreen.main)?.visibleFrame ?? button
        top = NSPoint(x: max(area.minX + Self.gap, min(button.minX, area.maxX - Self.width - Self.gap)), y: button.minY - Self.gap)
        room = top.y - area.minY - Self.gap
        // New each time: it looks at the work when it appears.
        let content = NSHostingView(rootView: MenuPanel(session: session, room: room, close: { [weak self] in self?.close() }, resized: { [weak self] in self?.resize(to: $0) }).frame(width: Self.width))
        let height = content.fittingSize.height
        content.sizingOptions = []
        contentView = content
        resize(to: height)
        makeKeyAndOrderFront(nil)
    }

    private func resize(to wanted: CGFloat) {
        let height = min(wanted, room)
        setFrame(NSRect(x: top.x, y: top.y - height, width: Self.width, height: height), display: true)
        invalidateShadow()
    }

    override func close() {
        guard isVisible else { return }
        closing = .now
        super.close()
        contentView = nil
        closed()
    }

    override func cancelOperation(_ sender: Any?) { close() }

    /// A click elsewhere ends it.
    override func resignKey() { super.resignKey(); close() }
}
