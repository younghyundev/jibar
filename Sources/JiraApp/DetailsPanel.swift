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

    @State private var today = Date.now

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                StatusMenu(issue: issue, isSaving: model.saving(issue.key) != nil, save: save)
                DetailCard { people }
                DetailCard { plan.padding(12) }
                versions
                fields
                facts.padding(.horizontal, 4)
                history
            }
            .disabled(model.saving(issue.key) != nil)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
        .onNewDay { today = .now }
    }

    @ViewBuilder private var people: some View {
        person(localized("담당자"), details.assignee, canEdit: canEdit(.assignee)) { close in
            PersonPicker(chosen: details.assignee, allowsNone: true, find: { try await model.people($0, assignableTo: issue.key) }) { close(); save(.assignee($0)) }
        }
        Divider().padding(.leading, 12)
        person(localized("보고자"), details.reporter, canEdit: canEdit(.reporter)) { close in
            PersonPicker(chosen: details.reporter, allowsNone: false, find: { try await model.people($0, assignableTo: nil) }) { person in
                close()
                if let person { save(.reporter(person)) }
            }
        }
    }

    private func person(_ name: String, _ person: Choice?, canEdit: Bool, @ViewBuilder picker: @escaping (@escaping () -> Void) -> some View) -> some View {
        HStack(spacing: 8) {
            Text(name).scaledFont(12).foregroundStyle(.secondary).fixedSize().accessibilityHidden(true)
            Spacer(minLength: 0)
            PickerButton(name: name, value: person?.name, canEdit: canEdit) {
                DetailValue(text: person?.name, missing: canEdit ? localized("\(name.lowercased()) 지정") : localized("없음"), person: person, isPerson: true, canEdit: canEdit)
            } content: { picker($0) }
        }
        .padding(.leading, 12).padding(.trailing, canEdit ? 8 : 12).padding(.vertical, 7).contentShape(.rect)
        .contextMenu { if let person { Button("프로필 보기") { model.showProfile(of: person.id) } } }
    }

    private var plan: some View {
        let isDone = issue.statusCategory == "done"
        let deadline = isDone ? nil : Deadline(start: details.start, due: details.due, today: today)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let deadline {
                    Text(deadline.text).scaledFont(17, .semibold).foregroundStyle(deadline.daysLeft < 0 ? AnyShapeStyle(Color.late) : AnyShapeStyle(.primary)).fixedSize()
                } else {
                    Text(details.due == nil ? "기한 없음" : "일정").scaledFont(13, .medium).foregroundStyle(.secondary).fixedSize()
                }
                Spacer(minLength: 0)
                if let sprint = details.sprint { Text(sprint).scaledFont(11).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help("스프린트: \(sprint)").accessibilityLabel("스프린트 \(sprint)") }
            }
            if let deadline, let share = deadline.share { TimeBar(share: share, color: deadline.daysLeft < 0 ? .red : .blue) }
            Flow(spacing: 12) {
                if details.hasStart { day(localized("시작 날짜"), details.start, canEdit: canEdit(.start)) { save(.start($0)) } }
                day(localized("기한"), details.due, canEdit: canEdit(.due)) { save(.due($0)) }
            }
        }
    }

    private func day(_ name: String, _ day: String?, canEdit: Bool, save: @escaping (String?) -> Void) -> some View {
        let date = day.flatMap(JiraDay.date), text = date.map(JiraDay.short) ?? day
        return VStack(alignment: .leading, spacing: 4) {
            DetailName(name)
            PickerButton(name: name, value: date.map(JiraDay.long) ?? day, canEdit: canEdit) {
                DetailValue(text: text, missing: canEdit ? localized("날짜 추가") : localized("없음"), canEdit: canEdit, hasArrows: false)
            } content: { close in
                DayPicker(day: date, canClear: day != nil, dues: MonthPage.dues(model.work ?? [], except: issue.key)) { chosen in
                    close()
                    if let text = chosen.map(JiraDay.text), text != day { save(text) } else if chosen == nil { save(nil) }
                }
                // Its days are those of the time zone it was opened in.
                .id(TimeZone.current.identifier)
                .task { if model.work == nil { await model.refreshWork() } }
            }
        }
    }

    // MARK: Versions

    /// The name changes the version, the rest of the card opens it. A project without versions has none of this.
    @ViewBuilder private var versions: some View {
        // Released ones that are set stay in the list, so they can be taken off.
        let choices = details.versions.filter { !details.openVersions.contains($0) } + details.openVersions, canChange = canEdit(.versions) && !choices.isEmpty
        if canChange || !details.versions.isEmpty {
            DetailCard {
                row(localized("수정 버전"), canEdit: canChange) {
                    if canChange {
                        ChoiceMenu(name: localized("수정 버전"), value: names(details.versions), choices: choices, chosen: details.versions) { save(.version($0, isOn: $1)) } label: {
                            DetailValue(text: names(details.versions), missing: localized("추가"), canEdit: true)
                        }
                    } else { fixed(localized("수정 버전"), names(details.versions)) }
                }
                ForEach(details.releases) { version in
                    CardButton { model.showVersion(version) } label: { VersionSummary(version: version, work: model.work(in: version), today: today, hasName: details.releases.count > 1) }
                        .padding([.horizontal, .bottom], 5).help("\(version.name)에 포함된 티켓 보기")
                }
            }
        }
    }

    // MARK: The rest

    /// Only what the project has: with a value, or to be given one.
    @ViewBuilder private var fields: some View {
        let canSetPriority = canEdit(.priority) && !details.priorities.isEmpty, canSetComponents = canEdit(.components) && !details.allComponents.isEmpty
        let hasPriority = canSetPriority || details.priority != nil, hasComponents = canSetComponents || !details.components.isEmpty, hasLabels = canEdit(.labels) || !details.labels.isEmpty
        if hasPriority || hasComponents || hasLabels {
            DetailCard {
                if hasPriority {
                    row(localized("우선순위"), canEdit: canSetPriority) {
                        if canSetPriority {
                            ChoiceMenu(name: localized("우선순위"), value: details.priority?.name, choices: details.priorities, chosen: details.priority.map { [$0] } ?? [], hasLevels: true) { item, isOn in
                                if isOn { save(.priority(item)) }
                            } label: { DetailValue(text: details.priority?.name, missing: localized("선택"), priority: details.priority, canEdit: true) }
                        } else { DetailValue(text: details.priority?.name, priority: details.priority, canEdit: false).help(details.priority?.name ?? "").spoken(localized("우선순위"), details.priority?.name) }
                    }
                }
                if hasComponents {
                    if hasPriority { Divider().padding(.leading, 12) }
                    row(localized("컴포넌트"), canEdit: canSetComponents) {
                        if canSetComponents {
                            // The last one stays when Jira wants at least one.
                            ChoiceMenu(name: localized("컴포넌트"), value: names(details.components), choices: details.allComponents, chosen: details.components,
                                       keepsLast: details.needsComponent) { save(.component($0, isOn: $1)) } label: { DetailValue(text: names(details.components), missing: localized("추가"), canEdit: true) }
                        } else { fixed(localized("컴포넌트"), names(details.components)) }
                    }
                }
                if hasLabels {
                    if hasPriority || hasComponents { Divider().padding(.leading, 12) }
                    let labels = details.labels.isEmpty ? nil : details.labels.joined(separator: ", ")
                    row(localized("레이블"), canEdit: canEdit(.labels)) {
                        if canEdit(.labels) {
                            PickerButton(name: localized("레이블"), value: labels, canEdit: true) { DetailValue(text: labels, missing: localized("추가"), canEdit: true) } content: { close in
                                LabelPicker(chosen: details.labels, load: model.knownLabels) { close(); save(.label($0, isOn: $1)) }
                            }
                        } else { fixed(localized("레이블"), labels) }
                    }
                }
            }
        }
    }

    private func row(_ name: String, canEdit: Bool, @ViewBuilder value: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(name).scaledFont(12).foregroundStyle(.secondary).fixedSize().accessibilityHidden(true)
            Spacer(minLength: 0)
            value()
        }
        .padding(.leading, 12).padding(.trailing, canEdit ? 8 : 12).padding(.vertical, 7)
    }

    private func fixed(_ name: String, _ value: String?) -> some View { DetailValue(text: value, canEdit: false).help(value ?? "").spoken(name, value) }

    private var facts: some View {
        let short = [issue.type, details.created.map { localized("\(nearDay($0)) 만듦") }, issue.updated.map { localized("\(nearDay($0)) 바뀜") }].compactMap { $0 }
        let long = [issue.type.map { localized("유형: \($0)") }, details.created.map { localized("만든 때: \(longTime($0))") }, issue.updated.map { localized("바뀐 때: \(longTime($0))") }].compactMap { $0 }
        return Text(short.joined(separator: " · ")).scaledFont(11).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .help(long.joined(separator: "\n")).accessibilityLabel(long.joined(separator: ", "))
    }

    private var history: some View {
        Button(action: model.showLog) {
            HStack(spacing: 5) { Text("변경 이력"); Image(systemName: "chevron.right").scaledFont(9, .semibold).accessibilityHidden(true) }
                .scaledFont(12).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 4)
        }
        .buttonStyle(PressStyle()).padding(.leading, -2).help("누가 언제 무엇을 바꿨는지 보기")
    }

    private func names(_ choices: [Choice]) -> String? { choices.isEmpty ? nil : choices.map(\.name).joined(separator: ", ") }
}

