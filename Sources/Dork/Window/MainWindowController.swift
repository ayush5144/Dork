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
    }

    /// Dork is one window; closing it quits, with the same confirmation as ⌘Q.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }
}
