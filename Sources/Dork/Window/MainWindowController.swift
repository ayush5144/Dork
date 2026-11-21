import AppKit

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    /// Saved under a new name so earlier, smaller saved sizes don't come back.
    private static let frameName = "DorkWindow"
    /// Smaller saved frames than this are ignored in favor of the default.
    private static let minimumRestored = NSSize(width: 1000, height: 640)

    /// Default size: most of the screen, centered (about 1265 × 840 on a 14" MacBook, like cmux),
    /// capped on large displays.
    private static func defaultFrame() -> NSRect {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(visible.width * 0.86, 1680), height: min(visible.height * 0.88, 1080))
        return NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
    }

    convenience init() {
        let window = NSWindow(
            contentRect: Self.defaultFrame(),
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
        window.setFrame(Self.defaultFrame(), display: false)
        // Restore the user's last size, unless it is missing or too small.
        if window.setFrameUsingName(Self.frameName),
           window.frame.width < Self.minimumRestored.width || window.frame.height < Self.minimumRestored.height {
            window.setFrame(Self.defaultFrame(), display: false)
        }
        window.setFrameAutosaveName(Self.frameName)
        self.init(window: window)
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(appearanceChanged), name: Appearance.didChange, object: nil)
        // Panel toggles live in the real title bar so they stay clickable when the panels are hidden.
        addTitlebarButton(symbol: "sidebar.left", tooltip: "Show or Hide Sidebar (⌘B)",
                          action: #selector(MainSplitViewController.toggleWorkspaceSidebar(_:)), side: .leading)
        addTitlebarButton(symbol: "plus", tooltip: "New Workspace (⌘N)",
                          action: #selector(MainSplitViewController.newWorkspace(_:)), side: .leading)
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

    /// A new theme: rebuild every view from the new palette, so nothing keeps an old color.
    /// Terminals (owned by their tabs) move into the new views untouched; the window keeps its frame.
    @objc private func appearanceChanged() {
        guard let window else { return }
        let frame = window.frame
        window.backgroundColor = Theme.background
        window.contentViewController = MainSplitViewController()
        window.setFrame(frame, display: true)
        // The title-bar buttons live outside the content and are kept: recolor them.
        for accessory in window.titlebarAccessoryViewControllers {
            for case let button as NSButton in accessory.view.subviews { button.contentTintColor = Theme.muted }
        }
        DispatchQueue.main.async {
            NSApp.sendAction(#selector(MainSplitViewController.focusTerminal(_:)), to: nil, from: nil)
        }
    }

    /// Closing the window is not quitting: the window hides, Dork stays in the Dock, and every shell and
    /// Claude session keeps running (hidden terminals stop drawing; "needs you" notifications still come).
    /// Clicking the Dock icon brings it back as it was. ⌘Q quits, and asks first if something is running.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}
