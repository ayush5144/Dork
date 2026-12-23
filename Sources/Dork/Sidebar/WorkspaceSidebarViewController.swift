import AppKit

/// Left sidebar: workspaces, and a memory meter for all Claude sessions.
@MainActor
final class WorkspaceSidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    private let table = NSTableView()
    private static let dragType = NSPasteboard.PasteboardType("dev.dork.workspace-row")
    private let meter = MemoryMeterView()
    private let scroll = NSScrollView()
    /// Frosted glass under the memory meter: the workspace list scrolls beneath it, blurred.
    private let frost = NSVisualEffectView()
    /// Soft fade above the meter while there are more workspaces below.
    private let fade = FadeView(color: Theme.panel, direction: .up)
    // The frosted area at the bottom, top to bottom: the Local entry, the memory bars (foldable), and a
    // footer with the workspace options (left) and the chevron that folds the bars (right).
    private static let memoryHeight: CGFloat = MemoryMeterView.rowHeight * 2 + 4
    private static let localHeight: CGFloat = 34
    private static let footerHeight: CGFloat = 32
    private static var meterHeight: CGFloat {
        localHeight + footerHeight + (Settings.memoryBarsCollapsed ? 0 : memoryHeight)
    }
    private let localEntry = LocalEntryView()
    /// Shown while tabs are dragged over empty sidebar space: dropping there makes a new workspace.
    private let newWorkspaceDrop = DropPlaceholderView()
    private lazy var optionsButton = Theme.iconButton("pause.circle", tooltip: "Workspace options: pause all, resume all, new workspace…",
                                                      action: #selector(optionsClicked(_:)), target: self)
    private lazy var foldButton = Theme.iconButton("chevron.down", tooltip: "Hide Mac memory and Claude sessions",
                                                   action: #selector(toggleMemoryBars), target: self)
    private var frostHeight: NSLayoutConstraint?
    private var memoryBarsHeight: NSLayoutConstraint?
    private var isUpdatingSelection = false

    override func loadView() {
        let root = FilledView(Theme.panel)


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
        // Drag a card to reorder workspaces (the system drag; a gap shows where it will land).
        table.registerForDraggedTypes([Self.dragType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.draggingDestinationFeedbackStyle = .gap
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
        for view in [meter, localEntry, optionsButton, foldButton] as [NSView] {
            frost.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        let barsHeight = meter.heightAnchor.constraint(equalToConstant: Settings.memoryBarsCollapsed ? 0 : Self.memoryHeight)
        memoryBarsHeight = barsHeight
        meter.isHidden = Settings.memoryBarsCollapsed
        meter.wantsLayer = true
        meter.layer?.masksToBounds = true
        NSLayoutConstraint.activate([
            localEntry.topAnchor.constraint(equalTo: frost.topAnchor, constant: 4),
            localEntry.leadingAnchor.constraint(equalTo: frost.leadingAnchor, constant: 8),
            localEntry.trailingAnchor.constraint(equalTo: frost.trailingAnchor, constant: -8),
            localEntry.heightAnchor.constraint(equalToConstant: Self.localHeight - 6),
            meter.leadingAnchor.constraint(equalTo: frost.leadingAnchor),
            meter.trailingAnchor.constraint(equalTo: frost.trailingAnchor),
            meter.topAnchor.constraint(equalTo: localEntry.bottomAnchor, constant: 2),
            barsHeight,
            optionsButton.leadingAnchor.constraint(equalTo: frost.leadingAnchor, constant: 18),
            optionsButton.bottomAnchor.constraint(equalTo: frost.bottomAnchor, constant: -9),
            optionsButton.widthAnchor.constraint(equalToConstant: 20),
            optionsButton.heightAnchor.constraint(equalToConstant: 18),
            foldButton.trailingAnchor.constraint(equalTo: frost.trailingAnchor, constant: -18),
            foldButton.centerYAnchor.constraint(equalTo: optionsButton.centerYAnchor),
            foldButton.widthAnchor.constraint(equalToConstant: 20),
            foldButton.heightAnchor.constraint(equalToConstant: 18),
        ])
        updateFoldButton()

        meter.onClickSystem = { NSApp.sendAction(#selector(MainSplitViewController.showAllApps(_:)), to: nil, from: nil) }
        meter.onClickClaude = { NSApp.sendAction(#selector(MainSplitViewController.showAgents(_:)), to: nil, from: nil) }

        let header = Theme.label("WORKSPACES", size: 11, weight: .semibold, color: Theme.faint)
        newWorkspaceDrop.isHidden = true
        for view in [header, scroll, fade, frost, newWorkspaceDrop] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            // "WORKSPACES" heads the list; New Workspace is the + in the title bar.
            header.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            frost.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            frost.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            frost.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            fade.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            fade.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            fade.bottomAnchor.constraint(equalTo: frost.topAnchor),
            fade.heightAnchor.constraint(equalToConstant: 28),
        ])
        let height = frost.heightAnchor.constraint(equalToConstant: Self.meterHeight)
        height.isActive = true
        frostHeight = height
        view = root

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reload), name: WorkspaceStore.didChange, object: nil)
        center.addObserver(self, selector: #selector(reload), name: AgentMonitor.didUpdate, object: nil)
        center.addObserver(self, selector: #selector(updateLocal), name: LocalMonitor.didUpdate, object: nil)
        updateLocal()
    }

    @objc private func updateLocal() { localEntry.update(LocalMonitor.shared.snapshot, scanned: LocalMonitor.shared.hasScanned) }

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
            // Cards grow a line when a port appears.
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<workspaces.count))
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

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        let workspaces = WorkspaceStore.shared.workspaces
        return workspaces.indices.contains(row) ? WorkspaceRowView.height(for: workspaces[row]) : Theme.sidebarRowHeight
    }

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

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.dragType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingSource as? NSTableView === table else { return [] }
        if dropOperation == .on { tableView.setDropRow(row, dropOperation: .above) }
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let text = info.draggingPasteboard.string(forType: Self.dragType), let from = Int(text) else { return false }
        let to = row > from ? row - 1 : row
        guard to != from else { return false }
        WorkspaceStore.shared.moveWorkspace(from: from, to: to)
        return true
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
        let items = clickedWorkspace.map(workspaceMenuItems(for:)) ?? sidebarMenuItems()
        for item in items { menu.addItem(item) }
    }

    /// One workspace's options: the card's ⋯ button and right-click.
    func workspaceMenuItems(for workspace: Workspace) -> [NSMenuItem] {
        let split = parent as? MainSplitViewController
        var items: [NSMenuItem] = [
            ClosureMenuItem("New Tab Here") { WorkspaceStore.shared.addTab(to: workspace, cwd: workspace.folder) },
            ClosureMenuItem("Rename…") { split?.rename(workspace) },
            ClosureMenuItem("Reveal in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: workspace.folder) },
            .separator(),
        ]
        if workspace.isPaused {
            items.append(ClosureMenuItem("Resume Workspace") { WorkspaceStore.shared.resume(workspace) })
        } else if !workspace.tabs.isEmpty {
            let memory = workspace.memoryInUse
            items.append(ClosureMenuItem("Pause Workspace\(memory > 0 ? " (frees \(Format.memory(memory)))" : "")…") { split?.requestPause(workspace) })
        }
        items.append(ClosureMenuItem("Close Workspace…") { split?.requestClose(workspace) })
        return items
    }

    /// Options for all workspaces: the ⋯ next to "WORKSPACES", and right-click on empty space.
    func sidebarMenuItems() -> [NSMenuItem] {
        let split = parent as? MainSplitViewController
        let store = WorkspaceStore.shared
        let running = store.workspaces.filter { !$0.isPaused && !$0.tabs.isEmpty }
        let paused = store.workspaces.filter(\.isPaused)
        let pauseAll = ClosureMenuItem("Pause All Workspaces…") { split?.requestPauseAll() }
        pauseAll.isEnabled = !running.isEmpty
        let resumeAll = ClosureMenuItem("Resume All Workspaces") { for workspace in paused { store.resume(workspace) } }
        resumeAll.isEnabled = !paused.isEmpty
        let quit = ClosureMenuItem("Pause All and Quit") { NSApp.sendAction(#selector(AppDelegate.pauseAllAndQuit(_:)), to: nil, from: nil) }
        quit.keyEquivalent = "q"
        quit.keyEquivalentModifierMask = [.command, .option]
        return [
            ClosureMenuItem("New Workspace") { split?.newWorkspace(nil) },
            ClosureMenuItem("Open Folder as Workspace…") { split?.openFolderAsWorkspace(nil) },
            .separator(),
            pauseAll,
            resumeAll,
            .separator(),
            quit,
        ]
    }

    private func popUp(_ items: [NSMenuItem], under button: NSView) {
        let menu = NSMenu()
        for item in items { menu.addItem(item) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
    }

    // MARK: Dropping tabs on cards

    /// The workspace whose card is under a window point (a tab being dragged there).
    func workspace(atWindowPoint point: NSPoint) -> Workspace? {
        guard view.window != nil else { return nil }
        let local = table.convert(point, from: nil)
        guard table.visibleRect.contains(local) else { return nil }
        let row = table.row(at: local)
        let workspaces = WorkspaceStore.shared.workspaces
        return workspaces.indices.contains(row) ? workspaces[row] : nil
    }

    /// Over the sidebar's list but not on a card (below the cards, or between them): a new workspace.
    func isNewWorkspaceDrop(atWindowPoint point: NSPoint) -> Bool {
        guard view.window != nil, workspace(atWindowPoint: point) == nil else { return false }
        let local = view.convert(point, from: nil)
        let list = scroll.frame
        // Not over the frosted bottom area (Local, memory bars, footer).
        let listArea = NSRect(x: list.minX, y: frost.frame.maxY, width: list.width, height: max(0, list.maxY - frost.frame.maxY))
        return listArea.contains(local)
    }

    /// Highlights the card dragged tabs would land on, or the "new workspace" spot (nil: none).
    func highlightDropTarget(at point: NSPoint?, count: Int = 1) {
        let isNew = point.map(isNewWorkspaceDrop(atWindowPoint:)) ?? false
        newWorkspaceDrop.isHidden = !isNew
        if isNew {
            newWorkspaceDrop.title = count > 1 ? "New workspace with \(count) tabs" : "New workspace with this tab"
            placeNewWorkspaceDrop()
        }
        let target = point.flatMap(workspace(atWindowPoint:))
        let workspaces = WorkspaceStore.shared.workspaces
        table.enumerateAvailableRowViews { _, row in
            let isTarget = workspaces.indices.contains(row) && workspaces[row] === target && target !== WorkspaceStore.shared.activeWorkspace
            (self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? WorkspaceRowView)?.isDropTarget = isTarget
        }
    }

    /// Right under the last card (or just above the bottom area when the list is long).
    private func placeNewWorkspaceDrop() {
        newWorkspaceDrop.translatesAutoresizingMaskIntoConstraints = true
        let rows = table.numberOfRows
        var top: CGFloat
        if rows > 0 {
            let last = table.convert(table.rect(ofRow: rows - 1), to: view)
            top = last.minY - 6
        } else {
            top = scroll.frame.maxY - 6
        }
        let height: CGFloat = 46
        top = max(top, frost.frame.maxY + height + 4)
        newWorkspaceDrop.frame = NSRect(x: 10, y: top - height, width: view.bounds.width - 20, height: height)
    }

    /// The bottom-left button: options for all workspaces, opening upwards.
    @objc private func optionsClicked(_ sender: NSButton) {
        let menu = NSMenu()
        for item in sidebarMenuItems() { menu.addItem(item) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: sender)
    }

    /// The chevron: fold the Mac memory and Claude sessions bars away, or bring them back (remembered).
    @objc func toggleMemoryBars() {
        Settings.memoryBarsCollapsed.toggle()
        let collapsed = Settings.memoryBarsCollapsed
        if !collapsed { meter.isHidden = false }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.allowsImplicitAnimation = true
            memoryBarsHeight?.constant = collapsed ? 0 : Self.memoryHeight
            frostHeight?.constant = Self.meterHeight
            view.layoutSubtreeIfNeeded()
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { if Settings.memoryBarsCollapsed { self?.meter.isHidden = true } }
        })
        scroll.contentInsets.bottom = Self.meterHeight + 6
        scroll.scrollerInsets.bottom = Self.meterHeight
        updateFoldButton()
        updateFade()
    }

    private func updateFoldButton() {
        let collapsed = Settings.memoryBarsCollapsed
        foldButton.image = NSImage(systemSymbolName: collapsed ? "chevron.up" : "chevron.down",
                                   accessibilityDescription: collapsed ? "Show memory" : "Hide memory")
        foldButton.toolTip = collapsed ? "Show Mac memory and Claude sessions" : "Hide Mac memory and Claude sessions"
    }

    #if DEBUG
    var testMemoryBarsVisible: Bool { !meter.isHidden && (memoryBarsHeight?.constant ?? 0) > 0 }
    var testBottomAreaHeight: CGFloat { frostHeight?.constant ?? 0 }
    var testNewWorkspaceDropVisible: Bool { !newWorkspaceDrop.isHidden }
    /// A window point in empty list space, just under the last card.
    var testEmptySpacePoint: NSPoint {
        let rows = table.numberOfRows
        let last = rows > 0 ? table.convert(table.rect(ofRow: rows - 1), to: view) : NSRect(x: 0, y: scroll.frame.maxY, width: view.bounds.width, height: 0)
        return view.convert(NSPoint(x: view.bounds.midX, y: last.minY - 30), to: nil)
    }
    func testCardPoint(_ workspace: Workspace) -> NSPoint? {
        guard let row = WorkspaceStore.shared.workspaces.firstIndex(where: { $0 === workspace }) else { return nil }
        let rect = table.rect(ofRow: row)
        return table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    }
    #endif

    @objc private func renameClicked() {
        guard let workspace = clickedWorkspace ?? WorkspaceStore.shared.activeWorkspace else { return }
        (parent as? MainSplitViewController)?.rename(workspace)
    }
}

/// One workspace card. The name is the user's; everything under it is live:
///
///     ● Dork                              ×
///       Claude is waiting for your input
///       main* · ~/dev/dork
///       2 tabs · 450 MB · 1 stale
///       :3000  :5173
@MainActor
final class WorkspaceRowView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("WorkspaceRow")

    /// Card height: four lines, plus one when there are port links.
    static func height(for workspace: Workspace) -> CGFloat {
        ports(for: workspace).isEmpty ? 84 : 104
    }

    private let dot = StatusDot()
    private let name = Theme.label("", size: 13, weight: .semibold)
    private let shortcut = Theme.label("", size: 11, color: Theme.faint, mono: true)
    private let status = Theme.label("", size: 11.5)
    private let location = Theme.label("", size: 11, color: Theme.muted, mono: true)
    private let meta = Theme.label("", size: 11, color: Theme.faint)
    private let portLinks = NSStackView()
    private let closeButton = Theme.iconButton("xmark", tooltip: "Close Workspace (⇧⌘W)", action: #selector(closeClicked), target: nil)
    private var active = false
    private var hovered = false { didSet { updateHover() } }
    /// A dragged tab would land here: an accent outline.
    var isDropTarget = false {
        didSet {
            guard isDropTarget != oldValue else { return }
            layer?.borderWidth = isDropTarget ? 2 : (active ? 1 : 0)
            layer?.borderColor = (isDropTarget ? Theme.accent : Theme.accent.withAlphaComponent(0.35)).cgColor
        }
    }

    private var tracking: NSTrackingArea?
    var onClose: (() -> Void)?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        wantsLayer = true
        layer?.cornerRadius = Theme.cornerRadius
        closeButton.target = self
        closeButton.isHidden = true
        portLinks.orientation = .horizontal
        portLinks.spacing = 8
        let lines = NSStackView(views: [status, location, meta, portLinks])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = 2
        lines.detachesHiddenViews = true
        for view in [dot, name, shortcut, closeButton, lines] as [NSView] {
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
            name.trailingAnchor.constraint(lessThanOrEqualTo: shortcut.leadingAnchor, constant: -6),
            name.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -4),
            shortcut.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            shortcut.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            // The × takes the shortcut's place on the open workspace and while hovered.
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            closeButton.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),
            lines.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            lines.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            lines.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 3),
        ])
        shortcut.setContentCompressionResistancePriority(.required, for: .horizontal)
        for label in [status, location, meta] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ workspace: Workspace, index: Int, active: Bool) {
        self.active = active
        let state = workspace.agentState
        dot.color = Theme.color(for: state)
        name.stringValue = workspace.displayName
        shortcut.stringValue = index < 9 && WorkspaceStore.shared.workspaces.count > 1 ? "⌃\(index + 1)" : ""

        let (statusText, statusColor) = Self.status(for: workspace, state: state)
        status.stringValue = statusText
        status.textColor = statusColor
        dot.hollow = workspace.isPaused
        alphaValue = workspace.isPaused ? 0.72 : 1

        // Where the workspace is now: its active tab's folder, with the git branch when it is a repository.
        let directory = workspace.activeTab?.cwd ?? workspace.folder
        let branch = AgentMonitor.shared.gitByDirectory[directory]?.label
        location.stringValue = [branch, Format.path(directory)].compactMap { $0 }.joined(separator: " · ")
        location.toolTip = directory

        let tabCount = workspace.paused?.tabCount ?? workspace.tabs.count
        var parts = [tabCount == 1 ? "1 tab" : "\(tabCount) tabs"]
        if let paused = workspace.paused, paused.freedMemory > 0 { parts.append("freed \(Format.memory(paused.freedMemory))") }
        let memory = workspace.agentMemory
        if memory > 0 { parts.append(Format.memory(memory)) }
        let stale = workspace.staleCount
        if stale > 0 { parts.append("\(stale) stale") }
        meta.stringValue = parts.joined(separator: " · ")

        for view in portLinks.arrangedSubviews { portLinks.removeView(view) }
        let ports = Self.ports(for: workspace)
        for port in ports.prefix(5) {
            let link = ClosureButton(title: ":\(port)") {
                if let url = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(url) }
            }
            link.isBordered = false
            link.attributedTitle = NSAttributedString(string: ":\(port)", attributes: [
                .font: Theme.mono(11), .foregroundColor: Theme.accent, .underlineStyle: NSUnderlineStyle.single.rawValue,
            ])
            link.toolTip = "Open http://localhost:\(port)"
            portLinks.addArrangedSubview(link)
        }
        portLinks.isHidden = ports.isEmpty

        toolTip = nil
        setAccessibilityLabel("Workspace \(workspace.displayName), \(statusText), \(location.stringValue)")
        layer?.backgroundColor = active ? Theme.accentFill.cgColor : NSColor.clear.cgColor
        layer?.borderWidth = active ? 1 : 0
        layer?.borderColor = Theme.accent.withAlphaComponent(0.35).cgColor
        updateHover()
    }

    /// One plain sentence about what is happening in the workspace.
    private static func status(for workspace: Workspace, state: AgentState) -> (String, NSColor) {
        if let paused = workspace.paused {
            return ("Paused \(Format.date(paused.pausedAt))", Theme.muted)
        }
        let activity = workspace.claudeActivity
        switch state {
        case .needsYou: return (activity ?? "Claude is waiting for your input", Theme.needsYou)
        case .working: return (activity.map { "Claude · \($0)" } ?? "Claude is working", Theme.working)
        case .stale: return ("Claude is idle · stale", Theme.working)
        case .idle: return ("Claude is idle", Theme.muted)
        case .shell:
            if let busy = workspace.tabs.first(where: { $0.needsConfirmBeforeClosing }) {
                return ("Running \(busy.displayTitle)", Theme.muted)
            }
            return ("Ready", Theme.faint)
        }
    }

    static func ports(for workspace: Workspace) -> [Int] {
        Array(Set(workspace.tabs.flatMap { AgentMonitor.shared.portsByTab[$0.id] ?? [] })).sorted()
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

/// A dashed "New workspace" box: where dragged tabs make a new workspace.
@MainActor
final class DropPlaceholderView: NSView {
    private let label = Theme.label("", size: 12, weight: .medium, color: Theme.accent)
    var title: String { get { label.stringValue } set { label.stringValue = "＋ " + newValue } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: centerXAnchor), label.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: Theme.cornerRadius, yRadius: Theme.cornerRadius)
        Theme.accentFill.setFill()
        path.fill()
        Theme.accent.setStroke()
        path.lineWidth = 1.5
        path.setLineDash([5, 4], count: 2, phase: 0)
        path.stroke()
    }
}