private struct TimeBar: View {
    let share: Double
    let color: Color

    var body: some View {
        Capsule().fill(.quaternary).overlay(alignment: .leading) {
            GeometryReader { space in Capsule().fill(color).frame(width: space.size.width * share) }
        }
        .frame(height: 4).accessibilityHidden(true)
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

private struct StatusMenu: View {
    let issue: Issue
    let isSaving: Bool
    let save: (Edit) -> Void
    private var color: Color { StatusLabel.color(issue.statusCategory) }

    var body: some View {
        if issue.details.moves.isEmpty {
            label.background(color.opacity(0.13), in: .rect(cornerRadius: 10)).spoken(localized("상태"), issue.status)
        } else {
            Menu {
                MoveItems(moves: issue.details.moves) { save(.move($0)) }
            } label: { label }
                .menuStyle(.button).buttonStyle(ControlStyle(tint: color, radius: 10, rest: 0.13)).menuIndicator(.hidden).help("상태 바꾸기")
                .accessibilityLabel("상태").accessibilityValue(issue.status)
        }
    }

    private var label: some View {
        HStack(spacing: 8) {
            StatusLabel(name: issue.status, category: issue.statusCategory)
            Spacer(minLength: 0)
            if isSaving { ProgressView().controlSize(.small).accessibilityLabel("저장하는 중") }
            if !issue.details.moves.isEmpty { ChangeMark() }
        }
        .scaledFont(14).padding(.horizontal, 12).padding(.vertical, 10)
    }
}

private struct ChoiceMenu<Label: View>: View {
    let name: String
    let value: String?
    let choices: [Choice]
    let chosen: [Choice]
    var keepsLast = false
    var hasLevels = false
    let change: (Choice, Bool) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            ChoiceItems(choices: choices, chosen: chosen, keepsLast: keepsLast, hasLevels: hasLevels, change: change)
        } label: { label }
            .menuStyle(.button).buttonStyle(ControlStyle()).menuIndicator(.hidden)
            .help("\(name.lowercased()) 바꾸기").accessibilityLabel(name).accessibilityValue(value ?? localized("없음"))
    }
}

