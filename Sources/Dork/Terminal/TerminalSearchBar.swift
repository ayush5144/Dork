import AppKit

/// Find in terminal (⌘F): floats at the top right of the terminal.
/// Return / ⌘G next match, ⇧Return / ⇧⌘G previous, Esc closes.
@MainActor
final class TerminalSearchBar: NSView, NSSearchFieldDelegate {
    var onChange: ((String) -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onClose: (() -> Void)?

    private let field = NSSearchField()
    private let count = Theme.label("", size: 11, color: Theme.muted, mono: true)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.panelRaised.cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = Theme.border.cgColor
        shadow = NSShadow()
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -2)

        field.placeholderString = "Find in terminal"
        field.font = Theme.font(12.5)
        field.delegate = self
        field.sendsSearchStringImmediately = true
        count.alignment = .right
        count.setContentCompressionResistancePriority(.required, for: .horizontal)

        let previous = Theme.iconButton("chevron.up", tooltip: "Previous Match (⇧⌘G)", action: #selector(previousClicked), target: nil)
        let next = Theme.iconButton("chevron.down", tooltip: "Next Match (⌘G)", action: #selector(nextClicked), target: nil)
        let close = Theme.iconButton("xmark", tooltip: "Close (Esc)", action: #selector(closeClicked), target: nil)
        for button in [previous, next, close] { button.target = self }

        let stack = NSStackView(views: [field, count, previous, next, close])
        stack.orientation = .horizontal
        stack.spacing = 6
        addSubview(stack)
        stack.pin(to: self, insets: NSEdgeInsets(top: 7, left: 9, bottom: 7, right: 7))
        NSLayoutConstraint.activate([
            field.widthAnchor.constraint(equalToConstant: 210),
            count.widthAnchor.constraint(greaterThanOrEqualToConstant: 54),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    var text: String {
        get { field.stringValue }
        set { field.stringValue = newValue }
    }

    func focus() {
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    /// "3 of 12", "No matches", or empty before anything is typed.
    func showCount(total: Int?, selected: Int?) {
        guard let total, !field.stringValue.isEmpty else { count.stringValue = ""; return }
        if total == 0 {
            count.stringValue = "No matches"
            count.textColor = Theme.needsYou
        } else {
            count.stringValue = selected.map { $0 >= 0 ? "\($0 + 1) of \(total)" : "\(total) found" } ?? "\(total) found"
            count.textColor = Theme.muted
        }
    }

    func controlTextDidChange(_ obj: Notification) { onChange?(field.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? onPrevious?() : onNext?()
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
        default:
            return false
        }
        return true
    }

    @objc private func previousClicked() { onPrevious?() }
    @objc private func nextClicked() { onNext?() }
    @objc private func closeClicked() { onClose?() }
}
