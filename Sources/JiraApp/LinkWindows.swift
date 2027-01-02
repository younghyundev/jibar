import AppKit
import JiraCore
import SwiftUI

/// The icon of a relation, as the page has it.
@MainActor enum LinkMark {
    static func symbol(_ sign: LinkSign) -> String {
        switch sign {
        case .related: "link"
        case .blockedBy: "nosign"
        case .blocks: "clock"
        case .duplicate: "equal"
        case .copy: "square.on.square"
        case .other: "arrow.right"
        }
    }

    static func color(_ sign: LinkSign) -> NSColor {
        let (light, dark) = switch sign {
        case .related: (0x5e4db2, 0xb8acf6)
        case .blockedBy: (0xae2e24, 0xfd9891)
        case .blocks: (0x964200, 0xfec195)
        case .duplicate: (0x943d73, 0xf797d2)
        case .copy: (0x1f6278, 0x9dd9ee)
        case .other: (0x44464c, 0xced0d6)
        }
        return NSColor(name: nil) {
            let hex = $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
    }
}

/// Links the open issue to another: the relation stands in the field, and the issue chosen below it is linked at once.
struct LinkAdder: View {
    @State private var finder: LinkFinder
    private let close: () -> Void
    @AppStorage(Zoom.key) private var zoom = 1.0

    init(model: AppModel, key: String, close: @escaping () -> Void) {
        _finder = State(initialValue: LinkFinder(model, key: key)); self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                RelationMenu(relations: finder.relations, chosen: finder.relation) { finder.relation = $0 }
                QuickField(text: $finder.text, size: 14 * zoom, label: localized("연결할 티켓"), command: command)
                if finder.isWaiting || finder.isLinking || finder.relations.isEmpty && finder.relationError == nil { ProgressView().controlSize(.small) }
            }
            .padding(.leading, 10).padding(.trailing, 14).frame(height: 42 * max(1, zoom))
            Divider()
            if let error = finder.relationError ?? finder.error {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error).fixedSize(horizontal: false, vertical: true)
                    if finder.relationError != nil { Button("다시 시도") { Task { await finder.loadRelations() } } }
                }
                .scaledFont(12).padding(.horizontal, 14).padding(.vertical, 10)
            }
            if finder.shown.isEmpty {
                if finder.error == nil { Text(note).scaledFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.vertical, 12) }
            } else { rows }
        }
        .frame(width: 400 * max(1, zoom))
        .task { await finder.start() }
        .task(id: finder.text) {
            if !finder.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            if !Task.isCancelled { await finder.search() }
        }
        .onDisappear { finder.isSeen = false }
    }

    private var note: String {
        finder.isWaiting ? localized("찾는 중") : finder.isEmpty ? localized("연결할 티켓을 찾아 고르세요.") : localized("찾은 티켓이 없습니다. 번호 전체나 제목에 있는 단어의 앞부분으로 찾습니다.")
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            if finder.isEmpty { Text("최근 본 티켓").scaledFont(11, .semibold).foregroundStyle(.secondary).padding(.horizontal, 9).padding(.vertical, 3).accessibilityAddTraits(.isHeader) }
            ForEach(Array(finder.shown.enumerated()), id: \.element.id) { index, hit in
                let isLinked = finder.isLinked(hit)
                Button { finder.point(at: index); link() } label: { LinkRow(hit: hit, isLinked: isLinked, isMarked: index == finder.place) }
                    .buttonStyle(.plain).disabled(isLinked).onHover { if $0 { finder.point(at: index) } }
                    .accessibilityAddTraits(index == finder.place ? .isSelected : [])
            }
        }
        .padding(6).disabled(finder.isWaiting || finder.isLinking || finder.relation == nil).opacity(finder.isWaiting || finder.isLinking ? 0.5 : 1)
    }

    private func link() { Task { if await finder.link() { close() } } }

    /// The arrows, return and esc belong to the list, though the field has the keyboard.
    private func command(_ command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.moveDown(_:)): finder.move(by: 1)
        case #selector(NSResponder.moveUp(_:)): finder.move(by: -1)
        case #selector(NSResponder.insertNewline(_:)): link()
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }
}

private struct RelationMenu: View {
    let relations: [Relation]
    let chosen: Relation?
    let choose: (Relation) -> Void

    var body: some View {
        if let chosen {
            Menu {
                items(relations.filter(\.isCommon))
                Divider()
                items(relations.filter { !$0.isCommon })
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: LinkMark.symbol(chosen.sign)).scaledFont(11, .semibold).foregroundStyle(Color(nsColor: LinkMark.color(chosen.sign))).accessibilityHidden(true)
                    Text(chosen.name).scaledFont(12, .medium).lineLimit(1)
                    Image(systemName: "chevron.down").scaledFont(8, .bold).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
            }
            .menuStyle(.button).buttonStyle(ControlStyle(radius: 7, rest: 0.1)).menuIndicator(.hidden).fixedSize()
            .help("관계 바꾸기").accessibilityLabel("관계").accessibilityValue(chosen.name)
        }
    }

    private func items(_ relations: [Relation]) -> some View {
        ForEach(relations) { relation in
            Toggle(isOn: Binding(get: { relation == chosen }, set: { _ in choose(relation) })) {
                Label { Text(relation.name) } icon: { Image(nsImage: MenuMark.picture(LinkMark.symbol(relation.sign), LinkMark.color(relation.sign))) }
            }
        }
        .labelStyle(.titleAndIcon)
    }
}

private struct LinkRow: View {
    let hit: Hit
    let isLinked: Bool
    let isMarked: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(hit.key).scaledFont(12).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
            Text(hit.summary).scaledFont(13).lineLimit(1).help(hit.summary).frame(maxWidth: .infinity, alignment: .leading)
            if isLinked { Text("이미 연결됨").scaledFont(12).foregroundStyle(.secondary) } else if !hit.status.isEmpty {
                HStack(spacing: 5) {
                    Circle().fill(StatusLabel.color(hit.statusCategory)).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(hit.status).scaledFont(12).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: 110, alignment: .trailing).fixedSize()
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(.primary.opacity(isMarked ? 0.08 : 0), in: .rect(cornerRadius: 8)).contentShape(.rect).opacity(isLinked ? 0.5 : 1)
        .help("\(hit.key) \(hit.summary)").accessibilityElement(children: .combine)
    }
}

/// Asks before a link is removed.
struct LinkDropper: View {
    @State private var remover: LinkRemover
    private let close: () -> Void
    @AppStorage(Zoom.key) private var zoom = 1.0

    init(model: AppModel, link: String, key: String, close: @escaping () -> Void) {
        _remover = State(initialValue: LinkRemover(model, link: link, key: key)); self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(remover.relation.map { localized("「\($0)」 연결을 해제할까요?") } ?? localized("연결을 해제할까요?")).scaledFont(13, .semibold).fixedSize(horizontal: false, vertical: true)
            Text(remover.error ?? localized("「\(remover.title)」 티켓은 지워지지 않습니다.")).scaledFont(12).foregroundStyle(.secondary).lineLimit(remover.error == nil ? 3 : nil).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if remover.isRemoving { ProgressView().controlSize(.small).accessibilityLabel("연결을 해제하는 중") }
                Group {
                    Button("취소", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                    Button(role: .destructive) { Task { if await remover.remove() { close() } } } label: { Text("해제").foregroundStyle(Color.late) }
                }
                // It can't be taken back any more.
                .disabled(remover.isRemoving)
            }
            .padding(.top, 8)
        }
        .padding(12).frame(width: 262 * max(1, zoom), alignment: .leading)
        .onDisappear { remover.isSeen = false }
    }
}
