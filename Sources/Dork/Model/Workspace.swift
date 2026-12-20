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

/// One tab inside a workspace: one terminal, or several side by side or stacked (panes).
@MainActor
final class Tab {
    let id: UUID
    /// The focused pane's title and folder (what the tab bar, workspace card and Files follow).
    var title: String
    /// Current directory, reported by the shell. Starts as the directory the tab opened in.
    var cwd: String
    /// How the panes are laid out; `panes` lists them.
    var tree: PaneTree
    var focusedPaneID: UUID
    /// The view showing the panes; the terminal area puts it on screen.
    let paneContainer = PaneContainerView()
    /// Set when the program in this tab asks for the user (desktop notification or bell)
    /// while the tab is not in front. Cleared when the user looks at or types into it.
    var needsAttention = false
    weak var workspace: Workspace?
    /// What Claude's hooks last reported for this tab (exact state), if hooks are on.
    var claudeHook: ClaudeHookState?

    var panes: [Pane] { tree.panes }
    var focusedPane: Pane { panes.first { $0.id == focusedPaneID } ?? panes[0] }
    /// The focused pane's terminal: where typing, search, ⌘K and inserted paths go.
    var surface: TerminalSurfaceView { focusedPane.surface }
    /// Set when the first pane's shell first reports in (at its first prompt).
    var hasShownPrompt: Bool { panes.first?.hasShownPrompt ?? false }

    /// Whether closing this tab should ask first: true if any pane is running something.
    var needsConfirmBeforeClosing: Bool { panes.contains { $0.needsConfirmBeforeClosing } }

    convenience init(cwd: String, initialInput: String? = nil) {
        self.init { tabID in (.pane(Pane(cwd: cwd, tabID: tabID, input: initialInput)), 0) }
    }

    /// A tab whose panes `makeTree` creates (given the tab's ID, which every pane's shell needs),
    /// with the index of the focused pane in reading order.
    init(makeTree: (UUID) -> (PaneTree, Int)) {
        id = UUID()
        let (built, focusedIndex) = makeTree(id)
        tree = built
        let panes = tree.panes
        let focused = panes[min(max(focusedIndex, 0), panes.count - 1)]
        focusedPaneID = focused.id
        cwd = focused.cwd
        title = focused.title
        paneContainer.show(tree, focused: focused.id)
    }

    /// Redraws the panes after the layout changed.
    func layoutPanes() { paneContainer.show(tree, focused: focusedPaneID) }

    /// Short name for the tab bar: the shell's title, or the folder name.
    /// A name the user gave the tab. When set, it replaces the title the shell or program sets.
    var customTitle: String?

    /// Short name for the tab bar: the user's name, else the shell's title, else the folder name.
    var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? (cwd as NSString).lastPathComponent : trimmed
    }
}

/// A paused workspace's tabs, saved so they can be reopened, and what pausing freed.
struct PausedWorkspace {
    var layouts: [WorkspaceStore.Saved.SavedPane]
    var names: [String?]
    var activeIndex: Int?
    /// The name the card showed when paused (it followed the active tab's title).
    var title: String
    var pausedAt: Date
    var freedMemory: UInt64
    var tabCount: Int { layouts.count }
    var claudeCount: Int {
        func count(_ node: WorkspaceStore.Saved.SavedPane) -> Int {
            (node.claude != nil ? 1 : 0) + (node.children ?? []).reduce(0) { $0 + count($1) }
        }
        return layouts.reduce(0) { $0 + count($1) }
    }
}

