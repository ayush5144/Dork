import AppKit

/// Dork Settings (⌘,): General, Terminal and Agents sections in the standard macOS toolbar style.
@MainActor
final class SettingsWindowController: NSWindowController {
    convenience init() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(Self.item("General", symbol: "gearshape", controller: GeneralSettingsViewController()))
        tabs.addTabViewItem(Self.item("Terminal", symbol: "terminal", controller: TerminalSettingsViewController()))
        tabs.addTabViewItem(Self.item("Agents", symbol: "sparkles", controller: AgentSettingsViewController()))

        let window = NSWindow(contentViewController: tabs)
        window.title = "Dork Settings"
        window.styleMask = [.titled, .closable]
        window.appearance = NSAppearance(named: .darkAqua)
        window.toolbarStyle = .preference
        window.center()
        self.init(window: window)
    }

    private static func item(_ label: String, symbol: String, controller: NSViewController) -> NSTabViewItem {
        let item = NSTabViewItem(viewController: controller)
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        return item
    }
}

/// Shared layout for settings panes: a two-column grid of "Label:" and control, with help text below.
@MainActor
class SettingsPane: NSViewController {
    private let grid = NSGridView()

    override func loadView() {
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        let root = NSView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            grid.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -28),
            grid.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -22),
            root.widthAnchor.constraint(equalToConstant: 560),
        ])
        view = root
        build()
    }

    /// Subclasses add their rows here.
    func build() {}

    func addRow(_ label: String, _ control: NSView, help: String? = nil, spaced: Bool = false) {
        let row = grid.addRow(with: [NSTextField(labelWithString: label), control])
        if spaced, grid.numberOfRows > 1 { row.topPadding = 14 }
        if let help {
            let text = NSTextField(wrappingLabelWithString: help)
            text.font = Theme.font(11)
            text.textColor = .secondaryLabelColor
            text.preferredMaxLayoutWidth = 360
            grid.addRow(with: [NSGridCell.emptyContentView, text])
        }
    }

    func popup(_ titles: [String], selected: Int, action: Selector) -> NSPopUpButton {
        let button = NSPopUpButton()
        button.addItems(withTitles: titles)
        button.selectItem(at: max(0, selected))
        button.target = self
        button.action = action
        return button
    }

    func checkbox(_ title: String, on: Bool, action: Selector) -> NSButton {
        let box = NSButton(checkboxWithTitle: title, target: self, action: action)
        box.state = on ? .on : .off
        return box
    }
}

@MainActor
final class GeneralSettingsViewController: SettingsPane {
    override func build() {
        let restore = popup(Settings.RestoreSessions.allCases.map(\.title),
                            selected: Settings.RestoreSessions.allCases.firstIndex(of: Settings.restoreSessions) ?? 0,
                            action: #selector(restoreChanged(_:)))
        addRow("Claude sessions on launch:", restore,
               help: "Tabs that were running Claude when Dork quit. \"Ready to resume\" types the resume command and waits for you to press Return, so sessions don't all load into memory at once.")
    }

    @objc private func restoreChanged(_ sender: NSPopUpButton) {
        Settings.restoreSessions = Settings.RestoreSessions.allCases[sender.indexOfSelectedItem]
    }
}

@MainActor
final class TerminalSettingsViewController: SettingsPane {
    override func build() {
        let scrollback = popup(Settings.ScrollbackLimit.allCases.map(\.title),
                               selected: Settings.ScrollbackLimit.allCases.firstIndex(of: Settings.scrollbackLimit) ?? 0,
                               action: #selector(scrollbackChanged(_:)))
        addRow("Scrollback limit:", scrollback, help: "Per tab. Applies to new tabs. Full Claude conversations are always in History.")
    }

    @objc private func scrollbackChanged(_ sender: NSPopUpButton) {
        Settings.scrollbackLimit = Settings.ScrollbackLimit.allCases[sender.indexOfSelectedItem]
    }
}

@MainActor
final class AgentSettingsViewController: SettingsPane {
    private var limitPopup: NSPopUpButton?

    override func build() {
        let stale = popup(Settings.staleChoicesHours.map { "\($0) hours idle" },
                          selected: Settings.staleChoicesHours.firstIndex(of: Settings.staleAfterHours) ?? 0,
                          action: #selector(staleChanged(_:)))
        addRow("Stale session after:", stale, help: "Sessions idle this long are flagged in Agents and can be closed together.")

        let guardrail = checkbox("Warn when Claude sessions use too much memory", on: Settings.memoryGuardrailEnabled, action: #selector(guardrailToggled(_:)))
        addRow("Memory guardrail:", guardrail, spaced: true)
        let limit = popup(Settings.memoryLimitChoicesGB.map { "\($0) GB" },
                          selected: Settings.memoryLimitChoicesGB.firstIndex(of: Settings.memoryLimitGB) ?? 0,
                          action: #selector(limitChanged(_:)))
        limit.isEnabled = Settings.memoryGuardrailEnabled
        limitPopup = limit
        addRow("Limit:", limit, help: "All Claude sessions together, on this Mac. When they pass it, Dork notifies you once and offers to close stale sessions.")
    }

    @objc private func staleChanged(_ sender: NSPopUpButton) {
        Settings.staleAfterHours = Settings.staleChoicesHours[sender.indexOfSelectedItem]
    }

    @objc private func guardrailToggled(_ sender: NSButton) {
        Settings.memoryGuardrailEnabled = sender.state == .on
        limitPopup?.isEnabled = sender.state == .on
    }

    @objc private func limitChanged(_ sender: NSPopUpButton) {
        Settings.memoryLimitGB = Settings.memoryLimitChoicesGB[sender.indexOfSelectedItem]
    }
}
