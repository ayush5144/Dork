import AppKit

/// Three panes (workspace sidebar | tabs + terminal | right panel) and every window-level command.
/// Menus, shortcuts and the command palette all call the actions here, so they behave the same.
@MainActor
final class MainSplitViewController: NSSplitViewController, NSMenuItemValidation {
    private(set) var sidebar = WorkspaceSidebarViewController()
    private(set) var terminalArea = TerminalAreaViewController()
    private(set) var rightPanel = RightPanelViewController()
    // Plain items on purpose: the system sidebar/inspector styles add their own materials and
    // title-bar behavior on macOS 26, which painted over Dork's colors and hid controls.
    private lazy var sidebarItem = NSSplitViewItem(viewController: sidebar)
    private lazy var centerItem = NSSplitViewItem(viewController: terminalArea)
    private lazy var rightItem = NSSplitViewItem(viewController: rightPanel)
    private lazy var palette = CommandPaletteController()

    override func viewDidLoad() {
        super.viewDidLoad()
        sidebarItem.minimumThickness = 220
        sidebarItem.maximumThickness = 420
        sidebarItem.canCollapse = true
        centerItem.minimumThickness = 420
        rightItem.minimumThickness = 280
        rightItem.maximumThickness = 560
        rightItem.canCollapse = true
        // Side panels keep their width when the window resizes; the terminal takes the change.
        sidebarItem.holdingPriority = NSLayoutConstraint.Priority(260)
        rightItem.holdingPriority = NSLayoutConstraint.Priority(260)
        centerItem.holdingPriority = NSLayoutConstraint.Priority(240)
        splitView.dividerStyle = .thin
        addSplitViewItem(sidebarItem)
        addSplitViewItem(centerItem)
        addSplitViewItem(rightItem)
        // A new name so the wider defaults apply once over earlier saved widths.
        let autosaveName = "DorkSplit"
        needsDefaultWidths = UserDefaults.standard.object(forKey: "NSSplitView Subview Frames \(autosaveName)") == nil
        splitView.autosaveName = autosaveName
    }

    static let defaultSidebarWidth: CGFloat = 260
    static let defaultRightPanelWidth: CGFloat = 300
    private var needsDefaultWidths = false

    /// First launch (or no saved widths): sidebar 260 pt, right panel 300 pt. After that, the user's drags are kept.
    override func viewDidAppear() {
        super.viewDidAppear()
        guard needsDefaultWidths else { return }
        needsDefaultWidths = false
        splitView.layoutSubtreeIfNeeded()
        splitView.setPosition(Self.defaultSidebarWidth, ofDividerAt: 0)
        splitView.setPosition(splitView.bounds.width - Self.defaultRightPanelWidth - splitView.dividerThickness, ofDividerAt: 1)
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        if !sidebarItem.isCollapsed {
            terminalArea.setPreferredTabWidth(sidebar.view.frame.width - 16)
        }
    }

    // MARK: Tabs

    @objc func newTab(_ sender: Any?) { WorkspaceStore.shared.addTab() }

    @objc func newClaudeTab(_ sender: Any?) { WorkspaceStore.shared.addTab(initialInput: "claude\n") }

    /// ⌘W: the focused pane first when the tab is split, then the tab.
    @objc func closeTab(_ sender: Any?) {
        guard let tab = WorkspaceStore.shared.activeTab else { return }
        terminalArea.requestCloseFocused(in: tab)
    }

    // MARK: Splits (groups)

    /// ⌘D / ⇧⌘D: split the focused group; the new group gets a new tab in the same folder.
    @objc func splitRight(_ sender: Any?) { WorkspaceStore.shared.split(sideBySide: true) }
    @objc func splitDown(_ sender: Any?) { WorkspaceStore.shared.split(sideBySide: false) }

