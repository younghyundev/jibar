import AppKit
import JiraCore

/// Lies over a web view that has nothing to show, and says why. It is no page itself, so it stays when WebKit's process ends.
@MainActor
final class PageCover: NSBox {
    private let spinner = NSProgressIndicator()
    private let note = NSTextField(wrappingLabelWithString: localized("본문을 표시하지 못했습니다. 브라우저에서 열어 보세요."))

    private lazy var button = NSButton(title: localized("다시 시도"), target: self, action: #selector(tryAgain))
    private let retry: () -> Void

    init(over view: NSView, retry: @escaping () -> Void) {
        self.retry = retry
        super.init(frame: view.bounds)
        boxType = .custom; borderWidth = 0; fillColor = .textBackgroundColor; contentViewMargins = .zero
        spinner.style = .spinning; spinner.controlSize = .small
        note.alignment = .center; note.textColor = .secondaryLabelColor
        view.addSubview(self)
        translatesAutoresizingMaskIntoConstraints = false
        var constraints = [leadingAnchor.constraint(equalTo: view.leadingAnchor), trailingAnchor.constraint(equalTo: view.trailingAnchor),
                           topAnchor.constraint(equalTo: view.topAnchor), bottomAnchor.constraint(equalTo: view.bottomAnchor)]
        for part in [spinner, note, button] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
            constraints += [part.centerXAnchor.constraint(equalTo: centerXAnchor), part == button ? part.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 12) : part.centerYAnchor.constraint(equalTo: centerYAnchor),
                            part.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -40)]
        }
        NSLayoutConstraint.activate(constraints)
        showProgress()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func showProgress() { isHidden = false; note.isHidden = true; button.isHidden = true; spinner.isHidden = false; spinner.startAnimation(nil) }
    func showNote() { isHidden = false; hideSpinner(); note.isHidden = false; button.isHidden = false }
    @objc private func tryAgain() { retry() }
    func hide() { isHidden = true; hideSpinner() }
    private func hideSpinner() { spinner.stopAnimation(nil); spinner.isHidden = true }
}