/// A folder plus the tabs open in it.
@MainActor
final class Workspace {
    let id: UUID
    /// Fallback name ("Dork", "Dork 2") when there is no tab title to follow.
    var name: String
    /// A name the user gave the workspace. When nil, the workspace is named after its active tab's
    /// title, like cmux: `~` for a shell at home, Claude's task title while Claude works.
    var customName: String?
    var folder: String
    var tabs: [Tab] = []
    var activeTabID: UUID?
    /// Set while the workspace is paused: its tabs are saved here and their processes are closed.
    var paused: PausedWorkspace?
    var isPaused: Bool { paused != nil }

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
    }

    var activeTab: Tab? { tabs.first { $0.id == activeTabID } ?? tabs.first }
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
        workspace.tabs.removeAll()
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

    @discardableResult
    func addTab(to workspace: Workspace? = nil, cwd: String? = nil, initialInput: String? = nil) -> Tab? {
        // No workspace left (all closed): ⌘T starts a new one.
        guard let workspace = workspace ?? activeWorkspace else {
            let created = addWorkspace(openTab: false)
            return addTab(to: created, cwd: cwd, initialInput: initialInput)
        }
        // A new tab in a paused workspace wakes it up first.
        if workspace.isPaused { resume(workspace) }
        let directory = cwd ?? workspace.activeTab?.cwd ?? workspace.folder
        let tab = Tab(cwd: directory, initialInput: initialInput)
        tab.workspace = workspace
        wire(tab)
        // New tabs open to the right of the current one.
        if let current = workspace.activeTab, let index = workspace.tabs.firstIndex(where: { $0.id == current.id }) {
            workspace.tabs.insert(tab, at: index + 1)
        } else {
            workspace.tabs.append(tab)
        }
        workspace.activeTabID = tab.id
        activeWorkspaceID = workspace.id
        changed()
        return tab
    }

    func close(_ tab: Tab) {
        guard let workspace = tab.workspace, let index = workspace.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.paneContainer.removeFromSuperview()
        workspace.tabs.remove(at: index)
        if workspace.activeTabID == tab.id {
            // Like browsers: focus the tab to the right, or the new last tab.
            workspace.activeTabID = (workspace.tabs.indices.contains(index) ? workspace.tabs[index] : workspace.tabs.last)?.id
        }
        // A workspace is its terminals: closing the last one closes the workspace. The only workspace
        // stays, empty, with a New Tab prompt (opening a replacement silently looked like close did nothing).
        if workspace.tabs.isEmpty, workspaces.count > 1 {
            close(workspace)
            return
        }
        changed()
    }

    func select(_ tab: Tab) {
        guard let workspace = tab.workspace else { return }
        workspace.activeTabID = tab.id
        activeWorkspaceID = workspace.id
        tab.needsAttention = false
        changed()
    }

    func selectTab(at index: Int) {
        guard let workspace = activeWorkspace else { return }
        // ⌘9 always means the last tab, like browsers.
        let target = index == 8 ? workspace.tabs.last : (workspace.tabs.indices.contains(index) ? workspace.tabs[index] : nil)
        if let target { select(target) }
    }

    func cycleTab(by offset: Int) {
        guard let workspace = activeWorkspace, let current = workspace.activeTab,
              let index = workspace.tabs.firstIndex(where: { $0.id == current.id }) else { return }
        let count = workspace.tabs.count
        select(workspace.tabs[(index + offset + count) % count])
    }

    /// Names a tab. An empty name goes back to the title the shell sets.
    func rename(_ tab: Tab, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        tab.customTitle = trimmed.isEmpty ? nil : trimmed
        changed()
    }

    /// Drag to reorder: moves a tab to `index` within its workspace.
    func moveTab(_ tab: Tab, to index: Int) {
        guard let workspace = tab.workspace, let from = workspace.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let target = max(0, min(index, workspace.tabs.count - 1))
        guard target != from else { return }
        workspace.tabs.remove(at: from)
        workspace.tabs.insert(tab, at: target)
        changed()
    }

    /// Drag a tab onto another workspace's card: it moves there (terminals keep running) and opens.
    /// A workspace left without tabs closes, like closing its last tab would.
    func moveTab(_ tab: Tab, toWorkspace target: Workspace) {
        guard let source = tab.workspace, source !== target, let index = source.tabs.firstIndex(where: { $0 === tab }) else { return }
        if target.isPaused { resume(target) }
        source.tabs.remove(at: index)
        if source.activeTabID == tab.id {
            source.activeTabID = (source.tabs.indices.contains(index) ? source.tabs[index] : source.tabs.last)?.id
        }
        tab.workspace = target
        target.tabs.append(tab)
        target.activeTabID = tab.id
        activeWorkspaceID = target.id
        if source.tabs.isEmpty, !source.isPaused, workspaces.count > 1 {
            close(source)
            return
        }
        changed()
    }

    /// Drag to reorder: moves a workspace to `index` in the sidebar.
    func moveWorkspace(from: Int, to index: Int) {
        guard workspaces.indices.contains(from) else { return }
        let workspace = workspaces.remove(at: from)
        workspaces.insert(workspace, at: max(0, min(index, workspaces.count)))
        changed()
    }

    func moveTab(_ tab: Tab, by offset: Int) {
        guard let workspace = tab.workspace, let index = workspace.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let target = index + offset
        guard workspace.tabs.indices.contains(target) else { return }
        workspace.tabs.swapAt(index, target)
        changed()
    }

    // MARK: Pausing

    /// Saves the workspace's tabs (names, splits, folders, each pane's Claude session) and closes them,
    /// so it uses no memory. The card stays, marked paused; `resume` reopens everything.
    func pause(_ workspace: Workspace) {
        guard !workspace.isPaused, !workspace.tabs.isEmpty else { return }
        let freed = workspace.memoryInUse
        workspace.paused = PausedWorkspace(
            layouts: workspace.tabs.map { Self.savedLayout($0.tree, of: $0) },
            names: workspace.tabs.map(\.customTitle),
            activeIndex: workspace.tabs.firstIndex { $0.id == workspace.activeTabID },
            title: workspace.displayName,
            pausedAt: Date(),
            freedMemory: freed
        )
        // Dropping the tabs frees their terminals, which ends the shells and what runs in them.
        for tab in workspace.tabs { tab.paneContainer.removeFromSuperview() }
        workspace.tabs.removeAll()
        workspace.activeTabID = nil
        changed()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { AgentMonitor.shared.refresh() } }
    }

    /// Reopens a paused workspace's tabs; Claude panes come back ready to resume their conversations.
    func resume(_ workspace: Workspace) {
        guard let paused = workspace.paused else { return }
        workspace.paused = nil
        for (index, layout) in paused.layouts.enumerated() {
            let tab = Self.restoredTab(layout, folder: workspace.folder)
            tab.customTitle = paused.names[safe: index] ?? nil
            tab.workspace = workspace
            wire(tab)
            workspace.tabs.append(tab)
        }
        if workspace.tabs.isEmpty { workspace.tabs.append(Tab(cwd: workspace.folder)); wire(workspace.tabs[0]); workspace.tabs[0].workspace = workspace }
        let active = paused.activeIndex.flatMap { workspace.tabs[safe: $0] } ?? workspace.tabs.first
        workspace.activeTabID = active?.id
        activeWorkspaceID = workspace.id
        changed()
    }

    // MARK: Panes

    /// Splits the focused pane: a new shell in the same folder, to the right (`sideBySide`) or below.
    @discardableResult
    func split(_ tab: Tab, sideBySide: Bool) -> Pane {
        let current = tab.focusedPane
        let pane = Pane(cwd: current.cwd, tabID: tab.id)
        tab.tree = tab.tree.splitting(current, with: pane, sideBySide: sideBySide)
        wire(pane, in: tab)
        tab.focusedPaneID = pane.id
        tab.layoutPanes()
        changed()
        focus(pane, in: tab)
        return pane
    }

    /// Closes one pane. The last pane closes the tab.
    func close(_ pane: Pane, in tab: Tab) {
        guard let remaining = tab.tree.removing(pane) else { close(tab); return }
        let panes = tab.panes
        let index = panes.firstIndex { $0 === pane } ?? 0
        tab.tree = remaining
        pane.surface.removeFromSuperview()
        if tab.focusedPaneID == pane.id {
            let left = remaining.panes
            tab.focusedPaneID = left[max(0, min(index - 1, left.count - 1))].id
        }
        tab.layoutPanes()
        paneFocusChanged(tab)
        if tab.id == activeTab?.id { focus(tab.focusedPane, in: tab) }
    }

    /// Moves focus to the next/previous pane (`offset`), or to the one in a direction.
    func focusPane(in tab: Tab, offset: Int) {
        let panes = tab.panes
        guard panes.count > 1, let index = panes.firstIndex(where: { $0.id == tab.focusedPaneID }) else { return }
        focus(panes[(index + offset + panes.count) % panes.count], in: tab)
    }

    func focusPane(in tab: Tab, toward direction: NSRectEdge) {
        guard let target = tab.paneContainer.neighbor(of: tab.focusedPane, in: direction, among: tab.panes) else { return }
        focus(target, in: tab)
    }

    private func focus(_ pane: Pane, in tab: Tab) {
        if let window = pane.surface.window { window.makeFirstResponder(pane.surface) }
        if tab.focusedPaneID != pane.id {
            tab.focusedPaneID = pane.id
            paneFocusChanged(tab)
        }
    }

    /// The tab follows its focused pane: title, folder, dimming.
    private func paneFocusChanged(_ tab: Tab) {
        let pane = tab.focusedPane
        tab.title = pane.title
        tab.cwd = pane.cwd
        tab.paneContainer.setFocused(pane.id, panes: tab.panes)
        changed()
    }

    private func wire(_ tab: Tab) {
        tab.paneContainer.onRatioChange = { [weak tab] id, ratio in
            guard let tab else { return }
            tab.tree = tab.tree.settingRatio(ratio, of: id)
        }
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
            // Every pane's folder is saved, focused or not.
            guard tab.focusedPaneID == pane.id else { self?.scheduleSave(); return }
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
        surface.onFocus = { [weak self, weak tab, weak pane] in
            guard let self, let tab, let pane else { return }
            if tab.focusedPaneID != pane.id {
                tab.focusedPaneID = pane.id
                paneFocusChanged(tab)
            }
            guard tab.needsAttention else { return }
            tab.needsAttention = false
            changed(save: false)
        }
        surface.onProcessExit = { [weak self, weak tab, weak pane] in
            guard let tab, let pane else { return }
            self?.close(pane, in: tab)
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
                if let pausedAt = item.pausedAt {
                    // Paused workspaces stay paused across launches: nothing is opened.
                    workspace.paused = PausedWorkspace(
                        layouts: item.tabLayouts ?? item.tabDirectories.map { Saved.SavedPane(directory: $0) },
                        names: item.tabNames ?? [], activeIndex: item.activeTabIndex,
                        title: item.pausedTitle ?? workspace.name, pausedAt: pausedAt, freedMemory: item.freedMemory ?? 0)
                    continue
                }
                for (index, directory) in item.tabDirectories.enumerated() {
                    let layout = item.tabLayouts?[safe: index]
                        ?? Saved.SavedPane(directory: directory, claude: item.tabClaude?[safe: index] ?? nil)
                    let tab = Self.restoredTab(layout, folder: folder)
                    tab.customTitle = item.tabNames?[safe: index] ?? nil
                    tab.workspace = workspace
                    wire(tab)
                    workspace.tabs.append(tab)
                }
                if let index = item.activeTabIndex, workspace.tabs.indices.contains(index) {
                    workspace.activeTabID = workspace.tabs[index].id
                }
            }
            activeWorkspaceID = saved.activeWorkspaceID
        }
        if workspaces.isEmpty { addWorkspace() }
        changed(save: false)
    }

    /// A tab rebuilt from its saved panes: each pane's folder (or the workspace folder if it is gone),
    /// its Claude session ready to resume, the split sizes and the focused pane.
    private static func restoredTab(_ layout: Saved.SavedPane, folder: String) -> Tab {
        let fm = FileManager.default
        var focusedIndex = 0, count = 0
        func build(_ node: Saved.SavedPane, tabID: UUID) -> PaneTree {
            if let children = node.children, children.count == 2 {
                return .split(id: UUID(), sideBySide: node.sideBySide ?? true,
                              ratio: CGFloat(min(max(node.ratio ?? 0.5, 0.1), 0.9)),
                              first: build(children[0], tabID: tabID), second: build(children[1], tabID: tabID))
            }
            var cwd = node.directory.flatMap { fm.fileExists(atPath: $0) ? $0 : nil } ?? folder
            var input: String?
            if let claude = node.claude, Settings.restoreSessions != .off {
                if fm.fileExists(atPath: claude.directory) { cwd = claude.directory }
                input = resumeInput(claude)
            }
            if node.focused == true { focusedIndex = count }
            count += 1
            let pane = Pane(cwd: cwd, tabID: tabID, input: input)
            if let claude = node.claude, input != nil {
                pane.resumable = (claude.sessionID, claude.configDirectory, claude.directory)
            }
            return .pane(pane)
        }
        // A split saved without two parts reopens as one pane rather than failing.
        return Tab { tabID in
            let tree = build(layout, tabID: tabID)
            return (tree, focusedIndex)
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

    private static func firstDirectory(_ node: Saved.SavedPane) -> String? {
        node.directory ?? node.children?.lazy.compactMap(firstDirectory).first
    }

    private static func savedLayout(_ tree: PaneTree, of tab: Tab) -> Saved.SavedPane {
        switch tree {
        case .pane(let pane):
            return Saved.SavedPane(directory: pane.cwd, claude: claude(in: pane, of: tab), focused: pane.id == tab.focusedPaneID ? true : nil)
        case .split(_, let sideBySide, let ratio, let first, let second):
            return Saved.SavedPane(sideBySide: sideBySide, ratio: Double(ratio), children: [savedLayout(first, of: tab), savedLayout(second, of: tab)])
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
                if let paused = workspace.paused {
                    return Saved.SavedWorkspace(
                        id: workspace.id, name: workspace.customName ?? workspace.name, folder: workspace.folder,
                        tabDirectories: paused.layouts.map { Self.firstDirectory($0) ?? workspace.folder },
                        activeTabIndex: paused.activeIndex, tabClaude: nil, tabNames: paused.names,
                        isCustomName: workspace.customName != nil, tabLayouts: paused.layouts,
                        pausedAt: paused.pausedAt, pausedTitle: paused.title, freedMemory: paused.freedMemory)
                }
                return Saved.SavedWorkspace(
                    id: workspace.id,
                    name: workspace.customName ?? workspace.name,
                    folder: workspace.folder,
                    tabDirectories: workspace.tabs.map(\.cwd),
                    activeTabIndex: workspace.tabs.firstIndex { $0.id == workspace.activeTabID },
                    // For older Dork versions reading this file: the focused pane's session.
                    tabClaude: workspace.tabs.map { Self.claude(in: $0.focusedPane, of: $0) },
                    tabNames: workspace.tabs.map(\.customTitle),
                    isCustomName: workspace.customName != nil,
                    tabLayouts: workspace.tabs.map { Self.savedLayout($0.tree, of: $0) }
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
