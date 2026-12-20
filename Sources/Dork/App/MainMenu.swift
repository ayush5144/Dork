import AppKit

/// The menu bar. Every shortcut in Dork is defined here, once.
@MainActor
enum MainMenu {
    private typealias Split = MainSplitViewController

    static func build(appDelegate: AppDelegate) -> NSMenu {
        let bar = NSMenu()

        let app = submenu(in: bar, title: "Dork")
        app.addItem(withTitle: "About Dork", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",").target = appDelegate
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Dork", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        item(app, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Dork", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let pauseQuit = app.addItem(withTitle: "Pause All Workspaces and Quit", action: #selector(AppDelegate.pauseAllAndQuit(_:)), keyEquivalent: "q")
        pauseQuit.keyEquivalentModifierMask = [.command, .option]
        pauseQuit.target = appDelegate

        let file = submenu(in: bar, title: "File")
        item(file, "New Tab", #selector(Split.newTab(_:)), "t")
        item(file, "New Claude Tab", #selector(Split.newClaudeTab(_:)), "t", [.command, .option])
        item(file, "New Workspace", #selector(Split.newWorkspace(_:)), "n")
        item(file, "Open Folder as Workspace…", #selector(Split.openFolderAsWorkspace(_:)), "o")
        file.addItem(.separator())
        item(file, "Split Right", #selector(Split.splitRight(_:)), "d")
        item(file, "Split Down", #selector(Split.splitDown(_:)), "d", [.command, .shift])
        file.addItem(.separator())
        // Closes the focused pane first when the tab is split.
        item(file, "Close", #selector(Split.closeTab(_:)), "w")
        item(file, "Close Workspace", #selector(Split.closeWorkspace(_:)), "w", [.command, .shift])
        item(file, "Pause or Resume Workspace", #selector(Split.togglePauseWorkspace(_:)), "")
        file.addItem(.separator())
        item(file, "Rename Tab…", #selector(Split.renameTab(_:)), "")
        item(file, "Rename Workspace…", #selector(Split.renameWorkspace(_:)), "")

        let edit = submenu(in: bar, title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        item(edit, "Clear Screen", #selector(Split.clearScreen(_:)), "k")
        edit.addItem(.separator())
        item(edit, "Find…", #selector(Split.findInTerminal(_:)), "f")
        item(edit, "Find Next", #selector(Split.findNextInTerminal(_:)), "g")
        item(edit, "Find Previous", #selector(Split.findPreviousInTerminal(_:)), "g", [.command, .shift])

        let view = submenu(in: bar, title: "View")
        item(view, "Command Palette…", #selector(Split.showCommandPalette(_:)), "p", [.command, .shift])
        view.addItem(.separator())
        item(view, "Hide Sidebar", #selector(Split.toggleWorkspaceSidebar(_:)), "b")
        item(view, "Hide Right Panel", #selector(Split.toggleRightPanel(_:)), "\\")
        view.addItem(.separator())
        item(view, "Files", #selector(Split.showFiles(_:)), "e", [.command, .shift])
        item(view, "Search Files…", #selector(Split.searchFiles(_:)), "p")
        item(view, "Find", #selector(Split.showFind(_:)), "f", [.command, .shift])
        item(view, "Agents", #selector(Split.showAgents(_:)), "a", [.command, .shift])
        item(view, "History", #selector(Split.showHistory(_:)), "h", [.command, .shift])
        item(view, "Local", #selector(Split.showLocal(_:)), "l", [.command, .shift])
        view.addItem(.separator())
        item(view, "Bigger", #selector(Split.increaseFontSize(_:)), "+")
        item(view, "Smaller", #selector(Split.decreaseFontSize(_:)), "-")
        item(view, "Actual Size", #selector(Split.resetFontSize(_:)), "0")
        view.addItem(.separator())
        item(view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let agents = submenu(in: bar, title: "Agents")
        item(agents, "Show Agents", #selector(Split.showAgents(_:)), "")
        item(agents, "Close Stale Sessions…", #selector(Split.closeStaleSessions(_:)), "")
        item(agents, "Memory by App", #selector(Split.showAllApps(_:)), "")

        let window = submenu(in: bar, title: "Window")
        // Hides the window; sessions keep running. (⌘W closes a tab, ⌘Q quits.)
        item(window, "Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .option])
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        item(window, "Show Next Tab", #selector(Split.nextTab(_:)), "]", [.command, .shift])
        item(window, "Show Previous Tab", #selector(Split.previousTab(_:)), "[", [.command, .shift])
        item(window, "Move Tab Right", #selector(Split.moveTabRight(_:)), "]", [.command, .option, .shift])
        item(window, "Move Tab Left", #selector(Split.moveTabLeft(_:)), "[", [.command, .option, .shift])
        item(window, "Next Pane", #selector(Split.nextPane(_:)), "]")
        item(window, "Previous Pane", #selector(Split.previousPane(_:)), "[")
        item(window, "Pane on the Left", #selector(Split.focusPaneLeft(_:)), String(UnicodeScalar(NSLeftArrowFunctionKey)!), [.command, .option])
        item(window, "Pane on the Right", #selector(Split.focusPaneRight(_:)), String(UnicodeScalar(NSRightArrowFunctionKey)!), [.command, .option])
        item(window, "Show Next Workspace", #selector(Split.nextWorkspace(_:)), String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .option])
        item(window, "Show Previous Workspace", #selector(Split.previousWorkspace(_:)), String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .option])
        window.addItem(.separator())
        let tabs = NSMenu(title: "Select Tab")
        for number in 1...9 {
            let entry = item(tabs, number == 9 ? "Last Tab" : "Tab \(number)", #selector(Split.selectTab(_:)), "\(number)")
            entry.tag = number
        }
        window.addItem(withTitle: "Select Tab", action: nil, keyEquivalent: "").submenu = tabs
        let spaces = NSMenu(title: "Select Workspace")
        for number in 1...9 {
            let entry = item(spaces, "Workspace \(number)", #selector(Split.selectWorkspace(_:)), "\(number)", [.control])
            entry.tag = number
        }
        window.addItem(withTitle: "Select Workspace", action: nil, keyEquivalent: "").submenu = spaces
        NSApp.windowsMenu = window

        let help = submenu(in: bar, title: "Help")
        item(help, "Keyboard Shortcuts", #selector(Split.showCommandPalette(_:)), "")
        help.addItem(.separator())
        help.addItem(withTitle: "Third-Party Notices", action: #selector(AppDelegate.showThirdPartyNotices(_:)), keyEquivalent: "").target = appDelegate
        NSApp.helpMenu = help

        return bar
    }

    @discardableResult
    private static func item(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        entry.keyEquivalentModifierMask = modifiers
        return entry
    }

    private static func submenu(in bar: NSMenu, title: String) -> NSMenu {
        let entry = NSMenuItem()
        let menu = NSMenu(title: title)
        entry.submenu = menu
        bar.addItem(entry)
        return menu
    }
}
