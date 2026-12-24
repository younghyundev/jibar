import JiraCore
import SwiftUI

/// The facts about the open issue, right of it. What Jira lets this account change can be changed here.
struct DetailsPanel: View {
    static let shownKey = "showsDetails"
    let model: AppModel
    let issue: Issue
    /// Whose view of the issue this is; a change is saved with this account or not at all.
    let account: String

    private var details: Details { issue.details }
    private func canEdit(_ field: Details.Field) -> Bool { details.editable.contains(field) }
    private func save(_ edit: Edit) { Task { await model.edit(edit, of: issue, account: account) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    StatusMenu(issue: issue, save: save)
                    if model.saving(issue.key) != nil { ProgressView().controlSize(.small).accessibilityLabel("저장하는 중") }
                }
                VStack(alignment: .leading, spacing: 4) { people; plan; lists }
                Divider()
                VStack(alignment: .leading, spacing: 4) { facts }
            }
            .disabled(model.saving(issue.key) != nil)
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
    }

    @ViewBuilder private var people: some View {
        Row("담당자") {
            PickerButton(text: details.assignee?.name, person: details.assignee, canEdit: canEdit(.assignee)) { close in
                PersonPicker(chosen: details.assignee, allowsNone: true, find: { try await model.people($0, assignableTo: issue.key) }) { close(); save(.assignee($0)) }
            }
        }
        Row("보고자") {
            PickerButton(text: details.reporter?.name, person: details.reporter, canEdit: canEdit(.reporter)) { close in
                PersonPicker(chosen: details.reporter, allowsNone: false, find: { try await model.people($0, assignableTo: nil) }) { person in
                    close()
                    if let person { save(.reporter(person)) }
                }
            }
        }
    }

    @ViewBuilder private var plan: some View {
        Row("우선순위") {
            ChoiceMenu(text: details.priority?.name, canEdit: canEdit(.priority), choices: details.priorities, chosen: details.priority.map { [$0] } ?? []) { item, isOn in
                if isOn { save(.priority(item)) }
            }
        }
        if details.hasStart { Row("시작 날짜") { DayButton(day: details.start, canEdit: canEdit(.start)) { save(.start($0)) } } }
        Row("기한") { DayButton(day: details.due, canEdit: canEdit(.due)) { save(.due($0)) } }
    }

    @ViewBuilder private var lists: some View {
        Row("컴포넌트") {
            // The last one stays when Jira wants at least one.
            ChoiceMenu(text: names(details.components), canEdit: canEdit(.components), choices: details.allComponents, chosen: details.components,
                       keepsLast: details.needsComponent) { save(.component($0, isOn: $1)) }
        }
        Row("수정 버전") {
            // Released ones that are set stay in the list, so they can be taken off.
            ChoiceMenu(text: names(details.versions), canEdit: canEdit(.versions),
                       choices: details.versions.filter { !details.openVersions.contains($0) } + details.openVersions, chosen: details.versions) { save(.version($0, isOn: $1)) }
        }
        Row("레이블") {
            PickerButton(text: details.labels.isEmpty ? nil : details.labels.joined(separator: ", "), canEdit: canEdit(.labels)) { close in
                LabelPicker(chosen: details.labels, load: model.knownLabels) { close(); save(.label($0, isOn: $1)) }
            }
        }
    }

    @ViewBuilder private var facts: some View {
        if let parent = details.parent {
            Row("상위 항목") {
                Button { model.openIssue(IssueLink(key: parent.key)) } label: {
                    Text("\(parent.key) \(parent.summary)").multilineTextAlignment(.leading).valueShape()
                }
                .buttonStyle(ValueStyle()).help(parent.summary)
            }
        }
        if let type = issue.type { Row("유형") { Text(type).valueShape() } }
        if let sprint = details.sprint { Row("스프린트") { Text(sprint).valueShape() } }
        if let created = details.created { Row("만든 때") { Text(longTime(created)).valueShape() } }
        if let updated = issue.updated { Row("바뀐 때") { Text(longTime(updated)).valueShape() } }
    }

    private func names(_ choices: [Choice]) -> String? { choices.isEmpty ? nil : choices.map(\.name).joined(separator: ", ") }
}

