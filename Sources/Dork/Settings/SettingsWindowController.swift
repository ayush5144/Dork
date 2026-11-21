import AppKit

/// Dork Settings (⌘,): General, Terminal and Claude, in the standard macOS toolbar style.
/// Each section is a list of headed groups; every setting reads as a plain sentence with a short
/// explanation under it.
@MainActor
final class SettingsWindowController: NSWindowController {
    convenience init() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        // The window title names the section you are in, like other Mac apps.
        tabs.canPropagateSelectedChildViewControllerTitle = true
        tabs.addTabViewItem(Self.item("General", symbol: "gearshape", controller: GeneralSettingsViewController()))
        tabs.addTabViewItem(Self.item("Appearance", symbol: "paintpalette", controller: AppearanceSettingsViewController()))
        tabs.addTabViewItem(Self.item("Terminal", symbol: "terminal", controller: TerminalSettingsViewController()))
        tabs.addTabViewItem(Self.item("Claude", symbol: "sparkles", controller: ClaudeSettingsViewController()))

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.appearance = NSAppearance(named: .darkAqua)
        window.toolbarStyle = .preference
        window.center()
        self.init(window: window)
    }

    private static func item(_ label: String, symbol: String, controller: NSViewController) -> NSTabViewItem {
        let item = NSTabViewItem(viewController: controller)
        controller.title = label
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        return item
    }
}

/// Shared layout: headed groups of rows. A row is "Label   [control]" with help text underneath.
@MainActor
class SettingsPane: NSViewController {
    private let stack = NSStackView()
    private static let labelWidth: CGFloat = 190
    private static let width: CGFloat = 580

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        let root = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -28),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -24),
            root.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        view = root
        build()
        // The window fits each section snugly and resizes when switching sections.
        preferredContentSize = NSSize(width: Self.width, height: stack.fittingSize.height + 44)
    }

    /// Subclasses add their groups and rows here.
    func build() {}

    /// A group heading, e.g. "When Dork opens".
    func addHeading(_ title: String) {
        if !stack.arrangedSubviews.isEmpty { stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!) }
        let label = NSTextField(labelWithString: title)
        label.font = Theme.font(13, .semibold)
        stack.addArrangedSubview(label)
        stack.setCustomSpacing(8, after: label)
    }

    /// "Label   [control]" with optional help text aligned under the control.
    func addRow(_ label: String, _ control: NSView, help: String? = nil) {
        let title = NSTextField(labelWithString: label)
        title.alignment = .right
        title.textColor = .labelColor
        title.translatesAutoresizingMaskIntoConstraints = false
        title.widthAnchor.constraint(equalToConstant: Self.labelWidth).isActive = true
        let row = NSStackView(views: [title, control])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 10
        stack.addArrangedSubview(row)
        if let help { addHelp(help) }
    }

    /// A control with no label of its own (a checkbox that reads as a sentence), aligned with the controls.
    func addControl(_ control: NSView, help: String? = nil) {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.widthAnchor.constraint(equalToConstant: Self.labelWidth).isActive = true
        let row = NSStackView(views: [spacer, control])
        row.orientation = .horizontal
        row.spacing = 10
        stack.addArrangedSubview(row)
        if let help { addHelp(help) }
    }

    private func addHelp(_ text: String) {
        let help = NSTextField(wrappingLabelWithString: text)
        help.font = Theme.font(11)
        help.textColor = .secondaryLabelColor
        help.preferredMaxLayoutWidth = Self.width - 56 - Self.labelWidth - 10
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.widthAnchor.constraint(equalToConstant: Self.labelWidth).isActive = true
        let row = NSStackView(views: [spacer, help])
        row.orientation = .horizontal
        row.spacing = 10
        stack.addArrangedSubview(row)
        stack.setCustomSpacing(12, after: row)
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
        addHeading("When Dork opens")
        let restore = popup(Settings.RestoreSessions.allCases.map(\.title),
                            selected: Settings.RestoreSessions.allCases.firstIndex(of: Settings.restoreSessions) ?? 0,
                            action: #selector(restoreChanged(_:)))
        addRow("Reopen Claude sessions:", restore,
               help: "For tabs that were running Claude when Dork quit. \"Ready to resume\" types the resume command so you can press Return for the ones you want, instead of loading every session into memory at once.")
    }

    @objc private func restoreChanged(_ sender: NSPopUpButton) {
        Settings.restoreSessions = Settings.RestoreSessions.allCases[sender.indexOfSelectedItem]
    }
}

@MainActor
final class AppearanceSettingsViewController: SettingsPane {
    private static let builtInFont = "JetBrains Mono (built in)"
    private var fonts: [String] = []

