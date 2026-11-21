import AppKit

@MainActor
enum MainMenu {
    static func build(appDelegate: AppDelegate) -> NSMenu {
        let bar = NSMenu()

        let app = submenu(in: bar, title: "Dork")
        app.addItem(withTitle: "About Dork", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let settings = app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        settings.target = appDelegate
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Dork", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Dork", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = submenu(in: bar, title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let view = submenu(in: bar, title: "View")
        view.addItem(withTitle: "Toggle Sidebar", action: #selector(MainSplitViewController.toggleWorkspaceSidebar(_:)), keyEquivalent: "b")
        view.addItem(withTitle: "Toggle Right Panel", action: #selector(MainSplitViewController.toggleRightPanel(_:)), keyEquivalent: "\\")

        let window = submenu(in: bar, title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = window

        return bar
    }

    private static func submenu(in bar: NSMenu, title: String) -> NSMenu {
        let item = NSMenuItem()
        let menu = NSMenu(title: title)
        item.submenu = menu
        bar.addItem(item)
        return menu
    }
}