private struct Row<Content: View>: View {
    @AppStorage(Zoom.key) private var zoom = 1.0
    let name: String
    let content: Content

    init(_ name: String, @ViewBuilder content: () -> Content) { self.name = name; self.content = content() }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(name).foregroundStyle(.secondary).frame(width: 64 * zoom, alignment: .leading)
            content
        }
        .scaledFont(12).accessibilityElement(children: .contain)
    }
}

/// Lights up under the pointer, to show that the value can be changed.
private struct ValueStyle: ButtonStyle {
    @State private var isOver = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.quaternary.opacity(isEnabled && (isOver || configuration.isPressed) ? 1 : 0), in: .rect(cornerRadius: 4))
            .contentShape(.rect).onHover { isOver = $0 }
    }
}

private extension View {
    /// The same place for values that can and can't be changed.
    func valueShape() -> some View { frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 4) }
}

private struct Value: View {
    let text: String?
    var person: Choice?
    var canEdit = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let person { Avatar(name: person.name, url: person.avatar) }
            Text(text ?? "없음").foregroundStyle(text == nil ? .secondary : .primary).multilineTextAlignment(.leading)
            if canEdit {
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .valueShape()
    }
}

private struct StatusMenu: View {
    let issue: Issue
    let save: (Edit) -> Void