    override func build() {
        addHeading("Theme")
        let themes = popup(ThemePalette.all.map(\.name),
                           selected: ThemePalette.all.firstIndex { $0.id == Settings.themeID } ?? 0,
                           action: #selector(themeChanged(_:)))
        // A swatch of each theme's accent on its background, next to its name.
        for (item, theme) in zip(themes.itemArray, ThemePalette.all) { item.image = Self.swatch(theme) }
        addRow("Color theme:", themes,
               help: "Sidebar, tabs, panels, terminal colors and the Dock icon change together. Open terminals keep running.")

        addHeading("Terminal font")
        fonts = Self.monospacedFamilies()
        let family = popup([Self.builtInFont] + fonts,
                           selected: Settings.terminalFontFamily.flatMap { fonts.firstIndex(of: $0) }.map { $0 + 1 } ?? 0,
                           action: #selector(fontChanged(_:)))
        addRow("Font:", family)
        let size = popup(Settings.fontSizeChoices.map { "\($0) pt" },
                         selected: Settings.fontSizeChoices.firstIndex(of: Settings.terminalFontSize) ?? 0,
                         action: #selector(sizeChanged(_:)))
        addRow("Size:", size, help: "⌘+ and ⌘- still change the size in one tab for a while; this is the size every tab starts with.")
    }

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        Settings.themeID = ThemePalette.all[sender.indexOfSelectedItem].id
        Appearance.apply()
    }

    @objc private func fontChanged(_ sender: NSPopUpButton) {
        Settings.terminalFontFamily = sender.indexOfSelectedItem == 0 ? nil : fonts[sender.indexOfSelectedItem - 1]
        Appearance.apply()
    }

    @objc private func sizeChanged(_ sender: NSPopUpButton) {
        Settings.terminalFontSize = Settings.fontSizeChoices[sender.indexOfSelectedItem]
        Appearance.apply()
    }

    /// Installed fixed-width font families, by name.
    private static func monospacedFamilies() -> [String] {
        let manager = NSFontManager.shared
        let names = manager.availableFontNames(with: .fixedPitchFontMask) ?? []
        let families = Set(names.compactMap { NSFont(name: $0, size: 12)?.familyName })
        return families.filter { !$0.hasPrefix(".") }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private static func swatch(_ theme: ThemePalette) -> NSImage {
        NSImage(size: NSSize(width: 28, height: 14), flipped: false) { rect in
            Theme.rgb(theme.background).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).fill()
            Theme.rgb(theme.accent).setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.maxX - 12, y: 3, width: 8, height: 8)).fill()
            Theme.rgb(theme.text).setFill()
            NSBezierPath(roundedRect: NSRect(x: 4, y: 6, width: 10, height: 2), xRadius: 1, yRadius: 1).fill()
            Theme.rgb(theme.border).setStroke()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).stroke()
            return true
        }
    }
}

@MainActor
final class TerminalSettingsViewController: SettingsPane {
    override func build() {
        addHeading("Scrollback")
        let scrollback = popup(Settings.ScrollbackLimit.allCases.map(\.title),
                               selected: Settings.ScrollbackLimit.allCases.firstIndex(of: Settings.scrollbackLimit) ?? 0,
                               action: #selector(scrollbackChanged(_:)))
        addRow("History kept per tab:", scrollback,
               help: "How much output you can scroll back through in each tab. Applies to new tabs. Full Claude conversations are always available in History.")
    }

    @objc private func scrollbackChanged(_ sender: NSPopUpButton) {
        Settings.scrollbackLimit = Settings.ScrollbackLimit.allCases[sender.indexOfSelectedItem]
    }
}

@MainActor
final class ClaudeSettingsViewController: SettingsPane {
    private var limitPopup: NSPopUpButton?

    override func build() {
        addHeading("Status")
        let hooks = checkbox("Show exactly what Claude is doing and when it needs you", on: Settings.claudeHooksEnabled, action: #selector(hooksToggled(_:)))
        addControl(hooks, help: "When Claude starts in a Dork tab, Dork adds a few hooks for that run (\"claude --settings\"). Your own Claude settings are not changed. Applies to Claude sessions started after changing this. Off: Dork estimates state from terminal activity.")

        addHeading("Idle sessions")
        let stale = popup(Settings.staleChoicesHours.map { "\($0) hours idle" },
                          selected: Settings.staleChoicesHours.firstIndex(of: Settings.staleAfterHours) ?? 0,
                          action: #selector(staleChanged(_:)))
        addRow("Mark a session stale after:", stale,
               help: "Stale sessions are highlighted in Agents and can be closed together. Their conversations stay saved.")

        addHeading("Memory")
        let guardrail = checkbox("Warn me when Claude sessions use too much memory", on: Settings.memoryGuardrailEnabled, action: #selector(guardrailToggled(_:)))
        addControl(guardrail)
        let limit = popup(Settings.memoryLimitChoicesGB.map { "\($0) GB" },
                          selected: Settings.memoryLimitChoicesGB.firstIndex(of: Settings.memoryLimitGB) ?? 0,
                          action: #selector(limitChanged(_:)))
        limit.isEnabled = Settings.memoryGuardrailEnabled
        limitPopup = limit
        addRow("Warn above:", limit,
               help: "All Claude sessions on this Mac together, in Dork and other apps. Dork notifies you once when they pass this and offers to close stale ones.")

        addHeading("History")
        let autoClear = popup(Settings.historyAutoClearChoices.map(Self.autoClearTitle),
                              selected: Settings.historyAutoClearChoices.firstIndex(of: Settings.historyAutoClearDays) ?? 0,
                              action: #selector(autoClearChanged(_:)))
        addRow("Clear conversations:", autoClear,
               help: "Conversations not touched for this long move to the Trash, from every folder. Running ones are kept. To clear now, use the trash button in History. Claude Code also has its own cleanup (cleanupPeriodDays in its settings).")
    }

    private static func autoClearTitle(_ days: Int) -> String {
        switch days {
        case 0: "Never"
        case 365: "After 1 year"
        default: "After \(days) days"
        }
    }

    @objc private func autoClearChanged(_ sender: NSPopUpButton) {
        Settings.historyAutoClearDays = Settings.historyAutoClearChoices[sender.indexOfSelectedItem]
        HistoryCleaner.runAutomatic()
    }

    @objc private func hooksToggled(_ sender: NSButton) {
        Settings.claudeHooksEnabled = sender.state == .on
        try? ClaudeHooks.updateSettingsFile()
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
