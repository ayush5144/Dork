import AppKit

struct PaletteCommand {
    let title: String
    let shortcut: String
    let detail: String
    let run: @MainActor () -> Void

    init(_ title: String, _ shortcut: String, detail: String = "", run: @escaping @MainActor () -> Void) {
        self.title = title
        self.shortcut = shortcut
        self.detail = detail
        self.run = run
    }
}

/// ⇧⌘P: type to filter every command, workspace and tab; ↑↓ to move, Return to run, Esc to close.
@MainActor
final class CommandPaletteController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    private let panel: NSPanel
    private let field = NSTextField()
    private let table = NSTableView()
    private var all: [PaletteCommand] = []
    private var shown: [PaletteCommand] = []

    override init() {
        panel = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380), styleMask: [.borderless], backing: .buffered, defer: true)
        super.init()
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.delegate = self

        let background = FilledView(Theme.panel)
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.borderWidth = 1
        background.layer?.borderColor = Theme.border.cgColor
        background.layer?.masksToBounds = true

        field.placeholderString = "Search commands, workspaces and tabs"
        field.font = Theme.font(15)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = Theme.text
        field.delegate = self

        PanelStyle.style(table)
        table.rowHeight = 30
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(runClicked)
        table.selectionHighlightStyle = .regular
        let scroll = PanelStyle.scrollView(for: table)
        let divider = FilledView(Theme.border)

        for view in [field, divider, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(view)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: background.topAnchor, constant: 14),
            field.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
            divider.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -6),
        ])
        panel.contentView = background
    }

    func show(over window: NSWindow, commands: [PaletteCommand]) {
        all = commands
        field.stringValue = ""
        filter()
        let frame = window.frame
        panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - panel.frame.height - 90))
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    private func close() {
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        // Drop the commands: they reference tabs, and a closed tab must be freed (its shell ends then).
        all = []
        shown = []
        table.reloadData()
    }

    private func filter() {
        let words = field.stringValue.lowercased().split(separator: " ")
        shown = words.isEmpty ? all : all.filter { command in
            let haystack = (command.title + " " + command.detail).lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
        table.reloadData()
        if !shown.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
    }

    private func run(_ index: Int) {
        guard shown.indices.contains(index) else { return }
        let command = shown[index]
        close()
        command.run()
    }

    @objc private func runClicked() { run(table.clickedRow) }

    func controlTextDidChange(_ obj: Notification) { filter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            move(by: 1)
        case #selector(NSResponder.moveUp(_:)):
            move(by: -1)
        case #selector(NSResponder.insertNewline(_:)):
            run(table.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)):
            close()
        default:
            return false
        }
        return true
    }

    private func move(by offset: Int) {
        guard !shown.isEmpty else { return }
        let row = min(max(table.selectedRow + offset, 0), shown.count - 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ThemedRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let command = shown[row]
        let cell = NSView()
        let title = Theme.label(command.title, size: 13)
        let detail = Theme.label(command.detail, size: 11, color: Theme.faint)
        let shortcut = Theme.label(command.shortcut, size: 11.5, color: Theme.muted, mono: true)
        shortcut.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [title, detail, shortcut] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            detail.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 8),
            detail.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            shortcut.leadingAnchor.constraint(greaterThanOrEqualTo: detail.trailingAnchor, constant: 8),
            shortcut.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            shortcut.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

/// Borderless panels can't become key by default; the palette needs keyboard input.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