    /// ⌘] / ⌘[ and ⌥⌘← / ⌥⌘→: move focus between groups.
    @objc func nextPane(_ sender: Any?) { WorkspaceStore.shared.focusGroup(offset: 1) }
    @objc func previousPane(_ sender: Any?) { WorkspaceStore.shared.focusGroup(offset: -1) }
    @objc func focusPaneLeft(_ sender: Any?) { WorkspaceStore.shared.focusGroup(toward: .minX) }
    @objc func focusPaneRight(_ sender: Any?) { WorkspaceStore.shared.focusGroup(toward: .maxX) }

    @objc func renameTab(_ sender: Any?) {
        if let tab = WorkspaceStore.shared.activeTab { terminalArea.rename(tab) }
    }

    @objc func nextTab(_ sender: Any?) { WorkspaceStore.shared.cycleTab(by: 1) }
    @objc func previousTab(_ sender: Any?) { WorkspaceStore.shared.cycleTab(by: -1) }

    @objc func moveTabRight(_ sender: Any?) {
        if let tab = WorkspaceStore.shared.activeTab { WorkspaceStore.shared.moveTab(tab, by: 1) }
    }

    @objc func moveTabLeft(_ sender: Any?) {
        if let tab = WorkspaceStore.shared.activeTab { WorkspaceStore.shared.moveTab(tab, by: -1) }
    }

    /// Menu items carry the tab number (1–9) in their tag.
    @objc func selectTab(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        WorkspaceStore.shared.selectTab(at: item.tag - 1)
    }

    // MARK: Workspaces

    /// A new workspace in the home folder, right away.
    @objc func newWorkspace(_ sender: Any?) { WorkspaceStore.shared.addWorkspace() }

