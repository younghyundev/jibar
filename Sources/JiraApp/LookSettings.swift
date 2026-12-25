import JiraCore
import SwiftUI

/// What stands next to the dinosaur in the menu bar while there is something unread.
enum UnreadMark: String, CaseIterable {
    case count, dot, none

    static let key = "unreadMark"
    static var chosen: UnreadMark { UserDefaults.standard.string(forKey: key).flatMap(UnreadMark.init) ?? .count }

    var name: String {
        switch self {
        case .count: localized("숫자")
        case .dot: localized("점")
        case .none: localized("표시 안 함")
        }
    }
}

struct LookSettings: View {
    @AppStorage(Theme.key) private var theme = Theme.system
    @AppStorage(Zoom.key) private var zoom = 1.0
    @AppStorage(UnreadMark.key) private var mark = UnreadMark.count

    var body: some View {
        Form {
            Section("테마") {
                Tiles(name: localized("테마"), choices: Theme.allCases, title: \.name, chosen: $theme) { ThemePicture(theme: $0) }
                    .onChange(of: theme) { theme.apply() }
            }
            Section("글자 크기") {
                Slider(value: step, in: 0...Double(Zoom.steps.count - 1), step: 1) { Text("글자 크기") } minimumValueLabel: {
                    Text("가").font(.system(size: 11))
                } maximumValueLabel: { Text("가").font(.system(size: 19)) }
                    .labelsHidden().accessibilityValue(percent)
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("첨부가 없을 때의 빈 화면").scaledFont(14, .semibold)
                        Text("본문과 목록이 이 크기로 보입니다.").scaledFont(12).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(percent).foregroundStyle(.secondary).monospacedDigit().accessibilityHidden(true)
                }
                // Room for the largest, so that the window stays as it is while the size changes.
                .frame(height: 68, alignment: .topLeading)
            }
            Section("메뉴 막대의 안 읽은 알림") {
                Tiles(name: localized("메뉴 막대의 안 읽은 알림"), choices: UnreadMark.allCases, title: \.name, chosen: $mark) { MarkPicture(mark: $0) }
            }
        }
        .settingsPane()
    }

    private var percent: String { zoom.formatted(.percent.precision(.fractionLength(0))) }
    private var step: Binding<Double> {
        Binding(get: { Double(Zoom.steps.indices.min { abs(Zoom.steps[$0] - zoom) < abs(Zoom.steps[$1] - zoom) } ?? 0) },
                set: { zoom = Zoom.steps[min(max(Int($0.rounded()), 0), Zoom.steps.count - 1)] })
    }
}
