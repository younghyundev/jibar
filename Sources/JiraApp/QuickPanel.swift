import AppKit
import JiraCore
import SwiftUI

/// The search over whatever app is in front, in the manner of Spotlight. That app stays active until an issue is chosen.
@MainActor
final class QuickPanel: NSPanel {
    private static let width: CGFloat = 680
    private let search: QuickSearch
    private let open: (IssueLink) -> Void
    private let logIn: () -> Void
    private var top: NSPoint = .zero

    init(model: AppModel, folder: @escaping () -> URL?, open: @escaping (IssueLink) -> Void, logIn: @escaping () -> Void) {
        search = QuickSearch(model, folder: folder); self.open = open; self.logIn = logIn
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .modalPanel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        isReleasedWhenClosed = false; hidesOnDeactivate = false; animationBehavior = .utilityWindow
        title = localized("이슈 찾기")
        contentView = NSHostingView(rootView: QuickSearchView(search: search, width: Self.width, choose: { [weak self] in self?.choose() }, command: { [weak self] in self?.handle($0) ?? false }, resized: { [weak self] in self?.resize(to: $0) }))
    }

    override var canBecomeKey: Bool { true }

    /// Also ends a return that still waits for its answer.
    override func close() { super.close(); search.clear() }

    func toggle() {
        if isVisible { return close() }
        // Marks the issue to start with, as things are now.
        search.clear()
        // On the screen being worked on, a little above its middle.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        top = NSPoint(x: area.midX - Self.width / 2, y: area.maxY - area.height * 0.22)
        resize(to: frame.height)
        makeKeyAndOrderFront(nil)
        Task { await search.lookAtWork() }
    }

    /// Grows downwards.
    private func resize(to height: CGFloat) {
        setFrame(NSRect(x: top.x, y: top.y - height, width: Self.width, height: height), display: true)
        invalidateShadow()
    }

    private func choose() {
        if search.needsLogin { logIn(); return close() }
        Task {
            guard let link = await search.chosen(), isVisible else { return }
            // First: once the panel is gone, this app has less of a claim to come forward.
            open(link)
            close()
        }
    }

    /// A click elsewhere ends it.
    override func resignKey() { super.resignKey(); close() }

    /// The arrows, return and esc belong to the list, though the field has the keyboard.
    private func handle(_ command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.moveDown(_:)): search.move(by: 1)
        case #selector(NSResponder.moveUp(_:)): search.move(by: -1)
        case #selector(NSResponder.insertNewline(_:)): choose()
        case #selector(NSResponder.cancelOperation(_:)): if search.text.isEmpty { close() } else { search.clear() }
        default: return false
        }
        return true
    }
}

/// AppKit's own field: it gets a key as a command only when the input method has no use for it, such as in its list of Hanja.
private struct QuickField: NSViewRepresentable {
    @Binding var text: String
    let command: (Selector) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = Field()
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: 24); field.placeholderString = localized("티켓 번호나 제목")
        field.usesSingleLineMode = true; field.cell?.isScrollable = true; field.cell?.wraps = false
        field.setAccessibilityLabel(localized("이슈 찾기"))
        field.delegate = context.coordinator
        context.coordinator.watch(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // Not while they are the same: setting it would end a syllable being composed.
        if (field.currentEditor()?.string ?? field.stringValue) != text { field.stringValue = text }
    }

    /// The first time, the panel has the keyboard before the field is in it.
    private final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window?.isKeyWindow == true { window?.makeFirstResponder(self) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QuickField
        private weak var field: NSTextField?

        init(_ parent: QuickField) { self.parent = parent }

        func watch(_ field: NSTextField) {
            self.field = field
            NotificationCenter.default.addObserver(self, selector: #selector(becameKey), name: NSWindow.didBecomeKeyNotification, object: nil)
        }

        @objc private func becameKey(_ notification: Notification) {
            if let field, let window = field.window, notification.object as? NSWindow === window { window.makeFirstResponder(field) }
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field { parent.text = field.currentEditor()?.string ?? field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool { parent.command(selector) }
    }
}

private struct QuickSearchView: View {
    @Bindable var search: QuickSearch
    let width: CGFloat
    let choose: () -> Void
    let command: (Selector) -> Bool
    let resized: (CGFloat) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 22, weight: .medium)).foregroundStyle(.secondary).accessibilityHidden(true)
                QuickField(text: $search.text, command: command)
                if search.isWaiting, !search.needsLogin { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 18).frame(height: 60)
            if let note {
                Divider()
                Text(note).font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(18)
            } else if !search.shown.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(search.shown.enumerated()), id: \.element.id) { index, hit in
                        let branch = search.isEmpty && index < search.branches.count ? search.branches[index].branch : nil
                        if search.isEmpty, index == 0 || index == search.current.count { header(index == search.current.count ? localized("최근 본 티켓") : branch == nil ? localized("진행 중인 내 작업") : localized("작업 중인 브랜치")) }
                        Button { search.choose(index); choose() } label: { QuickRow(hit: hit, branch: branch, isChosen: index == search.place) }.buttonStyle(.plain)
                    }
                }
                .padding(8).disabled(search.isWaiting).opacity(search.isWaiting ? 0.5 : 1)
            }
        }
        .frame(width: width).fixedSize()
        .background(Backdrop())
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resized($0) }
        .task(id: search.text) {
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            if !Task.isCancelled { await search.search() }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 4).accessibilityAddTraits(.isHeader)
    }

    private var note: String? {
        if search.isEmpty, !search.needsLogin { return nil }
        if search.needsLogin { return localized("로그인이 필요합니다. Return을 누르면 앱이 열립니다.") }
        if search.isWaiting { return nil }
        return search.error ?? (search.hits.isEmpty ? localized("찾은 이슈가 없습니다. 번호 전체나 제목에 있는 단어의 앞부분으로 찾습니다.") : nil)
    }
}

private struct QuickRow: View {
    let hit: Hit
    let branch: RepoBranch?
    let isChosen: Bool

    private var detail: String {
        if let branch { return "\(hit.key) · \(branch.folder)" }
        return hit.status.isEmpty ? hit.key : "\(hit.key) · \(hit.status)"
    }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                // The status of a recent one isn't known.
                if hit.status.isEmpty { Image(systemName: branch == nil ? "clock" : "arrow.triangle.branch").font(.system(size: 12)).opacity(0.7) } else { Circle().fill(StatusLabel.color(hit.statusCategory)).frame(width: 10, height: 10) }
            }
            .frame(width: 14).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.summary).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Text(detail).font(.system(size: 12)).monospacedDigit().opacity(0.7).lineLimit(1)
            }
            Spacer(minLength: 0)
            if isChosen { Image(systemName: "return").opacity(0.7).accessibilityHidden(true) }
        }
        .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 12).frame(height: 48)
        .background(isChosen ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect)
        .accessibilityElement(children: .combine).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The blur of what is behind the window; SwiftUI's materials only blur what is in it.
struct Backdrop: NSViewRepresentable {
    var radius: CGFloat = 14

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover; view.blendingMode = .behindWindow; view.state = .active
        let radius = radius, side = radius * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { NSBezierPath(roundedRect: $0, xRadius: radius, yRadius: radius).fill(); return true }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius); mask.resizingMode = .stretch
        view.maskImage = mask
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