    var body: some View {
        if issue.details.moves.isEmpty {
            StatusLabel(name: issue.status, category: issue.statusCategory).scaledFont(13)
        } else {
            Menu {
                ForEach(issue.details.moves) { move in
                    Button(move.name == move.status ? move.name : "\(move.name) (\(move.status))") { save(.move(move)) }
                        .disabled(move.needsMore)
                }
                if issue.details.moves.contains(where: \.needsMore) { Text("흐린 항목은 추가 입력이 필요해 브라우저에서만 바꿀 수 있습니다.") }
            } label: {
                HStack(spacing: 8) {
                    StatusLabel(name: issue.status, category: issue.statusCategory)
                    Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .scaledFont(13).padding(.horizontal, 12).padding(.vertical, 8)
                .background(.quaternary, in: .rect(cornerRadius: 6)).contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("상태 바꾸기")
        }
    }
}

private struct ChoiceMenu: View {
    let text: String?
    let canEdit: Bool
    let choices: [Choice]
    let chosen: [Choice]
    var keepsLast = false
    let change: (Choice, Bool) -> Void

    var body: some View {
        if canEdit, !choices.isEmpty {
            Menu {
                ForEach(choices) { item in
                    let isOn = chosen.contains { $0.id == item.id }
                    Toggle(item.name, isOn: Binding(get: { isOn }, set: { change(item, $0) })).disabled(keepsLast && isOn && chosen.count == 1)
                }
            } label: { Value(text: text, canEdit: true) }
                .menuStyle(.button).buttonStyle(ValueStyle()).menuIndicator(.hidden)
        } else {
            Value(text: text)
        }
    }
}

/// A value that opens a small window to change it.
private struct PickerButton<Content: View>: View {
    let text: String?
    var person: Choice?
    let canEdit: Bool
    @ViewBuilder let content: (_ close: @escaping () -> Void) -> Content
    @State private var isOpen = false

    var body: some View {
        if canEdit {
            Button { isOpen = true } label: { Value(text: text, person: person, canEdit: true) }
                .buttonStyle(ValueStyle())
                .popover(isPresented: $isOpen, arrowEdge: .leading) { content { isOpen = false } }
        } else {
            Value(text: text, person: person)
        }
    }
}

private struct DayButton: View {
    let day: String?
    let canEdit: Bool
    let save: (String?) -> Void

    var body: some View {
        PickerButton(text: day.map { text in JiraDay.date(text).map(longDay) ?? text }, canEdit: canEdit) { close in
            DayPicker(day: day.flatMap(JiraDay.date) ?? .now, canClear: day != nil) { close(); save($0) }
        }
    }
}

private struct DayPicker: View {
    @State var day: Date
    let canClear: Bool
    let save: (String?) -> Void

    var body: some View {
        VStack(spacing: 12) {
            DatePicker("날짜", selection: $day, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
            HStack {
                if canClear { Button("지우기") { save(nil) } }
                Spacer()
                Button("저장") { save(JiraDay.text(day)) }.keyboardShortcut(.defaultAction)
            }
        }
        .environment(\.locale, Locale(identifier: "ko_KR")).padding(16).fixedSize()
    }
}

private struct PersonPicker: View {
    let chosen: Choice?
    let allowsNone: Bool
    let find: (String) async throws -> [Choice]
    let choose: (Choice?) -> Void
    @State private var name = ""
    @State private var people: [Choice]?
    /// The name `people` were found for.
    @State private var answered = ""
    @State private var error: String?

    var body: some View {
        PickerList(text: $name, prompt: "이름", note: error ?? (people?.isEmpty == true ? "찾은 사람이 없습니다" : nil), isLoading: people == nil && error == nil) {
            if allowsNone, name.isEmpty, chosen != nil { PickerRow(name: "담당자 없음", isOn: false) { choose(nil) } }
            ForEach(people ?? []) { person in
                PickerRow(name: person.name, person: person, note: person.note(among: people ?? []), isOn: person.id == chosen?.id) { choose(person) }
            }
            .disabled(answered != name).opacity(answered != name ? 0.4 : 1)
        }
        .task(id: name) {
            if !name.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            do {
                let found = try await find(name)
                if !Task.isCancelled { people = found; answered = name; error = nil }
            } catch { if !Task.isCancelled { people = nil; self.error = error.localizedDescription } }
        }
    }
}

private struct LabelPicker: View {
    let chosen: [String]
    let load: () async throws -> [String]
    let change: (String, Bool) -> Void
    @State private var text = ""
    @State private var known: [String]?
    @State private var error: String?

    var body: some View {
        // Jira's labels have no spaces.
        let typed = text.filter { !$0.isWhitespace }
        let all = chosen + (known ?? []).filter { !chosen.contains($0) }
        let shown = typed.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(typed) }
        PickerList(text: $text, prompt: "레이블", note: error, isLoading: known == nil && error == nil) {
            ForEach(shown, id: \.self) { label in
                PickerRow(name: label, isOn: chosen.contains(label)) { change(label, !chosen.contains(label)) }
            }
            if known != nil, !typed.isEmpty, !all.contains(typed) { PickerRow(name: "새 레이블 「\(typed)」 붙이기", isOn: false) { change(typed, true) } }
        }
        .task { do { known = try await load() } catch { self.error = error.localizedDescription } }
    }
}

private struct PickerList<Rows: View>: View {
    @Binding var text: String
    let prompt: String
    let note: String?
    let isLoading: Bool
    @ViewBuilder let rows: Rows
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(prompt, text: $text, prompt: Text(prompt)).textFieldStyle(.roundedBorder).labelsHidden().focused($isFocused)
            if let note { Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            ScrollView { LazyVStack(alignment: .leading, spacing: 0) { rows } }
                .overlay { if isLoading { ProgressView().controlSize(.small) } }
        }
        .scaledFont(13).padding(12).frame(width: 260, height: 320).onAppear { isFocused = true }
    }
}

private struct PickerRow: View {
    let name: String
    var person: Choice?
    var note: String?
    let isOn: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 4) {
                Image(systemName: "checkmark").opacity(isOn ? 1 : 0).accessibilityHidden(true)
                if let person { Avatar(name: person.name, url: person.avatar, size: 20) }
                Text(name).lineLimit(1)
                if let note { Text(note).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            }
            .valueShape()
        }
        .buttonStyle(ValueStyle()).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private let korean = Locale(identifier: "ko_KR")
func longDay(_ date: Date) -> String { date.formatted(Date.FormatStyle(locale: korean).year().month().day()) }
func longTime(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: korean)) }
