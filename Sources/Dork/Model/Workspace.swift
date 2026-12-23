import AppKit

/// Claude's exact state in a tab, from its hooks.
struct ClaudeHookState {
    enum Phase { case working, needsYou, idle }
    var phase: Phase = .idle
    /// "Reading Workspace.swift", "Asking to: Running swift build"...
    var activity: String?
    var sessionID: String?
    var updated = Date()
}

/// One tab: one terminal. Tabs live in a workspace's groups (splits); each group has its own tab row.
@MainActor
final class Tab {
    let id: UUID
    /// The terminal's title and folder (what the tab bar, workspace card and Files follow).
    var title: String
    /// Current directory, reported by the shell. Starts as the directory the tab opened in.
    var cwd: String
    /// Always a single pane now (splits are between groups); kept as a tree for the pane machinery.
    var tree: PaneTree
    var focusedPaneID: UUID
    /// The view showing the terminal; its group puts it on screen.
    let paneContainer = PaneContainerView()
    /// Set when the program in this tab asks for the user (desktop notification or bell)
    /// while the tab is not in front. Cleared when the user looks at or types into it.
    var needsAttention = false
    weak var workspace: Workspace?
    /// The group (split) the tab is in.
    weak var group: TabGroup?
    /// What Claude's hooks last reported for this tab (exact state), if hooks are on.
    var claudeHook: ClaudeHookState?

    var panes: [Pane] { tree.panes }
    var focusedPane: Pane { panes.first { $0.id == focusedPaneID } ?? panes[0] }
    /// The terminal: where typing, search, ⌘K and inserted paths go.
    var surface: TerminalSurfaceView { focusedPane.surface }
    /// Set when the shell first reports in (at its first prompt).
    var hasShownPrompt: Bool { panes.first?.hasShownPrompt ?? false }

    /// Whether closing this tab should ask first: true if something is running in it.
    var needsConfirmBeforeClosing: Bool { panes.contains { $0.needsConfirmBeforeClosing } }

    convenience init(cwd: String, initialInput: String? = nil) {
        self.init { tabID in Pane(cwd: cwd, tabID: tabID, input: initialInput) }
    }

    /// A tab around the pane `makePane` creates (given the tab's ID, which the shell needs).
    init(makePane: (UUID) -> Pane) {
        id = UUID()
        let pane = makePane(id)
        tree = .pane(pane)
        focusedPaneID = pane.id
        cwd = pane.cwd
        title = pane.title
        paneContainer.show(tree, focused: pane.id)
    }

    /// A name the user gave the tab. When set, it replaces the title the shell or program sets.
    var customTitle: String?

    /// Short name for the tab bar: the user's name, else the shell's title, else the folder name.
    var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? (cwd as NSString).lastPathComponent : trimmed
    }
}

/// A paused workspace's layout (groups, tabs, Claude sessions), saved so it can be reopened, and what
/// pausing freed.
struct PausedWorkspace {
    var groups: WorkspaceStore.Saved.SavedGroup
    /// The name the card showed when paused (it followed the active tab's title).
    var title: String
    var pausedAt: Date
    var freedMemory: UInt64
    var tabCount: Int { groups.allTabs.count }
    var names: [String?] { groups.allNames }
    var claudeCount: Int { groups.allTabs.filter { $0.claude != nil }.count }
}

/// A folder plus the tabs open in it, laid out in groups (splits), each with its own tab row.
@MainActor
final class Workspace {
    let id: UUID
    /// Fallback name ("Dork", "Dork 2") when there is no tab title to follow.
    var name: String
    /// A name the user gave the workspace. When nil, the workspace is named after its active tab's
    /// title, like cmux: `~` for a shell at home, Claude's task title while Claude works.
    var customName: String?
    var folder: String
    /// The groups, split side by side or stacked. Nil when the workspace has no tabs.
    var layout: GroupTree?
    var focusedGroupID: UUID?
    /// The groups on screen; the terminal area shows it while this workspace is active.
    let layoutView = WorkspaceLayoutView()
    /// Set while the workspace is paused: its layout is saved here and its processes are closed.
    var paused: PausedWorkspace?
    var isPaused: Bool { paused != nil }

    var groups: [TabGroup] { layout?.groups ?? [] }
    var focusedGroup: TabGroup? { groups.first { $0.id == focusedGroupID } ?? groups.first }
    /// Every tab, group by group in reading order.
    var tabs: [Tab] { groups.flatMap(\.tabs) }
    /// The focused group's active tab: where typing goes.
    var activeTab: Tab? { focusedGroup?.activeTab }
    var activeTabID: UUID? { activeTab?.id }

    /// What the sidebar, title bar and menus show.
    var displayName: String {
        if let customName { return customName }
        if let paused { return paused.title }
        return activeTab.map(Self.titleForName) ?? name
    }

    /// The tab's title without leading status glyphs (Claude's ✳ and spinner characters).
    private static func titleForName(_ tab: Tab) -> String {
        if let custom = tab.customTitle { return custom }
        let title = tab.title.drop { character in
            !(character.isLetter || character.isNumber || "~/._-".contains(character))
        }
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? Format.path(tab.cwd) : trimmed
    }

