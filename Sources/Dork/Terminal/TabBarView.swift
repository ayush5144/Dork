import AppKit

/// The row of tabs above the terminal.
/// Tabs share the width equally between a minimum and maximum, like a browser.
@MainActor
final class TabBarView: NSView {
    var onSelect: ((Tab) -> Void)?
    var onClose: ((Tab) -> Void)?
    var onNewTab: (() -> Void)?

    private var items: [TabItemView] = []
    private let newTabButton = Theme.iconButton("plus", tooltip: "New Tab (⌘T)", action: #selector(newTabClicked), target: nil)
    private let divider = FilledView(Theme.border)
    private static let minWidth: CGFloat = 110
    /// Tabs are as wide as the workspace sidebar, a little less; they shrink when space runs out.
    var preferredTabWidth: CGFloat = 200 {
        didSet { if oldValue != preferredTabWidth { needsLayout = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        newTabButton.target = self
        addSubview(newTabButton)
        addSubview(divider)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func update(tabs: [Tab], activeID: UUID?) {
        // Reuse item views so hover state and layout don't flicker.
        while items.count > tabs.count { items.removeLast().removeFromSuperview() }
        while items.count < tabs.count {
            let item = TabItemView()
            item.onSelect = { [weak self, weak item] in if let tab = item?.tab { self?.onSelect?(tab) } }
            item.onClose = { [weak self, weak item] in if let tab = item?.tab { self?.onClose?(tab) } }
            addSubview(item, positioned: .below, relativeTo: divider)
            items.append(item)
        }
        for (item, tab) in zip(items, tabs) {
            item.configure(tab: tab, active: tab.id == activeID)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let buttonWidth: CGFloat = 34
        let available = max(0, bounds.width - buttonWidth)
        let width = items.isEmpty ? 0 : min(preferredTabWidth, max(Self.minWidth, floor(available / CGFloat(items.count))))
        var x: CGFloat = 0
        for item in items {
            item.frame = NSRect(x: x, y: 0, width: width, height: bounds.height - 1)
            item.isHidden = x + width > available + 1 && x > 0
            x += width
        }
        newTabButton.frame = NSRect(x: min(x, available), y: 0, width: buttonWidth, height: bounds.height - 1)
        divider.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
    }

    override var isFlipped: Bool { false }

    @objc private func newTabClicked() { onNewTab?() }
}

/// One tab: state icon, title, close button.
@MainActor
final class TabItemView: NSView {
    private(set) var tab: Tab?
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?

    private let icon = Theme.label("", size: 13, color: Theme.muted)
    private let title = Theme.label("", size: 12.5)
    private let dot = StatusDot()
    private let closeButton = Theme.iconButton("xmark", tooltip: "Close Tab (⌘W)", action: #selector(closeClicked), target: nil)
    private var isActive = false
    private var isHovered = false { didSet { updateAppearance() } }
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        closeButton.target = self
        (closeButton.cell as? NSButtonCell)?.imageScaling = .scaleProportionallyDown
        for view in [icon, title, dot, closeButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 14),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 6),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
            closeButton.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 4),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(tab: Tab, active: Bool) {
        self.tab = tab
        isActive = active
        let state = tab.agentState
        let isClaude = tab.agentSession != nil
        icon.stringValue = isClaude ? "✻" : "$"
        icon.textColor = isClaude ? Theme.claude : Theme.faint
        title.stringValue = tab.displayTitle
        dot.color = Theme.color(for: state)
        dot.isHidden = !(state == .working || state == .needsYou)
        toolTip = "\(tab.displayTitle)\n\(Format.path(tab.cwd))"
        setAccessibilityLabel("Tab \(tab.displayTitle), \(state.label)")
        updateAppearance()
    }

    private func updateAppearance() {
        layer?.backgroundColor = (isActive ? Theme.background : (isHovered ? Theme.panelRaised : Theme.panel)).cgColor
        title.textColor = isActive || isHovered ? Theme.text : Theme.muted
        closeButton.alphaValue = isActive || isHovered ? 1 : 0
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // Right separator, and an accent line under the active tab.
        Theme.border.setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
        if isActive {
            Theme.accent.setFill()
            NSRect(x: 0, y: 0, width: bounds.width - 1, height: 2).fill()
        }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { onSelect?() }
    override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { onClose?() } }

    @objc private func closeClicked() { onClose?() }
}