    /// A new workspace in a folder the user picks.
    @objc func openFolderAsWorkspace(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Open Workspace"
        panel.message = "Choose the folder for the new workspace."
        panel.directoryURL = URL(fileURLWithPath: WorkspaceStore.shared.activeWorkspace?.folder ?? NSHomeDirectory())
        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            WorkspaceStore.shared.addWorkspace(folder: url.path)
        }
    }

    @objc func closeWorkspace(_ sender: Any?) {
        if let workspace = WorkspaceStore.shared.activeWorkspace { requestClose(workspace) }
    }

    @objc func renameWorkspace(_ sender: Any?) {
        if let workspace = WorkspaceStore.shared.activeWorkspace { rename(workspace) }
    }

    @objc func nextWorkspace(_ sender: Any?) { WorkspaceStore.shared.cycleWorkspace(by: 1) }
    @objc func previousWorkspace(_ sender: Any?) { WorkspaceStore.shared.cycleWorkspace(by: -1) }

    @objc func selectWorkspace(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        WorkspaceStore.shared.selectWorkspace(at: item.tag - 1)
    }

    func rename(_ workspace: Workspace) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Workspace"
        alert.informativeText = "Leave empty to name it after its active tab, like cmux."

        let field = NSTextField(string: workspace.customName ?? "")
        field.placeholderString = "\(workspace.displayName) (follows the active tab)"
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { WorkspaceStore.shared.rename(workspace, to: field.stringValue) }
        }
    }

    /// Like cmux: closing a workspace always asks, since it closes all of its tabs at once.
    // MARK: Dragging tabs to workspaces

    /// Tabs dropped outside the terminals: onto a workspace card moves them there; onto empty space
    /// in the sidebar makes a new workspace with them; anywhere else, nothing.
    func dropTabs(_ tabs: [Tab], at windowPoint: NSPoint) {
        guard !sidebarItem.isCollapsed, !tabs.isEmpty else { return }
        if let target = sidebar.workspace(atWindowPoint: windowPoint) {
            WorkspaceStore.shared.moveTabs(tabs, toWorkspace: target)
        } else if sidebar.isNewWorkspaceDrop(atWindowPoint: windowPoint) {
            WorkspaceStore.shared.moveTabsToNewWorkspace(tabs)
        }
        terminalArea.focusTerminal()
    }

    func tabDragHover(at windowPoint: NSPoint?, count: Int) {
        sidebar.highlightDropTarget(at: sidebarItem.isCollapsed ? nil : windowPoint, count: count)
    }

    // MARK: Pausing

    /// File → Pause / Resume Workspace: toggles the active workspace.
    @objc func togglePauseWorkspace(_ sender: Any?) {
        guard let workspace = WorkspaceStore.shared.activeWorkspace else { return }
        if workspace.isPaused { WorkspaceStore.shared.resume(workspace) } else { requestPause(workspace) }
    }

    /// Asks before pausing: what it frees, and that running programs stop.
    func requestPause(_ workspace: Workspace) {
        guard !workspace.isPaused, !workspace.tabs.isEmpty, let window = view.window else { return }
        let tabs = workspace.tabs.count
        let claude = workspace.tabs.reduce(0) { count, tab in count + tab.panes.filter { WorkspaceStore.claude(in: $0, of: tab) != nil }.count }
        let busy = workspace.tabs.filter { $0.needsConfirmBeforeClosing && $0.agentSession == nil }.count
        let memory = workspace.memoryInUse
        let alert = NSAlert()
        alert.messageText = "Pause “\(workspace.displayName)”?"
        var text = "Its \(tabs == 1 ? "tab closes" : "\(tabs) tabs close") to free memory\(memory > 0 ? " (about \(Format.memory(memory)))" : ""). "
        text += "Resume reopens them with their splits and folders"
        text += claude > 0 ? ", and \(claude == 1 ? "its Claude conversation is" : "its \(claude) Claude conversations are") ready to continue." : "."
        if busy > 0 { text += "\n\n\(busy == 1 ? "One tab is" : "\(busy) tabs are") running a program (a dev server, a build…). It stops now; start it again after resuming." }
        text += "\n\nScrollback is not kept."
        alert.informativeText = text
        alert.addButton(withTitle: "Pause Workspace")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { WorkspaceStore.shared.pause(workspace) }
        }
    }

    /// Pauses every running workspace after asking: what it frees, and that running programs stop.
    func requestPauseAll() {
        let store = WorkspaceStore.shared
        let running = store.workspaces.filter { !$0.isPaused && !$0.tabs.isEmpty }
        guard !running.isEmpty, let window = view.window else { return }
        let memory = running.reduce(UInt64(0)) { $0 + $1.memoryInUse }
        let tabs = running.reduce(0) { $0 + $1.tabs.count }
        let alert = NSAlert()
        alert.messageText = "Pause all \(running.count) workspace\(running.count == 1 ? "" : "s")?"
        alert.informativeText = "Their \(tabs) tab\(tabs == 1 ? "" : "s") close to free memory\(memory > 0 ? " (about \(Format.memory(memory)))" : ""). "
            + "Each workspace stays in the sidebar; resume it to reopen its tabs, splits and Claude conversations. "
            + "Running programs (dev servers, builds) stop, and scrollback is not kept."
        alert.addButton(withTitle: "Pause All")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            for workspace in running { store.pause(workspace) }
        }
    }

    func requestClose(_ workspace: Workspace) {
        if let paused = workspace.paused, let window = view.window {
            let alert = NSAlert()
            alert.messageText = "Close paused “\(workspace.displayName)”?"
            alert.informativeText = "Its \(paused.tabCount == 1 ? "saved tab is" : "\(paused.tabCount) saved tabs are") forgotten. Claude conversations stay saved in History."
            alert.addButton(withTitle: "Close Workspace")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn { WorkspaceStore.shared.close(workspace) }
            }
            return
        }
        guard let window = view.window, !workspace.tabs.isEmpty else {
            WorkspaceStore.shared.close(workspace)
            return
        }
        let count = workspace.tabs.count
        let busy = workspace.tabs.filter { $0.needsConfirmBeforeClosing }.count
        let alert = NSAlert()
        alert.messageText = "Close “\(workspace.displayName)”?"
        var text = count == 1 ? "Its tab will close." : "Its \(count) tabs will close."
        if busy > 0 { text += busy == 1 ? " One is running something, which will end." : " \(busy) are running something, which will end." }
        alert.informativeText = text + " Claude conversations stay saved."
        alert.addButton(withTitle: "Close Workspace")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { WorkspaceStore.shared.close(workspace) }
        }
    }

    // MARK: Panels

    @objc func toggleWorkspaceSidebar(_ sender: Any?) {
        sidebarItem.animator().isCollapsed = !sidebarItem.isCollapsed
    }

    @objc func toggleRightPanel(_ sender: Any?) {
        rightItem.animator().isCollapsed = !rightItem.isCollapsed
        if rightItem.isCollapsed { terminalArea.focusTerminal() }
    }

    @objc func showFiles(_ sender: Any?) { show(.files) }

    /// ⌘P: Files with its name search ready for typing.
    @objc func searchFiles(_ sender: Any?) {
        show(.files)
        rightPanel.filesPanel?.focusSearch()
    }
    @objc func showFind(_ sender: Any?) { show(.find) }
    @objc func showAgents(_ sender: Any?) {
        show(.agents)
        rightPanel.agentsPanel?.setMode(.claude)
    }

    /// Every app on the Mac by memory (from the Mac memory bar).
    @objc func showAllApps(_ sender: Any?) {
        show(.agents)
        rightPanel.agentsPanel?.setMode(.apps)
    }
    @objc func showHistory(_ sender: Any?) { show(.history) }
    /// Local: servers, databases and Docker running on this Mac (also from the sidebar).
    @objc func showLocal(_ sender: Any?) { show(.local) }

    private func show(_ section: RightPanelViewController.Section) {
        if rightItem.isCollapsed { rightItem.animator().isCollapsed = false }
        rightPanel.show(section)
    }

    @objc func focusTerminal(_ sender: Any?) { terminalArea.focusTerminal() }

    // MARK: Terminal

    @objc func findInTerminal(_ sender: Any?) { terminalArea.showSearch() }
    @objc func findNextInTerminal(_ sender: Any?) { terminalArea.findNext() }
    @objc func findPreviousInTerminal(_ sender: Any?) { terminalArea.findPrevious() }

    @objc func clearScreen(_ sender: Any?) { WorkspaceStore.shared.activeTab?.surface.performBinding("clear_screen") }
    @objc func increaseFontSize(_ sender: Any?) { WorkspaceStore.shared.activeTab?.surface.performBinding("increase_font_size:1") }
    @objc func decreaseFontSize(_ sender: Any?) { WorkspaceStore.shared.activeTab?.surface.performBinding("decrease_font_size:1") }
    @objc func resetFontSize(_ sender: Any?) { WorkspaceStore.shared.activeTab?.surface.performBinding("reset_font_size") }

    @objc func closeStaleSessions(_ sender: Any?) {
        show(.agents)
        (rightPanel.children.first as? AgentsPanelViewController)?.confirmClose(AgentMonitor.shared.staleSessions)
    }

    // MARK: Command palette

    @objc func showCommandPalette(_ sender: Any?) {
        guard let window = view.window else { return }
        palette.show(over: window, commands: paletteCommands())
    }

    private func paletteCommands() -> [PaletteCommand] {
        let store = WorkspaceStore.shared
        var commands: [PaletteCommand] = [
            .init("New Tab", "⌘T") { [weak self] in self?.newTab(nil) },
            .init("New Claude Tab", "⌥⌘T") { [weak self] in self?.newClaudeTab(nil) },
            .init("Close Tab (or Pane)", "⌘W") { [weak self] in self?.closeTab(nil) },
            .init("Split Right", "⌘D") { [weak self] in self?.splitRight(nil) },
            .init("Split Down", "⇧⌘D") { [weak self] in self?.splitDown(nil) },
            .init("Next Pane", "⌘]") { [weak self] in self?.nextPane(nil) },
            .init("Previous Pane", "⌘[") { [weak self] in self?.previousPane(nil) },
            .init("New Workspace", "⌘N") { [weak self] in self?.newWorkspace(nil) },
            .init("Open Folder as Workspace…", "⌘O") { [weak self] in self?.openFolderAsWorkspace(nil) },
            .init("Rename Workspace…", "") { [weak self] in self?.renameWorkspace(nil) },
            .init("Rename Tab…", "") { [weak self] in self?.renameTab(nil) },
            .init("Close Workspace", "⇧⌘W") { [weak self] in self?.closeWorkspace(nil) },
            .init(store.activeWorkspace?.isPaused == true ? "Resume Workspace" : "Pause Workspace (free its memory)", "") { [weak self] in self?.togglePauseWorkspace(nil) },
            .init("Pause All Workspaces", "") { [weak self] in self?.requestPauseAll() },
            .init("Resume All Workspaces", "") { for workspace in store.workspaces where workspace.isPaused { store.resume(workspace) } },
            .init("Show Files", "⇧⌘E") { [weak self] in self?.showFiles(nil) },
            .init("Search Files…", "⌘P") { [weak self] in self?.searchFiles(nil) },
            .init("Find in Workspace", "⇧⌘F") { [weak self] in self?.showFind(nil) },
            .init("Show Agents", "⇧⌘A") { [weak self] in self?.showAgents(nil) },
            .init("Show Memory by App", "") { [weak self] in self?.showAllApps(nil) },
            .init("Show History", "⇧⌘H") { [weak self] in self?.showHistory(nil) },
            .init("Show Local (servers, databases, Docker)", "⇧⌘L") { [weak self] in self?.showLocal(nil) },
            .init("Close Stale Claude Sessions…", "") { [weak self] in self?.closeStaleSessions(nil) },
            .init("Toggle Sidebar", "⌘B") { [weak self] in self?.toggleWorkspaceSidebar(nil) },
            .init("Toggle Right Panel", "⌘\\") { [weak self] in self?.toggleRightPanel(nil) },
            .init("Clear Screen", "⌘K") { [weak self] in self?.clearScreen(nil) },
            .init("Find in Terminal", "⌘F") { [weak self] in self?.findInTerminal(nil) },
            .init("Settings…", "⌘,") { NSApp.sendAction(#selector(AppDelegate.showSettings(_:)), to: nil, from: nil) },
        ]
        for (index, workspace) in store.workspaces.enumerated() {
            commands.append(.init("Go to Workspace: \(workspace.displayName)", index < 9 ? "⌃\(index + 1)" : "", detail: Format.path(workspace.folder)) { [weak workspace] in
                if let workspace { store.select(workspace) }
            })
            for tab in workspace.tabs {
                commands.append(.init("Go to Tab: \(tab.displayTitle)", "", detail: workspace.displayName) { [weak tab] in
                    if let tab { store.select(tab) }
                })
            }
        }
        return commands
    }

    // MARK: Menu state

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let store = WorkspaceStore.shared
        switch menuItem.action {
        case #selector(closeTab(_:)), #selector(renameTab(_:)), #selector(clearScreen(_:)), #selector(increaseFontSize(_:)),
             #selector(findInTerminal(_:)), #selector(findNextInTerminal(_:)), #selector(findPreviousInTerminal(_:)),
             #selector(decreaseFontSize(_:)), #selector(resetFontSize(_:)):
            return store.activeTab != nil
        case #selector(nextTab(_:)), #selector(previousTab(_:)), #selector(moveTabLeft(_:)), #selector(moveTabRight(_:)):
            return (store.activeWorkspace?.tabs.count ?? 0) > 1
        case #selector(selectTab(_:)):
            let count = store.activeWorkspace?.tabs.count ?? 0
            return menuItem.tag == 9 ? count > 0 : menuItem.tag <= count
        case #selector(selectWorkspace(_:)):
            return menuItem.tag <= store.workspaces.count
        case #selector(nextWorkspace(_:)), #selector(previousWorkspace(_:)):
            return store.workspaces.count > 1
        case #selector(toggleWorkspaceSidebar(_:)):
            menuItem.title = sidebarItem.isCollapsed ? "Show Sidebar" : "Hide Sidebar"
            return true
        case #selector(toggleRightPanel(_:)):
            menuItem.title = rightItem.isCollapsed ? "Show Right Panel" : "Hide Right Panel"
            return true
        case #selector(closeStaleSessions(_:)):
            return !AgentMonitor.shared.staleSessions.isEmpty
        default:
            return true
        }
    }
}
