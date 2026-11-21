import AppKit

/// Center pane: tab bar on top, the active tab's terminal below.
/// Every open terminal stays in the view tree so it keeps its size; only the active one is shown.
@MainActor
final class TerminalAreaViewController: NSViewController {
    private let tabBar = TabBarView()
    private let container = NSView()
    private let emptyState = NSStackView()
    private var shownTabID: UUID?

    override func loadView() {
        let root = FilledView(Theme.background)
        tabBar.onSelect = { WorkspaceStore.shared.select($0) }
        tabBar.onClose = { [weak self] tab in self?.requestClose(tab) }
        tabBar.onNewTab = { WorkspaceStore.shared.addTab() }

        let message = Theme.label("No tabs in this workspace", size: 14, weight: .medium, color: Theme.muted)
        let hint = Theme.label("Press ⌘T to open a new tab", size: 12, color: Theme.faint)
        let button = NSButton(title: "New Tab", target: self, action: #selector(newTab))
        button.bezelStyle = .push
        emptyState.orientation = .vertical
        emptyState.spacing = 8
        for view in [message, hint, button] { emptyState.addArrangedSubview(view) }

        for view in [tabBar, container, emptyState] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: Theme.tabBarHeight),
            container.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),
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
        tabBar.update(tabs: workspace?.tabs ?? [], activeID: workspace?.activeTab?.id)
    }

    @objc private func refresh() {
        refreshTabBar()
        let store = WorkspaceStore.shared
        let active = store.activeTab
        for tab in store.allTabs {
            let surface = tab.surface
            if surface.superview !== container {
                container.addSubview(surface)
                surface.pin(to: container)
            }
            surface.setShown(tab.id == active?.id)
        }
        emptyState.isHidden = active != nil
        if active?.id != shownTabID {
            shownTabID = active?.id
            focusTerminal()
        }
    }

    func setPreferredTabWidth(_ width: CGFloat) {
        tabBar.preferredTabWidth = max(140, width)
    }

    /// Gives keyboard focus to the visible terminal.
    func focusTerminal() {
        guard let surface = WorkspaceStore.shared.activeTab?.surface, surface.window != nil else { return }
        view.window?.makeFirstResponder(surface)
    }

    @objc private func newTab() { WorkspaceStore.shared.addTab() }

    /// Closes a tab, asking first if something other than an idle shell is running in it.
    func requestClose(_ tab: Tab) {
        guard tab.surface.needsConfirmBeforeClosing, let window = view.window else {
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
}