/// The sidebar's way into Local: "Local · 2 dev servers · 1 database · 3 containers". Click opens it.
@MainActor
final class LocalEntryView: NSView {
    private let icon = NSImageView()
    private let title = Theme.label("Local", size: 12, weight: .semibold)
    private let detail = Theme.label("", size: 11, color: Theme.muted)
    private var hovered = false { didSet { layer?.backgroundColor = (hovered ? Theme.panelRaised : .clear).cgColor } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Theme.cornerRadius
        icon.image = NSImage(systemSymbolName: "server.rack", accessibilityDescription: nil)
        icon.contentTintColor = Theme.accent
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [icon, title, detail] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            detail.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 8),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            detail.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        toolTip = "Servers, databases and Docker running on this Mac (⇧⌘L)"
        setAccessibilityRole(.button)
        setAccessibilityLabel("Local")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func update(_ snapshot: LocalSnapshot, scanned: Bool) {
        var parts: [String] = []
        if snapshot.devCount > 0 { parts.append("\(snapshot.devCount) server\(snapshot.devCount == 1 ? "" : "s")") }
        if snapshot.databaseCount > 0 { parts.append("\(snapshot.databaseCount) db") }
        if snapshot.dockerCount > 0 { parts.append("\(snapshot.dockerCount) docker") }
        detail.stringValue = scanned ? (parts.isEmpty ? "nothing running" : parts.joined(separator: " · ")) : ""
        let forgotten = snapshot.servers.contains(where: \.looksForgotten)
        detail.textColor = forgotten ? Theme.working : Theme.muted
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseUp(with event: NSEvent) {
        NSApp.sendAction(#selector(MainSplitViewController.showLocal(_:)), to: nil, from: self)
    }
}

/// Two stat bars at the bottom of the sidebar:
///
///     Mac memory        10.7 / 16.0 GB      ← colored by macOS memory pressure; click: All apps
///     ▓▓▓▓▓▓▓▓▓▓░░░░░
///     Swap 5.2 GB · pressure normal
///     Claude sessions    1.9 GB             ← stale part in amber; click: Claude sessions
///     ▓▓░░░░░░░░░░░░░
///     5 running · 1.0 GB stale
@MainActor
final class MemoryMeterView: NSView {
    var onClickSystem: (() -> Void)?
    var onClickClaude: (() -> Void)?

    private let systemTitle = Theme.label("Mac memory", size: 12, color: Theme.muted)
    private let systemValue = Theme.label("", size: 12, weight: .semibold)
    private let systemDetail = Theme.label("", size: 11, color: Theme.faint)
    private let claudeTitle = Theme.label("Claude sessions", size: 12, color: Theme.muted)
    private let claudeValue = Theme.label("", size: 12, weight: .semibold)
    private let claudeDetail = Theme.label("", size: 11, color: Theme.faint)
    private var systemFraction: CGFloat = 0
    private var systemColor = Theme.accent
    private var activeFraction: CGFloat = 0
    private var staleFraction: CGFloat = 0
    private var claudeColor = Theme.accent

    /// Height of each half; the system half is on top.
    static let rowHeight: CGFloat = 60

    override init(frame: NSRect) {
        super.init(frame: frame)
        for view in [systemTitle, systemValue, systemDetail, claudeTitle, claudeValue, claudeDetail] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for value in [systemValue, claudeValue] { value.setContentCompressionResistancePriority(.required, for: .horizontal) }
        NSLayoutConstraint.activate([
            systemTitle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            systemTitle.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            systemValue.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            systemValue.centerYAnchor.constraint(equalTo: systemTitle.centerYAnchor),
            systemTitle.trailingAnchor.constraint(lessThanOrEqualTo: systemValue.leadingAnchor, constant: -8),
            systemDetail.leadingAnchor.constraint(equalTo: systemTitle.leadingAnchor),
            systemDetail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            systemDetail.topAnchor.constraint(equalTo: systemTitle.bottomAnchor, constant: 17),
            claudeTitle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            claudeTitle.topAnchor.constraint(equalTo: topAnchor, constant: Self.rowHeight + 6),
            claudeValue.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            claudeValue.centerYAnchor.constraint(equalTo: claudeTitle.centerYAnchor),
            claudeTitle.trailingAnchor.constraint(lessThanOrEqualTo: claudeValue.leadingAnchor, constant: -8),
            claudeDetail.leadingAnchor.constraint(equalTo: claudeTitle.leadingAnchor),
            claudeDetail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            claudeDetail.topAnchor.constraint(equalTo: claudeTitle.bottomAnchor, constant: 17),
        ])
        toolTip = "Click Mac memory for every app's memory, Claude sessions for your sessions"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func update() {
        let monitor = AgentMonitor.shared
        let ram = Double(ProcessInfo.processInfo.physicalMemory)

        if let system = monitor.systemMemory {
            systemFraction = CGFloat(Double(system.used) / Double(max(system.total, 1)))
            systemValue.stringValue = "\(Format.memory(system.used)) / \(Format.memory(system.total))"
            let pressure: String
            switch system.pressure {
            case .normal: pressure = "pressure normal"; systemColor = Theme.accent
            case .warning: pressure = "pressure high"; systemColor = Theme.working
            case .critical: pressure = "pressure critical"; systemColor = Theme.needsYou
            }
            systemDetail.stringValue = (system.swapUsed > 0 ? "Swap \(Format.memory(system.swapUsed)) · " : "") + pressure
            systemDetail.textColor = system.pressure == .normal ? Theme.faint : systemColor
        }

        let all = monitor.totalMemory
        let stale = monitor.staleSessions.reduce(0) { $0 + $1.memory }
        activeFraction = CGFloat(Double(all - stale) / ram)
        staleFraction = CGFloat(Double(stale) / ram)
        claudeValue.stringValue = Format.memory(all)
        let count = monitor.sessions.count
        claudeDetail.stringValue = count == 0 ? "None running" : "\(count) running" + (stale > 0 ? " · \(Format.memory(stale)) stale" : "")
        claudeDetail.textColor = stale > 0 ? Theme.working : Theme.faint
        claudeColor = Theme.accent
        if monitor.isOverMemoryLimit {
            claudeDetail.stringValue = "Over your \(Settings.memoryLimitGB) GB limit · \(count) running"
            claudeDetail.textColor = Theme.needsYou
            claudeColor = Theme.needsYou
        }
        claudeValue.textColor = monitor.isOverMemoryLimit ? Theme.needsYou : Theme.text
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        func track(_ y: CGFloat) -> NSRect { NSRect(x: 16, y: y, width: bounds.width - 32, height: 5) }
        func pill(_ rect: NSRect) -> NSBezierPath { NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2) }

        // Mac memory: a rounded fill, both ends round.
        let systemBar = track(32)
        Theme.track.setFill()
        pill(systemBar).fill()
        let systemWidth = systemBar.width * min(1, systemFraction)
        if systemWidth > 0 {
            systemColor.setFill()
            pill(NSRect(x: systemBar.minX, y: systemBar.minY, width: max(systemWidth, systemBar.height), height: systemBar.height)).fill()
        }

        // Claude sessions: active then stale, drawn inside one rounded shape so both outer ends are round.
        let claudeBar = track(Self.rowHeight + 28)
        Theme.track.setFill()
        pill(claudeBar).fill()
        let activeWidth = claudeBar.width * min(1, activeFraction)
        let staleWidth = min(claudeBar.width - activeWidth, claudeBar.width * staleFraction)
        let filled = activeWidth + staleWidth
        if filled > 0 {
            NSGraphicsContext.saveGraphicsState()
            pill(NSRect(x: claudeBar.minX, y: claudeBar.minY, width: max(filled, claudeBar.height), height: claudeBar.height)).addClip()
            claudeColor.setFill()
            NSRect(x: claudeBar.minX, y: claudeBar.minY, width: max(activeWidth, staleWidth > 0 ? 0 : claudeBar.height), height: claudeBar.height).fill()
            Theme.working.setFill()
            NSRect(x: claudeBar.minX + activeWidth, y: claudeBar.minY, width: max(staleWidth, 0), height: claudeBar.height).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        point.y < Self.rowHeight ? onClickSystem?() : onClickClaude?()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
