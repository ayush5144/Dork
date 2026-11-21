import AppKit

/// Left sidebar: workspaces, and a memory meter for all Claude sessions.
@MainActor
final class WorkspaceSidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    private let table = NSTableView()
    private let meter = MemoryMeterView()
    private let scroll = NSScrollView()
    /// Frosted glass under the memory meter: the workspace list scrolls beneath it, blurred.
    private let frost = NSVisualEffectView()
    /// Soft fade above the meter while there are more workspaces below.
    private let fade = FadeView(color: Theme.panel, direction: .up)
    private static let meterHeight: CGFloat = 64
    private var isUpdatingSelection = false

    override func loadView() {
        let root = FilledView(Theme.panel)

        let header = Theme.label("WORKSPACES", size: 11, weight: .semibold, color: Theme.faint)
        let addButton = Theme.iconButton("plus", tooltip: "New Workspace (⌘N)", action: #selector(MainSplitViewController.newWorkspace(_:)), target: nil)

        let column = NSTableColumn(identifier: .init("workspace"))
        table.addTableColumn(column)
        table.headerView = nil
        // Plain style: no automatic side insets, so rows span the sidebar.
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = Theme.sidebarRowHeight
        table.intercellSpacing = NSSize(width: 0, height: 4)
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(renameClicked)
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .none
        // The list runs under the frosted meter; the inset lets its last row scroll fully clear of it.
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: Self.meterHeight + 6, right: 0)
        scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: Self.meterHeight, right: 0)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateFade), name: NSView.boundsDidChangeNotification, object: scroll.contentView)

        frost.material = .hudWindow
        frost.blendingMode = .withinWindow
        frost.state = .active
        let tint = FilledView(Theme.panel.withAlphaComponent(0.82))
        frost.addSubview(tint)
        tint.pin(to: frost)
        frost.addSubview(meter)
        meter.pin(to: frost)

        meter.onClick = { NSApp.sendAction(#selector(MainSplitViewController.showAgents(_:)), to: nil, from: nil) }

        for view in [header, addButton, scroll, fade, frost] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            addButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            addButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            addButton.widthAnchor.constraint(equalToConstant: 22),
            header.trailingAnchor.constraint(lessThanOrEqualTo: addButton.leadingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            frost.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            frost.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            frost.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            frost.heightAnchor.constraint(equalToConstant: Self.meterHeight),
            fade.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            fade.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            fade.bottomAnchor.constraint(equalTo: frost.topAnchor),
            fade.heightAnchor.constraint(equalToConstant: 28),
        ])
        view = root

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reload), name: WorkspaceStore.didChange, object: nil)
        center.addObserver(self, selector: #selector(reload), name: AgentMonitor.didUpdate, object: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reload()
    }

    @objc private func reload() {
        let workspaces = WorkspaceStore.shared.workspaces
        if table.numberOfRows == workspaces.count {
            // Update rows in place: no flicker, scroll position kept. (Row count unchanged, so the
            // ⌃ hints' visibility is unchanged too.)
            for (row, workspace) in workspaces.enumerated() {
                (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? WorkspaceRowView)?.configure(workspace, index: row, active: isActive(workspace))
            }
        } else {
            table.reloadData()
        }
        meter.update()
        updateFade()
    }

    /// The fade shows only while more workspaces are hidden below the meter.
    @objc private func updateFade() {
        let visibleBottom = scroll.contentView.bounds.maxY - scroll.contentInsets.bottom
        let moreBelow = table.bounds.height - visibleBottom > 4
        fade.animator().alphaValue = moreBelow ? 1 : 0
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateFade()
    }

    private func isActive(_ workspace: Workspace) -> Bool { workspace.id == WorkspaceStore.shared.activeWorkspace?.id }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { WorkspaceStore.shared.workspaces.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let view = tableView.makeView(withIdentifier: WorkspaceRowView.identifier, owner: self) as? WorkspaceRowView ?? WorkspaceRowView()
        let workspace = WorkspaceStore.shared.workspaces[row]
        view.onClose = { [weak self, weak workspace] in
            guard let workspace else { return }
            (self?.parent as? MainSplitViewController)?.requestClose(workspace)
        }
        view.configure(workspace, index: row, active: isActive(workspace))
        return view
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        let workspaces = WorkspaceStore.shared.workspaces
        if workspaces.indices.contains(row) { WorkspaceStore.shared.select(workspaces[row]) }
        return false
    }

    // MARK: Context menu

    private var clickedWorkspace: Workspace? {
        let row = table.clickedRow
        let workspaces = WorkspaceStore.shared.workspaces
        return workspaces.indices.contains(row) ? workspaces[row] : nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard clickedWorkspace != nil else {
            menu.addItem(withTitle: "New Workspace", action: #selector(MainSplitViewController.newWorkspace(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Open Folder as Workspace…", action: #selector(MainSplitViewController.openFolderAsWorkspace(_:)), keyEquivalent: "")
            return
        }
        menu.addItem(withTitle: "New Tab Here", action: #selector(newTabClicked), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Rename…", action: #selector(renameClicked), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Reveal in Finder", action: #selector(revealClicked), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Close Workspace", action: #selector(closeClicked), keyEquivalent: "").target = self
    }

    @objc private func newTabClicked() {
        guard let workspace = clickedWorkspace else { return }
        WorkspaceStore.shared.addTab(to: workspace, cwd: workspace.folder)
    }

    @objc private func renameClicked() {
        guard let workspace = clickedWorkspace ?? WorkspaceStore.shared.activeWorkspace else { return }
        (parent as? MainSplitViewController)?.rename(workspace)
    }

    @objc private func revealClicked() {
        guard let workspace = clickedWorkspace else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: workspace.folder)
    }

    @objc private func closeClicked() {
        guard let workspace = clickedWorkspace else { return }
        (parent as? MainSplitViewController)?.requestClose(workspace)
    }
}

