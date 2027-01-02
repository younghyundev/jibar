import JiraCore
import SwiftUI

/// Above the field, only while letters are selected: over them it would hide the line before.
struct FormatBar: View {
    let editor: EditorState
    private static let height: CGFloat = 34, width: CGFloat = 158

    var body: some View {
        GeometryReader { field in
            if let selected = editor.selected, editor.isFocused, editor.address == nil {
                HStack(spacing: 2) {
                    button("굵게", "⌘B", "bold", .style(.bold), editor.style.contains(.bold))
                    button("기울임", "⌘I", "italic", .style(.italic), editor.style.contains(.italic))
                    button("취소선", "⇧⌘S", "strikethrough", .style(.strike), editor.style.contains(.strike))
                    button("코드", "⇧⌘M", "chevron.left.forwardslash.chevron.right", .style(.code), editor.style.contains(.code))
                    button("링크", "⌘K", "link", .link, editor.isLinked)
                }
                .padding(3).frame(width: Self.width, height: Self.height)
                .background(.regularMaterial, in: .rect(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.separator, lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .accessibilityElement(children: .contain).accessibilityLabel("서식")
                .offset(x: min(max(selected.minX - 12, 0), max(0, field.size.width - Self.width)), y: -Self.height - 6)
                .transition(Motion.row)
            }
        }
        .animation(Motion.fade(), value: editor.selected == nil)
    }

    private func button(_ name: LocalizedStringKey, _ keys: String, _ image: String, _ format: Format, _ isOn: Bool) -> some View {
        Button { editor.apply(format) } label: {
            Image(systemName: image).font(.system(size: 13, weight: .medium)).frame(width: 28, height: 28)
                .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .background(isOn ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6)).contentShape(.rect)
        }
        .buttonStyle(.plain).focusable(false).help(Text(name) + Text(verbatim: " (\(keys))"))
        .accessibilityLabel(Text(name)).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Asks for the address of a link.
struct LinkField: View {
    @Bindable var editor: EditorState
    @State private var isWrong = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("링크 주소", text: Binding(get: { editor.address ?? "" }, set: { editor.address = $0; isWrong = false }), prompt: Text(verbatim: "https://"))
                    .textFieldStyle(.roundedBorder).labelsHidden().focused($isFocused).onSubmit(save).frame(width: 240)
                Button("넣기", action: save)
            }
            if isWrong { Text("주소를 확인하세요").foregroundStyle(Color.late).scaledFont(12) }
        }
        .padding(12).onAppear { isFocused = true }
    }

    private func save() { isWrong = !editor.setLink() }
}
