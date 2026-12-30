import JiraCore
import SwiftUI

/// Choices side by side, each shown as a picture. To VoiceOver they are radio buttons.
struct Tiles<Choice: Hashable, Picture: View>: View {
    let name: String
    let choices: [Choice]
    let title: (Choice) -> String
    @Binding var chosen: Choice
    @ViewBuilder let picture: (Choice) -> Picture
    @Namespace private var space

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(choices, id: \.self) { choice in
                let isChosen = choice == chosen
                Button { chosen = choice } label: {
                    VStack(spacing: 7) {
                        picture(choice)
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12)) }
                            .padding(4)
                            .matchedGeometryEffect(id: choice, in: space)
                        Text(title(choice)).fontWeight(isChosen ? .semibold : .regular)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(ChoiceStyle()).frame(maxWidth: .infinity)
            }
        }
        // One ring for all of them, so that it slides to the next.
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2.5).matchedGeometryEffect(id: chosen, in: space, isSource: false).allowsHitTesting(false) }
        .animation(Motion.move(), value: chosen)
        .padding(.vertical, 6)
        .accessibilityRepresentation { ChoiceList(name: name, choices: choices, title: title, chosen: $chosen) }
    }
}

/// Gives way a little while it is pressed.
private struct ChoiceStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.presses(configuration.isPressed, isOver: false) }
}

/// The same choices in words.
struct ChoiceList<Choice: Hashable>: View {
    let name: String
    let choices: [Choice]
    let title: (Choice) -> String
    @Binding var chosen: Choice

    var body: some View {
        Picker(name, selection: $chosen) { ForEach(choices, id: \.self) { Text(title($0)).tag($0) } }.pickerStyle(.radioGroup)
    }
}

/// The window in small.
struct ThemePicture: View {
    let theme: Theme

    var body: some View {
        switch theme {
        case .light: SmallWindow(isDark: false)
        case .dark: SmallWindow(isDark: true)
        case .system: SmallWindow(isDark: false).overlay { SmallWindow(isDark: true).clipShape(RightHalf()) }
        }
    }

    private struct RightHalf: Shape {
        func path(in rect: CGRect) -> Path {
            Path {
                $0.addLines([CGPoint(x: rect.midX + 10, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.midX - 10, y: rect.maxY)])
                $0.closeSubpath()
            }
        }
    }
}

private struct SmallWindow: View {
    let isDark: Bool

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2.5) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 4, height: 4) } }
                RoundedRectangle(cornerRadius: 2).fill(.blue).frame(width: 24, height: 8)
                line(22); line(18)
                Spacer(minLength: 0)
            }
            .padding(5).frame(width: 34, alignment: .leading).background(Color(white: isDark ? 0.2 : 0.87))
            VStack(alignment: .leading, spacing: 5) {
                line(34, height: 4, opacity: 0.6)
                VStack(alignment: .leading, spacing: 4) { line(44); line(36); line(40) }
                    .padding(5).frame(maxWidth: .infinity, alignment: .leading).background(Color(white: isDark ? 0.24 : 1), in: .rect(cornerRadius: 3))
                Capsule().fill(.blue).frame(width: 26, height: 9).frame(maxWidth: .infinity, alignment: .trailing)
                Spacer(minLength: 0)
            }
            .padding(6).background(Color(white: isDark ? 0.13 : 0.96))
        }
        .frame(width: 110, height: 70).clipShape(.rect(cornerRadius: 6))
    }

    private func line(_ width: CGFloat, height: CGFloat = 3, opacity: Double = 0.25) -> some View {
        Capsule().fill((isDark ? Color.white : .black).opacity(opacity)).frame(width: width, height: height)
    }
}

/// The dinosaur in the menu bar with its mark.
struct MarkPicture: View {
    let mark: UnreadMark

    var body: some View {
        HStack(spacing: 4) {
            Dinosaur().fill(.primary).frame(width: 23, height: 23 / Dinosaur.ratio)
            switch mark {
            case .count: Text("3").font(.system(size: 12, weight: .medium))
            case .dot: Circle().fill(.red).frame(width: 6, height: 6)
            case .none: EmptyView()
            }
        }
        .frame(width: 110, height: 28).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
    }
}

/// The styles of banners below each other, each as it will look.
struct BannerStyles: View {
    @Binding var chosen: BannerStyle
    @Namespace private var space

    var body: some View {
        VStack(spacing: 6) {
            ForEach(BannerStyle.allCases, id: \.self) { style in
                let isChosen = style == chosen
                Button { chosen = style } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isChosen ? "circle.inset.filled" : "circle").contentTransition(.symbolEffect(.replace)).font(.system(size: 14))
                            .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(style.name).fontWeight(isChosen ? .semibold : .regular)
                            Text(style.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        BannerPicture(text: style.text(for: Self.sample))
                    }
                    .padding(8)
                    .matchedGeometryEffect(id: style, in: space).contentShape(.rect)
                }
                .buttonStyle(ChoiceStyle())
            }
        }
        .background { RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(0.1)).matchedGeometryEffect(id: chosen, in: space, isSource: false) }
        .animation(Motion.move(), value: chosen)
        .accessibilityRepresentation { ChoiceList(name: localized("배너 형식"), choices: BannerStyle.allCases, title: { "\($0.name), \($0.note)" }, chosen: $chosen) }
    }

    private static let sample = BannerStyle.sample(actor: localized("박가람"), message: localized("님이 댓글을 남겼습니다"), title: localized("첨부가 없을 때의 빈 화면"), excerpt: localized("표 정렬이 깨져 보여요."))
}

private struct BannerPicture: View {
    let text: BannerStyle.Text

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(text.title).fontWeight(.semibold)
                    Spacer(minLength: 0)
                    Text("지금").font(.system(size: 9)).foregroundStyle(.secondary)
                }
                if !text.subtitle.isEmpty { Text(text.subtitle).fontWeight(.medium) }
                if !text.body.isEmpty { Text(text.body) }
            }
            .font(.system(size: 11)).lineLimit(1)
        }
        .padding(8).frame(width: 240)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.1)) }
    }
}

extension BannerStyle {
    var name: String {
        switch self {
        case .full: localized("자세히")
        case .short: localized("간단히")
        case .hidden: localized("내용 숨김")
        }
    }

    var note: String {
        switch self {
        case .full: localized("댓글과 바뀐 내용까지")
        case .short: localized("내용은 빼고")
        case .hidden: localized("화면을 공유할 때")
        }
    }
}