/// One workspace row: state dot, name, shortcut, state · tabs · memory · stale, folder.
@MainActor
final class WorkspaceRowView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("WorkspaceRow")

    private let dot = StatusDot()
    private let name = Theme.label("", size: 13, weight: .semibold)
    private let shortcut = Theme.label("", size: 11, color: Theme.faint, mono: true)
    private let meta = Theme.label("", size: 11.5, color: Theme.muted)
    private let path = Theme.label("", size: 11, color: Theme.faint, mono: true)
    private let closeButton = Theme.iconButton("xmark", tooltip: "Close Workspace (⇧⌘W)", action: #selector(closeClicked), target: nil)
    private var active = false
    private var hovered = false { didSet { updateHover() } }
    private var tracking: NSTrackingArea?
    var onClose: (() -> Void)?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        wantsLayer = true
        layer?.cornerRadius = Theme.cornerRadius
        closeButton.target = self
        closeButton.isHidden = true
        for view in [dot, name, shortcut, meta, path, closeButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            dot.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            name.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            name.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            shortcut.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 6),
            shortcut.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            shortcut.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            // The × takes the shortcut's place while the pointer is over the card.
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            closeButton.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),
            meta.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            meta.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            meta.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 2),
            path.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            path.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            path.topAnchor.constraint(equalTo: meta.bottomAnchor, constant: 1),
        ])
        shortcut.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ workspace: Workspace, index: Int, active: Bool) {
        self.active = active
        let state = workspace.agentState
        dot.color = Theme.color(for: state)
        name.stringValue = workspace.name
        // The ⌃1–⌃9 hint only matters when there is more than one workspace to switch between.
        shortcut.stringValue = index < 9 && WorkspaceStore.shared.workspaces.count > 1 ? "⌃\(index + 1)" : ""

        var parts: [String] = []
        if state != .shell { parts.append(state.label) }
        parts.append(workspace.tabs.count == 1 ? "1 tab" : "\(workspace.tabs.count) tabs")
        let memory = workspace.agentMemory
        if memory > 0 { parts.append(Format.memory(memory)) }
        let stale = workspace.staleCount
        if stale > 0 { parts.append("\(stale) stale") }
        meta.stringValue = parts.joined(separator: " · ")
        meta.textColor = state == .needsYou ? Theme.needsYou : (state == .working ? Theme.working : Theme.muted)

        path.stringValue = Format.path(workspace.folder)
        toolTip = workspace.folder
        setAccessibilityLabel("Workspace \(workspace.name), \(meta.stringValue)")
        layer?.backgroundColor = active ? Theme.accentFill.cgColor : NSColor.clear.cgColor
        layer?.borderWidth = active ? 1 : 0
        layer?.borderColor = Theme.accent.withAlphaComponent(0.35).cgColor
        updateHover()
    }

    /// Like tabs: × on the open workspace, and on others only while hovered (replacing the ⌃ hint).
    private func updateHover() {
        let showsClose = hovered || active
        closeButton.isHidden = !showsClose
        shortcut.alphaValue = showsClose ? 0 : 1
        if !active { layer?.backgroundColor = (hovered ? Theme.panelRaised : NSColor.clear).cgColor }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    @objc private func closeClicked() { onClose?() }
}

/// "Claude sessions: 2.8 GB / 16 GB" with stale memory shown separately. Click opens Agents.
@MainActor
final class MemoryMeterView: NSView {
    var onClick: (() -> Void)?

    private let title = Theme.label("Claude sessions", size: 12, color: Theme.muted)
    private let total = Theme.label("", size: 12, weight: .semibold)
    private let detail = Theme.label("", size: 11, color: Theme.faint)
    private var activeFraction: CGFloat = 0
    private var staleFraction: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        for view in [title, total, detail] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        total.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            total.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            total.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: total.leadingAnchor, constant: -8),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            detail.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        toolTip = "Open Agents (⌘⇧A)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func update() {
        let monitor = AgentMonitor.shared
        let ram = Double(ProcessInfo.processInfo.physicalMemory)
        let all = monitor.totalMemory
        let stale = monitor.staleSessions.reduce(0) { $0 + $1.memory }
        activeFraction = CGFloat(Double(all - stale) / ram)
        staleFraction = CGFloat(Double(stale) / ram)
        total.stringValue = "\(Format.memory(all)) / \(Format.memory(UInt64(ram)))"
        let count = monitor.sessions.count
        detail.stringValue = count == 0 ? "None running" : "\(count) running" + (stale > 0 ? " · \(Format.memory(stale)) stale" : "")
        detail.textColor = stale > 0 ? Theme.working : Theme.faint
        if monitor.isOverMemoryLimit {
            detail.stringValue = "Over your \(Settings.memoryLimitGB) GB limit · \(count) running"
            detail.textColor = Theme.needsYou
        }
        total.textColor = monitor.isOverMemoryLimit ? Theme.needsYou : Theme.text
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let bar = NSRect(x: 16, y: 24, width: bounds.width - 32, height: 5)
        NSColor(white: 1, alpha: 0.07).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 2.5, yRadius: 2.5).fill()
        let activeWidth = bar.width * min(1, activeFraction)
        let staleWidth = min(bar.width - activeWidth, bar.width * staleFraction)
        Theme.accent.setFill()
        NSRect(x: bar.minX, y: bar.minY, width: activeWidth, height: bar.height).fill()
        Theme.working.setFill()
        NSRect(x: bar.minX + activeWidth, y: bar.minY, width: staleWidth, height: bar.height).fill()
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
