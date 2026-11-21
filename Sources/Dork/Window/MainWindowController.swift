import AppKit

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1360, height: 840),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Dork"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.background
        window.minSize = NSSize(width: 900, height: 520)
        window.tabbingMode = .disallowed
        window.contentViewController = MainSplitViewController()
        window.center()
        window.setFrameAutosaveName("DorkMainWindow")
        self.init(window: window)
        window.delegate = self
        // Panel toggles live in the real title bar so they stay clickable when the panels are hidden.
        addTitlebarButton(symbol: "sidebar.left", tooltip: "Show or Hide Sidebar (⌘B)",
                          action: #selector(MainSplitViewController.toggleWorkspaceSidebar(_:)), side: .leading)
        addTitlebarButton(symbol: "sidebar.right", tooltip: "Show or Hide Right Panel (⌘\\)",
                          action: #selector(MainSplitViewController.toggleRightPanel(_:)), side: .trailing)
    }

    private func addTitlebarButton(symbol: String, tooltip: String, action: Selector, side: NSLayoutConstraint.Attribute) {
        let button = Theme.iconButton(symbol, tooltip: tooltip, action: action, target: nil)
        button.frame = NSRect(x: side == .leading ? 6 : 0, y: 0, width: 28, height: 28)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 28))
        container.addSubview(button)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = container
        accessory.layoutAttribute = side
        window?.addTitlebarAccessoryViewController(accessory)
    }

    /// Dork is one window; closing it quits, with the same confirmation as ⌘Q.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }
}
