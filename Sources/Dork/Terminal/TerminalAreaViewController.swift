import AppKit

/// Center pane: the active workspace's groups (splits), each with its own tab row and terminal, like
/// cmux. Tabs can be dragged between groups: onto a group's tab row, or onto the edge of its terminal to
/// split it, or onto a workspace card in the sidebar.
@MainActor
final class TerminalAreaViewController: NSViewController, TabGroupHost {
    /// The focused group's tab bar (tests and the tab-width setting use it).
    var tabBar: TabBarView? { WorkspaceStore.shared.activeWorkspace?.focusedGroup?.view.tabBar }
    private var preferredTabWidth: CGFloat = 200
    /// The active workspace's name and folder, centered in the title-bar strip above the tabs.
    private let workspaceTitle = Theme.label("", size: 12.5)
    private let container = NSView()
    private let emptyState = NSStackView()
    private let emptyMessage = Theme.label("No tabs in this workspace", size: 14, weight: .medium, color: Theme.muted)
    private let emptyHint = Theme.label("Press ⌘T to open a new tab", size: 12, color: Theme.faint)
    private var emptyButton: NSButton?
    private var shownTabID: UUID?
    private weak var searchedSurface: TerminalSurfaceView?
    private let searchBar = TerminalSearchBar()
    private var searchTotal: Int?
    private var searchSelected: Int?