    init(id: UUID = UUID(), name: String, folder: String) {
        self.id = id
        self.name = name
        self.folder = folder
        layoutView.onRatioChange = { [weak self] split, ratio in
            self?.layout = self?.layout?.settingRatio(ratio, of: split)
        }
    }
}

/// All workspaces and tabs, which one is active, and saving them between launches.
/// Views observe `didChange` and redraw from this state.
@MainActor
final class WorkspaceStore {
    static let shared = WorkspaceStore()
    static let didChange = Notification.Name("DorkWorkspaceStoreDidChange")

    private(set) var workspaces: [Workspace] = []
    private(set) var activeWorkspaceID: UUID?
    private var saveScheduled = false

    private init() {
        NotificationCenter.default.addObserver(forName: AgentMonitor.didUpdate, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WorkspaceStore.shared.agentsUpdated() }
        }
    }

    var activeWorkspace: Workspace? { workspaces.first { $0.id == activeWorkspaceID } ?? workspaces.first }
    var activeTab: Tab? { activeWorkspace?.activeTab }
    var allTabs: [Tab] { workspaces.flatMap(\.tabs) }
    var allGroups: [TabGroup] { workspaces.flatMap(\.groups) }

    func tab(id: UUID) -> Tab? { allTabs.first { $0.id == id } }

    // MARK: Workspaces

    /// Adds a workspace. Several workspaces may share a folder.
    /// - Parameter name: defaults to "Dork", "Dork 2", … for the home folder, and the folder's name otherwise.
    @discardableResult
    func addWorkspace(folder: String = NSHomeDirectory(), name: String? = nil, openTab: Bool = true) -> Workspace {
        let workspace = Workspace(name: defaultName(for: folder), folder: folder)
        workspace.customName = name
        workspaces.append(workspace)
        activeWorkspaceID = workspace.id
        if openTab { addTab(to: workspace) }
        changed()
        return workspace
    }

    func close(_ workspace: Workspace) {
        guard let index = workspaces.firstIndex(where: { $0.id == workspace.id }) else { return }
        for tab in workspace.tabs { tab.paneContainer.removeFromSuperview() }
        workspace.layout = nil
        workspace.layoutView.removeFromSuperview()
        workspaces.remove(at: index)
        if activeWorkspaceID == workspace.id {
            activeWorkspaceID = workspaces.indices.contains(index) ? workspaces[index].id : workspaces.last?.id
        }
        // Closing the last workspace leaves none; the window shows "No workspaces" until ⌘N or ⌘T.
        changed()
    }

    /// Names a workspace. An empty name goes back to following its active tab's title.
    func rename(_ workspace: Workspace, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        workspace.customName = trimmed.isEmpty ? nil : trimmed
        changed()
    }

    func select(_ workspace: Workspace) {
        activeWorkspaceID = workspace.id
        workspace.activeTab?.needsAttention = false
        changed()
    }

    func selectWorkspace(at index: Int) {
        guard workspaces.indices.contains(index) else { return }
        select(workspaces[index])
    }

    func cycleWorkspace(by offset: Int) {
        guard let current = activeWorkspace, let index = workspaces.firstIndex(where: { $0.id == current.id }), !workspaces.isEmpty else { return }
        select(workspaces[(index + offset + workspaces.count) % workspaces.count])
    }

    // MARK: Tabs

    /// A new tab in the workspace's focused group (a group is made if it has none), right of the
    /// current tab.
    @discardableResult
    func addTab(to workspace: Workspace? = nil, cwd: String? = nil, initialInput: String? = nil) -> Tab? {
        // No workspace left (all closed): ⌘T starts a new one.
        guard let workspace = workspace ?? activeWorkspace else {
            let created = addWorkspace(openTab: false)
            return addTab(to: created, cwd: cwd, initialInput: initialInput)
        }
        // A new tab in a paused workspace wakes it up first.
        if workspace.isPaused { resume(workspace) }
        let group = workspace.focusedGroup ?? firstGroup(in: workspace)
        return addTab(to: group, cwd: cwd, initialInput: initialInput)
    }

    /// A new tab in a given group (its + button).
    @discardableResult
    func addTab(to group: TabGroup, cwd: String? = nil, initialInput: String? = nil) -> Tab? {
        guard let workspace = group.workspace else { return nil }
        let directory = cwd ?? group.activeTab?.cwd ?? workspace.activeTab?.cwd ?? workspace.folder
        let tab = Tab(cwd: directory, initialInput: initialInput)
        wire(tab)
        insert(tab, into: group, at: nil)
        activeWorkspaceID = workspace.id
        changed()
        return tab
    }

    func close(_ tab: Tab) {
        guard let workspace = tab.workspace else { return }
        detach(tab)
        // A workspace is its terminals: closing the last one closes the workspace. The only workspace
        // stays, empty, with a New Tab prompt (opening a replacement silently looked like close did nothing).
        if workspace.tabs.isEmpty, workspaces.count > 1 {
            close(workspace)
            return
        }
        changed()
    }

    func select(_ tab: Tab) {
        guard let workspace = tab.workspace, let group = tab.group else { return }
        group.activeTabID = tab.id
        workspace.focusedGroupID = group.id
        activeWorkspaceID = workspace.id
        tab.needsAttention = false
        changed()
    }

    /// ⌘1–9 pick among the focused group's tabs (⌘9: its last), like browsers.
    func selectTab(at index: Int) {
        guard let tabs = activeWorkspace?.focusedGroup?.tabs else { return }
        let target = index == 8 ? tabs.last : (tabs.indices.contains(index) ? tabs[index] : nil)
        if let target { select(target) }
    }

    func cycleTab(by offset: Int) {
        guard let group = activeWorkspace?.focusedGroup, let current = group.activeTab,
              let index = group.tabs.firstIndex(where: { $0 === current }) else { return }
        let count = group.tabs.count
        select(group.tabs[(index + offset + count) % count])
    }

    /// Names a tab. An empty name goes back to the title the shell sets.
    func rename(_ tab: Tab, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        tab.customTitle = trimmed.isEmpty ? nil : trimmed
        changed()
    }

    /// Drag to reorder: moves a tab to `index` within its group.
    func moveTab(_ tab: Tab, to index: Int) {
        guard let group = tab.group, let from = group.tabs.firstIndex(where: { $0 === tab }) else { return }
        let target = max(0, min(index, group.tabs.count - 1))
        guard target != from else { return }
        group.tabs.remove(at: from)
        group.tabs.insert(tab, at: target)
        changed()
    }

    func moveTab(_ tab: Tab, by offset: Int) {
        guard let group = tab.group, let index = group.tabs.firstIndex(where: { $0 === tab }) else { return }
        let target = index + offset
        guard group.tabs.indices.contains(target) else { return }
        group.tabs.swapAt(index, target)
        changed()
    }

    /// Drag a tab onto another group's tab row (at `index`, nil = after its tabs). It keeps running.
    func moveTab(_ tab: Tab, toGroup target: TabGroup, at index: Int?) {
        if tab.group === target {
            if let index, let from = target.tabs.firstIndex(where: { $0 === tab }) { moveTab(tab, to: index > from ? index - 1 : index) }
            select(tab)
            return
        }
        let source = tab.workspace
        detach(tab)
        insert(tab, into: target, at: index)
        finishMove(from: source, to: target.workspace)
    }

    /// Drag a tab onto the edge of a group's terminal: a new split there, holding the tab.
    func moveTab(_ tab: Tab, splitting target: TabGroup, edge: NSRectEdge) {
        guard let workspace = target.workspace else { return }
        if tab.group === target, target.tabs.count == 1 { return }
        let source = tab.workspace
        detach(tab)
        // The target may be gone if it held only this tab (handled above), so it's still in the layout.
        let group = newGroup(in: workspace)
        insert(tab, into: group, at: nil)
        let sideBySide = edge == .minX || edge == .maxX
        // View coordinates: minX = left, maxY = top (the new group goes first in both cases).
        let newFirst = edge == .minX || edge == .maxY
        workspace.layout = workspace.layout?.splitting(target, with: group, sideBySide: sideBySide, newFirst: newFirst) ?? .group(group)
        finishMove(from: source, to: workspace)
    }

    /// Drag a tab onto another workspace's card: it moves there (terminals keep running) and opens.
    func moveTab(_ tab: Tab, toWorkspace target: Workspace) {
        guard tab.workspace !== target else { return }
        if target.isPaused { resume(target) }
        let source = tab.workspace
        detach(tab)
        // At the end of its focused group, where it's easy to spot.
        let group = target.focusedGroup ?? firstGroup(in: target)
        insert(tab, into: group, at: group.tabs.count)
        finishMove(from: source, to: target)
    }

    // MARK: Moving several tabs (a ⌘-click selection)

    /// Several tabs onto a group's row (at `index`, nil = end), keeping their order.
    func moveTabs(_ tabs: [Tab], toGroup target: TabGroup, at index: Int?) {
        var slot = index ?? target.tabs.count
        for tab in tabs {
            let before = target.tabs.firstIndex { $0 === tab }
            moveTab(tab, toGroup: target, at: slot)
            // Next one right after it (a tab already left of the slot didn't push it).
            slot = (target.tabs.firstIndex { $0 === tab } ?? slot) + 1
            _ = before
        }
    }

    /// Several tabs onto a group's edge: a new split holding all of them.
    func moveTabs(_ tabs: [Tab], splitting target: TabGroup, edge: NSRectEdge) {
        guard let first = tabs.first else { return }
        moveTab(first, splitting: target, edge: edge)
        guard let group = first.group else { return }
        for tab in tabs.dropFirst() { moveTab(tab, toGroup: group, at: group.tabs.count) }
    }

    func moveTabs(_ tabs: [Tab], toWorkspace target: Workspace) {
        for tab in tabs { moveTab(tab, toWorkspace: target) }
    }

    /// Tabs dragged into empty sidebar space (or "Move to New Workspace"): a new workspace with them,
    /// in the first tab's folder, named after its tab like any workspace.
    @discardableResult
    func moveTabsToNewWorkspace(_ tabs: [Tab]) -> Workspace? {
        guard let first = tabs.first else { return nil }
        let source = first.workspace
        let workspace = Workspace(name: defaultName(for: first.cwd), folder: first.cwd)
        let at = source.flatMap { s in workspaces.firstIndex { $0 === s } }.map { $0 + 1 } ?? workspaces.count
        workspaces.insert(workspace, at: at)
        let group = firstGroup(in: workspace)
        for tab in tabs {
            let from = tab.workspace
            detach(tab)
            insert(tab, into: group, at: group.tabs.count)
            if let from, from !== workspace, from.tabs.isEmpty, !from.isPaused {
                close(from)
            }
        }
        group.activeTabID = first.id
        activeWorkspaceID = workspace.id
        changed()
        return workspace
    }

    /// After a move: open the destination; a workspace left without tabs closes, like closing its
    /// last tab would.
    private func finishMove(from source: Workspace?, to destination: Workspace?) {
        if let destination { activeWorkspaceID = destination.id }
        if let source, source !== destination, source.tabs.isEmpty, !source.isPaused, workspaces.count > 1 {
            close(source)
            return
        }
        changed()
    }

    // MARK: Groups (splits)

    /// Splits a group (the focused one by default): a new group beside it (right, or below) with a new
    /// tab in the same folder.
    @discardableResult
    func split(group: TabGroup? = nil, sideBySide: Bool) -> Tab? {
        guard let workspace = group?.workspace ?? activeWorkspace else { return nil }
        guard let current = group ?? workspace.focusedGroup else { return addTab(to: workspace) }
        let tab = Tab(cwd: current.activeTab?.cwd ?? workspace.folder)
        wire(tab)
        let group = newGroup(in: workspace)
        insert(tab, into: group, at: nil)
        workspace.layout = workspace.layout?.splitting(current, with: group, sideBySide: sideBySide) ?? .group(group)
        activeWorkspaceID = workspace.id
        changed()
        return tab
    }

    /// Focus the next / previous group (⌘] / ⌘[), or the one in a direction (⌥⌘← / ⌥⌘→).
    func focusGroup(offset: Int) {
        guard let workspace = activeWorkspace, let current = workspace.focusedGroup else { return }
        let groups = workspace.groups
        guard groups.count > 1, let index = groups.firstIndex(where: { $0 === current }) else { return }
        focus(groups[(index + offset + groups.count) % groups.count])
    }

    func focusGroup(toward direction: NSRectEdge) {
        guard let workspace = activeWorkspace, let current = workspace.focusedGroup,
              let target = workspace.layoutView.neighbor(of: current, in: direction, among: workspace.groups) else { return }
        focus(target)
    }

    private func focus(_ group: TabGroup) {
        guard let workspace = group.workspace else { return }
        workspace.focusedGroupID = group.id
        changed(save: false)
        if let surface = group.activeTab?.surface, let window = surface.window { window.makeFirstResponder(surface) }
    }

    private func newGroup(in workspace: Workspace) -> TabGroup {
        let group = TabGroup()
        group.workspace = workspace
        return group
    }

    /// The workspace's first group, made if it has none.
    private func firstGroup(in workspace: Workspace) -> TabGroup {
        if let group = workspace.groups.first { return group }
        let group = newGroup(in: workspace)
        workspace.layout = .group(group)
        workspace.focusedGroupID = group.id
        return group
    }

    /// Puts a tab in a group (at `index`, or right of its active tab) and makes it the group's active tab.
    private func insert(_ tab: Tab, into group: TabGroup, at index: Int?) {
        tab.group = group
        tab.workspace = group.workspace
        let position = index.map { max(0, min($0, group.tabs.count)) }
            ?? (group.tabs.firstIndex { $0.id == group.activeTabID }.map { $0 + 1 } ?? group.tabs.count)
        group.tabs.insert(tab, at: position)
        group.activeTabID = tab.id
        group.workspace?.focusedGroupID = group.id
    }

    /// Takes a tab out of its group. A group left empty leaves the layout; focus goes to a neighbour.
    private func detach(_ tab: Tab) {
        guard let group = tab.group, let index = group.tabs.firstIndex(where: { $0 === tab }) else { return }
        group.tabs.remove(at: index)
        tab.paneContainer.removeFromSuperview()
        if group.activeTabID == tab.id {
            // Like browsers: the tab to the right, or the new last tab.
            group.activeTabID = (group.tabs.indices.contains(index) ? group.tabs[index] : group.tabs.last)?.id
        }
        tab.group = nil
        guard group.tabs.isEmpty, let workspace = group.workspace else { return }
        let order = workspace.groups
        let position = order.firstIndex { $0 === group } ?? 0
        workspace.layout = workspace.layout?.removing(group)
        group.view.removeFromSuperview()
        if workspace.focusedGroupID == group.id {
            let left = workspace.groups
            workspace.focusedGroupID = left.isEmpty ? nil : left[max(0, min(position - 1, left.count - 1))].id
        }
    }

    /// Drag to reorder: moves a workspace to `index` in the sidebar.
    func moveWorkspace(from: Int, to index: Int) {
        guard workspaces.indices.contains(from) else { return }
        let workspace = workspaces.remove(at: from)
        workspaces.insert(workspace, at: max(0, min(index, workspaces.count)))
        changed()
    }

    // MARK: Pausing

    /// Saves the workspace's layout (groups, tabs, names, folders, each tab's Claude session) and closes
    /// its tabs, so it uses no memory. The card stays, marked paused; `resume` reopens everything.
    func pause(_ workspace: Workspace) {
        guard !workspace.isPaused, let layout = workspace.layout else { return }
        let freed = workspace.memoryInUse
        workspace.paused = PausedWorkspace(groups: Self.savedGroups(layout, of: workspace), title: workspace.displayName,
                                           pausedAt: Date(), freedMemory: freed)
        // Dropping the tabs frees their terminals, which ends the shells and what runs in them.
        for tab in workspace.tabs { tab.paneContainer.removeFromSuperview() }
        for group in workspace.groups { group.view.removeFromSuperview() }
        workspace.layout = nil
        workspace.focusedGroupID = nil
        changed()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { AgentMonitor.shared.refresh() } }
    }

    /// Reopens a paused workspace's layout; Claude tabs come back ready to resume their conversations.
    func resume(_ workspace: Workspace) {
        guard let paused = workspace.paused else { return }
        workspace.paused = nil
        restoreLayout(paused.groups, into: workspace)
        if workspace.tabs.isEmpty { addTab(to: firstGroup(in: workspace)) }
        activeWorkspaceID = workspace.id
        changed()
    }

    private func wire(_ tab: Tab) {
        for pane in tab.panes { wire(pane, in: tab) }
    }

    private func wire(_ pane: Pane, in tab: Tab) {
        let surface = pane.surface
        // The shell reports its directory at its first prompt: that is when pending input is typed.
        // (After 3 s it is typed anyway, for shells without integration.)
        if pane.pendingInput != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak pane] in
                MainActor.assumeIsolated { pane.map(Self.deliverPendingInput) }
            }
        }
        surface.onTitleChange = { [weak self, weak tab, weak pane] title in
            guard let tab, let pane, pane.title != title else { return }
            pane.title = title
            guard tab.focusedPaneID == pane.id, tab.title != title else { return }
            tab.title = title
            self?.changed(save: false)
        }
        surface.onPwdChange = { [weak self, weak tab, weak pane] pwd in
            guard let tab, let pane else { return }
            pane.hasShownPrompt = true
            // The shell reports its directory just before drawing the prompt; wait until the line
            // editor is ready, or the terminal echoes the text once on its own.
            if pane.pendingInput != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak pane] in
                    MainActor.assumeIsolated { pane.map(Self.deliverPendingInput) }
                }
            }
            guard pane.cwd != pwd else { return }
            pane.cwd = pwd
            tab.cwd = pwd
            self?.changed()
        }
        surface.onNotification = { [weak self, weak tab] title, body in
            guard let tab else { return }
            self?.requestAttention(tab, title: title, body: body)
        }
        surface.onBell = { [weak self, weak tab] in
            guard let tab else { return }
            self?.requestAttention(tab, title: tab.displayTitle, body: "Needs your attention")
        }
        surface.onUserInput = { [weak self, weak tab] in
            guard let tab, tab.needsAttention else { return }
            tab.needsAttention = false
            self?.changed(save: false)
        }
        surface.onFocus = { [weak self, weak tab] in
            guard let self, let tab else { return }
            // Clicking into a group's terminal focuses that group.
            var changedFocus = false
            if let group = tab.group, let workspace = tab.workspace, workspace.focusedGroupID != group.id || group.activeTabID != tab.id {
                workspace.focusedGroupID = group.id
                group.activeTabID = tab.id
                changedFocus = true
            }
            if tab.needsAttention { tab.needsAttention = false; changedFocus = true }
            if changedFocus { changed(save: false) }
        }
        surface.onProcessExit = { [weak self, weak tab] in
            guard let tab else { return }
            self?.close(tab)
        }
    }

    /// Types the pane's pending input as if from the keyboard; a trailing newline presses Return.
    private static func deliverPendingInput(_ pane: Pane) {
        guard let input = pane.pendingInput else { return }
        pane.pendingInput = nil
        let escaped = input.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\n", with: "\\r")
        pane.surface.performBinding("text:" + escaped)
    }

    // MARK: Claude hooks

    /// Remembers which Claude session runs in which pane, from its hooks, and saves right away when that
    /// changes, so a crash or restart can resume it. Hooks from Claude started before panes had IDs fall
    /// back to the focused pane.
    private func recordSession(_ event: ClaudeHooks.Event, in tab: Tab) {
        let pane = event.pane.flatMap(UUID.init(uuidString:)).flatMap { id in tab.panes.first { $0.id == id } } ?? tab.focusedPane
        if event.event == "SessionEnd" {
            guard pane.hookSession != nil else { return }
            pane.hookSession = nil
            scheduleSave()
        } else if let session = event.session, pane.hookSession?.id != session {
            pane.hookSession = (session, event.transcript)
            pane.resumable = nil
            scheduleSave()
        }
    }

    /// Which Claude session the process scan found in each pane, as last saved. A change saves.
    private var savedSessionSignature = ""

    private func agentsUpdated() {
        // A pane where the scan finds Claude running no longer needs its restored resume offer.
        for tab in allTabs {
            for pane in tab.panes where pane.resumable != nil {
                if AgentMonitor.shared.sessions.contains(where: { $0.tabID == tab.id && ($0.paneID == pane.id || tab.panes.count == 1) }) {
                    pane.resumable = nil
                }
            }
        }
        let signature = allTabs.flatMap { tab in tab.panes.map { "\($0.id):\(Self.claude(in: $0, of: tab)?.sessionID ?? "-")" } }
            .joined(separator: ",")
        guard signature != savedSessionSignature else { return }
        savedSessionSignature = signature
        scheduleSave()
    }

    /// Applies one event from Claude's hooks to its tab.
    func handleHook(_ event: ClaudeHooks.Event) {
        guard let id = event.tab.flatMap(UUID.init(uuidString:)), let tab = tab(id: id) else { return }
        recordSession(event, in: tab)
        var state = tab.claudeHook ?? ClaudeHookState()
        state.sessionID = event.session ?? state.sessionID
        state.updated = Date()
        switch event.event {
        case "SessionStart":
            state.phase = .idle
            state.activity = nil
        case "UserPromptSubmit":
            state.phase = .working
            state.activity = nil
            tab.needsAttention = false
        case "PreToolUse":
            state.phase = .working
            state.activity = event.activity
            tab.needsAttention = false
        case "PermissionRequest":
            state.phase = .needsYou
            state.activity = event.activity.map { "Asking to: \($0)" } ?? "Asking for permission"
            requestAttention(tab, title: "Claude needs your permission", body: event.activity ?? tab.displayTitle)
        case "Notification":
            state.phase = .needsYou
            state.activity = event.message
            requestAttention(tab, title: "Claude is waiting for you", body: event.message ?? tab.displayTitle)
        case "Stop":
            state.phase = .idle
            state.activity = nil
        case "SessionEnd":
            tab.claudeHook = nil
            changed(save: false)
            return
        default:
            return
        }
        tab.claudeHook = state
        changed(save: false)
    }

    private func requestAttention(_ tab: Tab, title: String, body: String) {
        let inFront = NSApp.isActive && tab.id == activeTab?.id
        guard !inFront else { return }
        tab.needsAttention = true
        AttentionNotifier.notify(tab: tab, title: title, body: body)
        changed(save: false)
    }

    private func changed(save: Bool = true) {
        NotificationCenter.default.post(name: Self.didChange, object: self)
        let waiting = allTabs.filter(\.needsAttention).count
        NSApp.dockTile.badgeLabel = waiting > 0 ? "\(waiting)" : nil
        if save { scheduleSave() }
    }

    static let defaultBaseName = "Dork"

    /// "Dork", then "Dork 2", "Dork 3"… for home-folder workspaces; the folder name for others.
    func defaultName(for folder: String) -> String {
        let base = folder == NSHomeDirectory() ? Self.defaultBaseName : (folder as NSString).lastPathComponent
        let taken = Set(workspaces.map(\.name))
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    // MARK: Saving

    struct Saved: Codable {
        struct SavedWorkspace: Codable {
            var id: UUID
            var name: String
            var folder: String
            var tabDirectories: [String]
            var activeTabIndex: Int?
            /// Per tab (same order as `tabDirectories`): the Claude session running in it, if any.
            var tabClaude: [SavedClaude?]?
            /// Per tab: the name the user gave it, if any.
            var tabNames: [String?]?
            /// True when `name` is the user's own name (not a default like "Dork 2").
            var isCustomName: Bool?
            /// Per tab: its panes (folders, Claude sessions, splits). Older files don't have it:
            /// those tabs reopen as one pane from `tabDirectories` and `tabClaude`.
            var tabLayouts: [SavedPane]?
            /// The layout: groups (splits), each with its tabs. Older files don't have it; their tabs
            /// (`tabDirectories`, `tabLayouts`) reopen in one group.
            var groups: SavedGroup?
            /// Paused: the tabs above are saved, not open. When it was paused and what that freed.
            var pausedAt: Date?
            var pausedTitle: String?
            var freedMemory: UInt64?
        }
        /// A pane, or a split of two (`children`) side by side or stacked.
        struct SavedPane: Codable {
            var directory: String?
            var claude: SavedClaude?
            var focused: Bool?
            var sideBySide: Bool?
            var ratio: Double?
            var children: [SavedPane]?
        }
        /// A group with its tabs (each a single-pane `SavedPane`), or a split of two (`children`).
        struct SavedGroup: Codable {
            var tabs: [SavedPane]?
            var names: [String?]?
            var active: Int?
            var focused: Bool?
            var sideBySide: Bool?
            var ratio: Double?
            var children: [SavedGroup]?

            var allTabs: [SavedPane] { (tabs ?? []) + (children ?? []).flatMap(\.allTabs) }
            var allNames: [String?] {
                let own = (tabs ?? []).indices.map { (names ?? [])[safe: $0] ?? nil }
                return own + (children ?? []).flatMap(\.allNames)
            }
        }
        struct SavedClaude: Codable {
            var sessionID: String?
            var configDirectory: String?
            var directory: String
        }
        var workspaces: [SavedWorkspace]
        var activeWorkspaceID: UUID?
    }

    private static let saveURL = TerminalConfigFile.directory.appendingPathComponent("workspaces.json")

    /// Reopens saved workspaces with a fresh shell in each saved tab directory.
    func restore() {
        if let data = try? Data(contentsOf: Self.saveURL),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            for item in saved.workspaces {
                let folder = FileManager.default.fileExists(atPath: item.folder) ? item.folder : NSHomeDirectory()
                let workspace = Workspace(id: item.id, name: item.name, folder: folder)
                // Files saved before custom names existed: default-looking names follow the tab title.
                let looksDefault = item.name == "Home" || item.name.range(of: #"^Dork( [0-9]+)?$"#, options: .regularExpression) != nil
                if item.isCustomName ?? !looksDefault { workspace.customName = item.name }
                workspaces.append(workspace)
                let groups = item.groups ?? Self.legacyGroup(item)
                if let pausedAt = item.pausedAt {
                    // Paused workspaces stay paused across launches: nothing is opened.
                    workspace.paused = PausedWorkspace(groups: groups, title: item.pausedTitle ?? workspace.name,
                                                       pausedAt: pausedAt, freedMemory: item.freedMemory ?? 0)
                    continue
                }
                restoreLayout(groups, into: workspace)
            }
            activeWorkspaceID = saved.activeWorkspaceID
        }
        if workspaces.isEmpty { addWorkspace() }
        changed(save: false)
    }

    /// Rebuilds a workspace's groups and tabs from a saved layout.
    private func restoreLayout(_ saved: Saved.SavedGroup, into workspace: Workspace) {
        var focused: TabGroup?
        func build(_ node: Saved.SavedGroup) -> GroupTree? {
            if let children = node.children, children.count == 2 {
                let first = build(children[0]), second = build(children[1])
                guard let first else { return second }
                guard let second else { return first }
                return .split(id: UUID(), sideBySide: node.sideBySide ?? true, ratio: CGFloat(min(max(node.ratio ?? 0.5, 0.1), 0.9)),
                              first: first, second: second)
            }
            let tabs = node.tabs ?? []
            guard !tabs.isEmpty else { return nil }
            let group = newGroup(in: workspace)
            for (index, layout) in tabs.enumerated() {
                let tab = Self.restoredTab(layout, folder: workspace.folder)
                tab.customTitle = node.names?[safe: index] ?? nil
                wire(tab)
                tab.group = group
                tab.workspace = workspace
                group.tabs.append(tab)
            }
            group.activeTabID = (node.active.flatMap { group.tabs[safe: $0] } ?? group.tabs.first)?.id
            if node.focused == true { focused = group }
            return .group(group)
        }
        workspace.layout = build(saved)
        workspace.focusedGroupID = (focused ?? workspace.groups.first)?.id
    }

    /// Files from before groups: their tabs reopen in one group. A tab that had panes split inside it
    /// becomes one tab per pane, so no folder or Claude session is lost.
    private static func legacyGroup(_ item: Saved.SavedWorkspace) -> Saved.SavedGroup {
        func leaves(_ node: Saved.SavedPane) -> [Saved.SavedPane] {
            guard let children = node.children, !children.isEmpty else { return [node] }
            return children.flatMap(leaves)
        }
        var tabs: [Saved.SavedPane] = []
        var names: [String?] = []
        var active: Int?
        for (index, directory) in item.tabDirectories.enumerated() {
            let layout = item.tabLayouts?[safe: index] ?? Saved.SavedPane(directory: directory, claude: item.tabClaude?[safe: index] ?? nil)
            let parts = leaves(layout)
            if index == item.activeTabIndex { active = tabs.count + (parts.firstIndex { $0.focused == true } ?? 0) }
            for (part, pane) in parts.enumerated() {
                tabs.append(Saved.SavedPane(directory: pane.directory, claude: pane.claude))
                names.append(part == 0 ? (item.tabNames?[safe: index] ?? nil) : nil)
            }
        }
        return Saved.SavedGroup(tabs: tabs, names: names, active: active, focused: true)
    }

    /// A tab rebuilt from its saved pane: its folder (or the workspace folder if it is gone), and its
    /// Claude session ready to resume.
    private static func restoredTab(_ layout: Saved.SavedPane, folder: String) -> Tab {
        let fm = FileManager.default
        var cwd = layout.directory.flatMap { fm.fileExists(atPath: $0) ? $0 : nil } ?? folder
        var input: String?
        if let claude = layout.claude, Settings.restoreSessions != .off {
            if fm.fileExists(atPath: claude.directory) { cwd = claude.directory }
            input = resumeInput(claude)
        }
        return Tab { tabID in
            let pane = Pane(cwd: cwd, tabID: tabID, input: input)
            if let claude = layout.claude, input != nil {
                pane.resumable = (claude.sessionID, claude.configDirectory, claude.directory)
            }
            return pane
        }
    }

    /// The Claude session in a pane: the one the process scan found there, else (one pane only) the
    /// tab's, else what its hooks reported.
    static func claude(in pane: Pane, of tab: Tab) -> Saved.SavedClaude? {
        let sessions = AgentMonitor.shared.sessions.filter { $0.tabID == tab.id }
        if let session = sessions.first(where: { $0.paneID == pane.id })
            ?? (tab.panes.count == 1 ? sessions.first(where: { $0.paneID == nil }) : nil) {
            return Saved.SavedClaude(sessionID: session.sessionID, configDirectory: session.configDirectory, directory: session.directory)
        }
        if let hook = pane.hookSession {
            return Saved.SavedClaude(sessionID: hook.id, configDirectory: hook.transcript.flatMap(configDirectory(fromTranscript:)),
                                     directory: pane.cwd)
        }
        if let resume = pane.resumable {
            return Saved.SavedClaude(sessionID: resume.id, configDirectory: resume.configDirectory, directory: resume.directory)
        }
        return nil
    }

    /// `<config>/projects/<folder>/<id>.jsonl` → `<config>`, or nil for the default `~/.claude`.
    private static func configDirectory(fromTranscript path: String) -> String? {
        let config = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let isDefault = config.standardizedFileURL.path == URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude").path
        return isDefault ? nil : config.standardizedFileURL.path
    }

    private static func savedTab(_ tab: Tab) -> Saved.SavedPane {
        Saved.SavedPane(directory: tab.focusedPane.cwd, claude: claude(in: tab.focusedPane, of: tab))
    }

    static func savedGroups(_ tree: GroupTree, of workspace: Workspace) -> Saved.SavedGroup {
        switch tree {
        case .group(let group):
            return Saved.SavedGroup(tabs: group.tabs.map(savedTab), names: group.tabs.map(\.customTitle),
                                    active: group.tabs.firstIndex { $0.id == group.activeTabID },
                                    focused: group.id == workspace.focusedGroup?.id ? true : nil)
        case .split(_, let sideBySide, let ratio, let first, let second):
            return Saved.SavedGroup(sideBySide: sideBySide, ratio: Double(ratio),
                                    children: [savedGroups(first, of: workspace), savedGroups(second, of: workspace)])
        }
    }

    /// "Ready to resume" types the command and waits for Return; "Resume automatically" runs it.
    private static func resumeInput(_ claude: Saved.SavedClaude) -> String {
        let command = AgentMonitor.resumeCommand(sessionID: claude.sessionID, configDirectory: claude.configDirectory)
        return Settings.restoreSessions == .automatic ? command : command.trimmingCharacters(in: .newlines)
    }

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated {
                self?.saveScheduled = false
                self?.saveNow()
            }
        }
    }

    func saveNow() {
        let saved = Saved(
            workspaces: workspaces.map { workspace in
                let groups = workspace.paused?.groups ?? workspace.layout.map { Self.savedGroups($0, of: workspace) }
                // The flat fields are for older Dork versions reading this file: every tab, in order.
                let flat = groups?.allTabs ?? []
                let activeIndex = workspace.isPaused ? nil : workspace.tabs.firstIndex { $0 === workspace.activeTab }
                return Saved.SavedWorkspace(
                    id: workspace.id,
                    name: workspace.customName ?? workspace.name,
                    folder: workspace.folder,
                    tabDirectories: flat.map { $0.directory ?? workspace.folder },
                    activeTabIndex: activeIndex,
                    tabClaude: flat.map(\.claude),
                    tabNames: groups?.allNames ?? [],
                    isCustomName: workspace.customName != nil,
                    tabLayouts: flat,
                    groups: groups,
                    pausedAt: workspace.paused?.pausedAt,
                    pausedTitle: workspace.paused?.title,
                    freedMemory: workspace.paused?.freedMemory
                )
            },
            activeWorkspaceID: activeWorkspaceID
        )
        guard let data = try? JSONEncoder().encode(saved) else { return }
        do {
            try FileManager.default.createDirectory(at: TerminalConfigFile.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: Self.saveURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.saveURL.path)
        } catch {
            NSLog("Dork: could not save workspaces: \(error.localizedDescription)")
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
