import AppKit

@MainActor
final class SettingsWindowController: NSWindowController {
    private let scrollbackPopup = NSPopUpButton()
    private let stalePopup = NSPopUpButton()

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 230),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Dork Settings"
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        self.init(window: window)
        buildContent()
    }

    private func buildContent() {
        for limit in Settings.ScrollbackLimit.allCases { scrollbackPopup.addItem(withTitle: limit.title) }
        scrollbackPopup.selectItem(at: Settings.ScrollbackLimit.allCases.firstIndex(of: Settings.scrollbackLimit) ?? 0)
        scrollbackPopup.target = self
        scrollbackPopup.action = #selector(scrollbackChanged)

        for hours in Settings.staleChoicesHours { stalePopup.addItem(withTitle: "\(hours) hours idle") }
        stalePopup.selectItem(at: Settings.staleChoicesHours.firstIndex(of: Settings.staleAfterHours) ?? 0)
        stalePopup.target = self
        stalePopup.action = #selector(staleChanged)

        let scrollbackHelp = Theme.label("Per tab. Applies to new tabs. Full Claude conversations are always in History.", size: 11, color: .secondaryLabelColor)
        let staleHelp = Theme.label("Sessions idle this long are flagged in Agents.", size: 11, color: .secondaryLabelColor)

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Scrollback limit:"), scrollbackPopup],
            [NSGridCell.emptyContentView, scrollbackHelp],
            [NSTextField(labelWithString: "Stale session after:"), stalePopup],
            [NSGridCell.emptyContentView, staleHelp],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.row(at: 2).topPadding = 14

        let root = NSView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            grid.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
        ])
        window?.contentView = root
    }

    @objc private func scrollbackChanged() {
        Settings.scrollbackLimit = Settings.ScrollbackLimit.allCases[scrollbackPopup.indexOfSelectedItem]
    }

    @objc private func staleChanged() {
        Settings.staleAfterHours = Settings.staleChoicesHours[stalePopup.indexOfSelectedItem]
    }
}