    override func loadView() {
        let root = FilledView(Theme.background)
        TabGroupView.host = self

        let message = emptyMessage
        let hint = emptyHint
        let button = NSButton(title: "New Tab", target: self, action: #selector(newTab))
        button.bezelStyle = .push
        emptyButton = button
        emptyState.orientation = .vertical
        emptyState.spacing = 8
        for view in [message, hint, button] { emptyState.addArrangedSubview(view) }

        workspaceTitle.alignment = .center
        searchBar.isHidden = true
        searchBar.onChange = { [weak self] text in self?.search(text) }
        searchBar.onNext = { [weak self] in self?.findNext() }
        searchBar.onPrevious = { [weak self] in self?.findPrevious() }
        searchBar.onClose = { [weak self] in self?.closeSearch() }
        for view in [workspaceTitle, container, emptyState, searchBar] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            // The title sits in the strip between the window top and the tabs.
            workspaceTitle.centerYAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            workspaceTitle.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            workspaceTitle.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 80),
            workspaceTitle.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -12),
            container.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            container.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            searchBar.topAnchor.constraint(equalTo: container.topAnchor, constant: Theme.tabBarHeight + 10),
            searchBar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            emptyState.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            emptyState.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        view = root

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(refresh), name: WorkspaceStore.didChange, object: nil)
        center.addObserver(self, selector: #selector(refreshTabBar), name: AgentMonitor.didUpdate, object: nil)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        refresh()
        focusTerminal()
    }

    @objc private func refreshTabBar() {
        let workspace = WorkspaceStore.shared.activeWorkspace
        for group in workspace?.groups ?? [] { group.view.tabBar.update(tabs: group.tabs, activeID: group.activeTab?.id) }
        if workspace == nil {
            workspaceTitle.stringValue = ""
            view.window?.title = "Dork"
        }
        if let workspace {
            let title = NSMutableAttributedString(string: workspace.displayName, attributes: [.font: Theme.font(12.5, .semibold), .foregroundColor: Theme.text])
            title.append(NSAttributedString(string: "   \(Format.path(workspace.folder))", attributes: [.font: Theme.mono(11), .foregroundColor: Theme.faint]))
            workspaceTitle.attributedStringValue = title
            view.window?.title = "\(workspace.displayName) — Dork"
        }
    }

    @objc private func refresh() {
        refreshTabBar()
        let store = WorkspaceStore.shared
        let active = store.activeTab
        // Every workspace's layout stays in the view tree (terminals keep their size); only the active
        // one is shown. Within it, each group shows its active tab.
        for workspace in store.workspaces {
            let layout = workspace.layoutView
            if layout.superview !== container {
                container.addSubview(layout, positioned: .below, relativeTo: nil)
                layout.pin(to: container)
            }
            let visible = workspace === store.activeWorkspace
            layout.isHidden = !visible
            layout.show(workspace.layout)
            let groups = workspace.groups
            for group in groups {
                group.view.tabBar.preferredTabWidth = preferredTabWidth
                group.view.refresh(focused: group === workspace.focusedGroup,
                                   dimmed: visible && groups.count > 1 && group !== workspace.focusedGroup, visible: visible)
            }
        }
        emptyState.isHidden = active != nil
        // Two empty states: a workspace with no tabs, or no workspaces at all.
        let noWorkspaces = store.workspaces.isEmpty
        emptyMessage.stringValue = noWorkspaces ? "No workspaces" : "No tabs in this workspace"
        emptyHint.stringValue = noWorkspaces ? "Press ⌘N for a new workspace" : "Press ⌘T to open a new tab"
        emptyButton?.title = noWorkspaces ? "New Workspace" : "New Tab"
        if let workspace = store.activeWorkspace, let paused = workspace.paused {
            emptyMessage.stringValue = "“\(workspace.displayName)” is paused"
            var hint = "\(paused.tabCount == 1 ? "1 tab" : "\(paused.tabCount) tabs") saved"
            if paused.claudeCount > 0 { hint += " · \(paused.claudeCount == 1 ? "1 Claude conversation" : "\(paused.claudeCount) Claude conversations") to continue" }
            if paused.freedMemory > 0 { hint += " · freed \(Format.memory(paused.freedMemory))" }
            emptyHint.stringValue = hint
            emptyButton?.title = "Resume Workspace"
        }
        if active?.id != shownTabID || active?.surface !== searchedSurface {
            // Search belongs to one terminal: switching tabs or panes ends it.
            if !searchBar.isHidden { searchedSurface?.performBinding("end_search") }
            searchBar.isHidden = true
            let switchedTab = active?.id != shownTabID
            shownTabID = active?.id
            searchedSurface = active?.surface
            wireSearch(active)
            if switchedTab { focusTerminal() }
        }
    }

    func setPreferredTabWidth(_ width: CGFloat) {
        preferredTabWidth = max(140, width)
        for group in WorkspaceStore.shared.allGroups { group.view.tabBar.preferredTabWidth = preferredTabWidth }
    }

    // MARK: Find in terminal

    private func wireSearch(_ tab: Tab?) {
        guard let surface = tab?.surface else { return }
        surface.onSearchStart = { [weak self] needle in
            guard let self else { return }
            if self.searchBar.isHidden { self.searchBar.isHidden = false; self.searchBar.focus() }
            if !needle.isEmpty { self.searchBar.text = needle }
        }
        surface.onSearchEnd = { [weak self] in
            self?.searchBar.isHidden = true
        }
        surface.onSearchTotal = { [weak self] total in
            guard let self else { return }
            self.searchTotal = total
            self.searchBar.showCount(total: total, selected: self.searchSelected)
        }
        surface.onSearchSelected = { [weak self] selected in
            guard let self else { return }
            self.searchSelected = selected
            self.searchBar.showCount(total: self.searchTotal, selected: selected)
        }
    }

    /// ⌘F: shows the search bar, keeping the last text so ⌘F, Return repeats a search.
    func showSearch() {
        guard WorkspaceStore.shared.activeTab != nil else { return }
        searchBar.isHidden = false
        searchBar.focus()
        if !searchBar.text.isEmpty { search(searchBar.text) }
    }

    private func search(_ text: String) {
        searchTotal = nil
        searchSelected = nil
        searchBar.showCount(total: nil, selected: nil)
        WorkspaceStore.shared.activeTab?.surface.performBinding("search:" + text)
    }

    func findNext() {
        if searchBar.isHidden { showSearch(); return }
        WorkspaceStore.shared.activeTab?.surface.performBinding("navigate_search:next")
    }

    func findPrevious() {
        if searchBar.isHidden { showSearch(); return }
        WorkspaceStore.shared.activeTab?.surface.performBinding("navigate_search:previous")
    }

    func closeSearch() {
        WorkspaceStore.shared.activeTab?.surface.performBinding("end_search")
        searchBar.isHidden = true
        focusTerminal()
    }

    /// Gives keyboard focus to the visible terminal.
    func focusTerminal() {
        guard let surface = WorkspaceStore.shared.activeTab?.surface, surface.window != nil else { return }
        view.window?.makeFirstResponder(surface)
    }

    /// New Tab, or New Workspace when there are none (addTab creates one).
    @objc private func newTab() {
        // In a paused workspace the button resumes it; addTab would too, but would also add a tab.
        if let workspace = WorkspaceStore.shared.activeWorkspace, workspace.isPaused {
            WorkspaceStore.shared.resume(workspace)
        } else {
            WorkspaceStore.shared.addTab()
        }
    }

    /// Names a tab. Leaving the name empty goes back to the title the shell sets.
    func rename(_ tab: Tab) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Tab"
        alert.informativeText = "Leave empty to use the title the terminal sets."
        let field = NSTextField(string: tab.customTitle ?? tab.displayTitle)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { WorkspaceStore.shared.rename(tab, to: field.stringValue) }
        }
    }

    /// Closes every other tab in the tab's group, asking once if any of them is busy.
    func closeOthers(than keep: Tab) {
        let others = keep.group?.tabs.filter { $0.id != keep.id } ?? []
        let busy = others.filter(\.needsConfirmBeforeClosing)
        let closeAll = { for tab in others { WorkspaceStore.shared.close(tab) } }
        guard !busy.isEmpty, let window = view.window else { closeAll(); return }
        let alert = NSAlert()
        alert.messageText = "Close \(others.count) other tab\(others.count == 1 ? "" : "s")?"
        alert.informativeText = "\(busy.count) of them \(busy.count == 1 ? "has" : "have") a running process. Closing ends \(busy.count == 1 ? "it" : "them"). Claude conversations stay saved."
        alert.addButton(withTitle: "Close Tabs")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { closeAll() }
        }
    }

    /// ⌘W: closes the focused tab (asking first if something is running in it).
    func requestCloseFocused(in tab: Tab) { requestClose(tab) }

    /// Closes a tab, asking first if something other than an idle shell is running in it.
    func requestClose(_ tab: Tab) {
        guard tab.needsConfirmBeforeClosing, let window = view.window else {
            WorkspaceStore.shared.close(tab)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Close “\(tab.displayTitle)”?"
        alert.informativeText = tab.agentSession != nil
            ? "Claude is running in this tab. Closing it ends the process; the conversation stays saved and can be resumed from History."
            : "A process is still running in this tab. Closing it ends the process."
        alert.addButton(withTitle: "Close Tab")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { WorkspaceStore.shared.close(tab) }
        }
    }

    // MARK: Groups (TabGroupHost)

    func groupView(_ view: TabGroupView, close tab: Tab) { requestClose(tab) }
    func groupView(_ view: TabGroupView, rename tab: Tab) { rename(tab) }
    func groupView(_ view: TabGroupView, closeOthersThan tab: Tab) { closeOthers(than: tab) }

    /// The group view (in the active workspace) under a window point.
    private func groupView(atWindowPoint point: NSPoint) -> (TabGroup, TabDropZone)? {
        for group in WorkspaceStore.shared.activeWorkspace?.groups ?? [] {
            if let zone = group.view.dropZone(atWindowPoint: point) { return (group, zone) }
        }
        return nil
    }

    /// A tab dragged out of its own row: preview where it would land (another group's row, the edge or
    /// middle of a group's terminal, or a workspace card).
    func groupView(_ view: TabGroupView, draggingTabs tabs: [Tab], at point: NSPoint?) {
        let target = point.flatMap(groupView(atWindowPoint:))
        for group in WorkspaceStore.shared.activeWorkspace?.groups ?? [] {
            if let target, target.0 === group, !isPointless(tabs, target.0, target.1) {
                group.view.showDropPreview(target.1)
            } else {
                group.view.hideDropPreview()
            }
        }
        (parent as? MainSplitViewController)?.tabDragHover(at: target == nil ? point : nil, count: tabs.count)
    }

    /// Dropping a tab where it already is (the middle of its own group, or splitting a group that holds
    /// only it) does nothing, so it isn't previewed either.
    private func isPointless(_ tabs: [Tab], _ group: TabGroup, _ zone: TabDropZone) -> Bool {
        guard tabs.allSatisfy({ $0.group === group }) else { return false }
        if case .center = zone { return true }
        if case .edge = zone { return group.tabs.count == tabs.count }
        return false
    }

    func groupView(_ view: TabGroupView, dropped tabs: [Tab], at point: NSPoint) {
        for group in WorkspaceStore.shared.allGroups { group.view.hideDropPreview() }
        (parent as? MainSplitViewController)?.tabDragHover(at: nil, count: 0)
        if let (group, zone) = groupView(atWindowPoint: point), !isPointless(tabs, group, zone) {
            switch zone {
            case .row(let slot): WorkspaceStore.shared.moveTabs(tabs, toGroup: group, at: slot)
            case .center: WorkspaceStore.shared.moveTabs(tabs, toGroup: group, at: group.tabs.count)
            case .edge(let edge): WorkspaceStore.shared.moveTabs(tabs, splitting: group, edge: edge)
            }
            focusTerminal()
            return
        }
        (parent as? MainSplitViewController)?.dropTabs(tabs, at: point)
    }
}
