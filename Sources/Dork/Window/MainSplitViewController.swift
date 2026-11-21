import AppKit

/// Three panes: workspace sidebar | tabs + terminal | right panel.
@MainActor
final class MainSplitViewController: NSSplitViewController {
    private let sidebarItem = NSSplitViewItem(sidebarWithViewController: WorkspaceSidebarViewController())
    private let centerItem = NSSplitViewItem(viewController: TerminalAreaViewController())
    private let rightItem = NSSplitViewItem(inspectorWithViewController: RightPanelViewController())

    override func viewDidLoad() {
        super.viewDidLoad()
        sidebarItem.minimumThickness = 220
        sidebarItem.maximumThickness = 420
        centerItem.minimumThickness = 420
        rightItem.minimumThickness = 260
        rightItem.maximumThickness = 560
        addSplitViewItem(sidebarItem)
        addSplitViewItem(centerItem)
        addSplitViewItem(rightItem)
        splitView.autosaveName = "DorkMainSplit"
    }

    // Named differently from NSSplitViewController.toggleSidebar(_:) on purpose.
    @objc func toggleWorkspaceSidebar(_ sender: Any?) {
        sidebarItem.animator().isCollapsed = !sidebarItem.isCollapsed
    }

    @objc func toggleRightPanel(_ sender: Any?) {
        rightItem.animator().isCollapsed = !rightItem.isCollapsed
    }
}