/// A value that opens a small window to change it.
private struct PickerButton<Label: View, Content: View>: View {
    let name: String
    let value: String?
    let canEdit: Bool
    @ViewBuilder let label: Label
    @ViewBuilder let content: (_ close: @escaping () -> Void) -> Content
    @State private var isOpen = false

    var body: some View {
        if canEdit {
            Button { isOpen = true } label: { label }
                .buttonStyle(ControlStyle())
                .popover(isPresented: $isOpen, arrowEdge: .leading) { content { isOpen = false } }
                .help(value.map { "\($0) (\(name.lowercased()) 바꾸기)" } ?? "\(name.lowercased()) 바꾸기").accessibilityLabel(name).accessibilityValue(value ?? localized("없음"))
        } else {
            label.help(value ?? "").spoken(name, value)
        }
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
    @State private var attempts = 0

    var body: some View {
        PickerList(text: $name, prompt: localized("이름"), note: error ?? (people?.isEmpty == true ? localized("찾은 사람이 없습니다") : nil), isLoading: people == nil && error == nil, again: error == nil ? nil : { attempts += 1 }) {
            if allowsNone, name.isEmpty, chosen != nil { PickerRow(name: localized("담당자 없음"), isOn: false) { choose(nil) } }
            ForEach(people ?? []) { person in
                PickerRow(name: person.name, person: person, note: person.note(among: people ?? []), isOn: person.id == chosen?.id) { choose(person) }
            }
            .disabled(answered != name).opacity(answered != name ? 0.4 : 1)
        }
        .task(id: [name, "\(attempts)"]) {
            error = nil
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
    @State private var attempts = 0

    var body: some View {
        // Jira's labels have no spaces.
        let typed = text.filter { !$0.isWhitespace }
        let all = chosen + (known ?? []).filter { !chosen.contains($0) }
        let shown = typed.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(typed) }
        PickerList(text: $text, prompt: localized("레이블"), note: error, isLoading: known == nil && error == nil, again: error == nil ? nil : { error = nil; attempts += 1 }) {
            ForEach(shown, id: \.self) { label in
                PickerRow(name: label, isOn: chosen.contains(label)) { change(label, !chosen.contains(label)) }
            }
            if known != nil, !typed.isEmpty, !all.contains(typed) { PickerRow(name: localized("새 레이블 「\(typed)」 붙이기"), isOn: false) { change(typed, true) } }
        }
        .task(id: attempts) { do { known = try await load() } catch { if !Task.isCancelled { self.error = error.localizedDescription } } }
    }
}

private struct PickerList<Rows: View>: View {
    @Binding var text: String
    let prompt: String
    let note: String?
    let isLoading: Bool
    /// After an error.
    let again: (() -> Void)?
    @ViewBuilder let rows: Rows
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(prompt, text: $text, prompt: Text(prompt)).textFieldStyle(.roundedBorder).labelsHidden().focused($isFocused)
            if let note { Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).announces(note) }
            if let again { TroubleButton(name: localized("다시 시도"), action: again) }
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

func nearDay(_ date: Date) -> String { Calendar.current.isDateInToday(date) ? localized("오늘") : Calendar.current.isDateInYesterday(date) ? localized("어제") : JiraDay.short(date) }
func longTime(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLanguage.locale)) }
