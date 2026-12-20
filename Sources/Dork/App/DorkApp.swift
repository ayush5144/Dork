import AppKit
import GhosttyKit

@main
struct DorkMain {
    @MainActor static func main() {
        // `Dork hook` is run by Claude Code's hooks: report the event and exit, no window.
        if CommandLine.arguments.dropFirst().first == "hook" { ClaudeHooks.runClient() }
        // `Dork render-icon <out.png> [theme]`: draws the app icon (used by scripts/build-app.sh).
        if CommandLine.arguments.dropFirst().first == "render-icon" { IconRenderer.renderToFile(arguments: Array(CommandLine.arguments.dropFirst(2))) }
        LaunchEnvironment.sanitize()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindow: MainWindowController?
    private var settingsWindow: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build(appDelegate: self)
        Appearance.load()
        guard GhosttyRuntime.shared.start() else {
            let alert = NSAlert()
            alert.messageText = "Dork could not start its terminal engine."
            alert.informativeText = "libghostty failed to initialize."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        AttentionNotifier.setUp()
        ClaudeHooks.install()
        ClaudeHookServer.shared.start { event in WorkspaceStore.shared.handleHook(event) }
        WorkspaceStore.shared.restore()
        AgentMonitor.shared.start()
        HistoryCleaner.startAutomatic()
        LocalMonitor.shared.start()
        openTabFromCommandLine()
        #if DEBUG
        ViewDump.run()
        SelfTest.run()
        #endif

        let controller = MainWindowController()
        controller.showWindow(nil)
        mainWindow = controller
        // The terminal gets the keyboard at launch, not the first text field AppKit finds.
        controller.window?.initialFirstResponder = nil
        DispatchQueue.main.async {
            NSApp.sendAction(#selector(MainSplitViewController.focusTerminal(_:)), to: nil, from: nil)
        }
        NSApp.activate()
    }

    /// `Dork --run "<command>"` opens a new tab in the active workspace running that command.
    private func openTabFromCommandLine() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--run"), arguments.indices.contains(index + 1) else { return }
        WorkspaceStore.shared.addTab(initialInput: arguments[index + 1] + "\n")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let busy = WorkspaceStore.shared.allTabs.filter { $0.needsConfirmBeforeClosing }
        guard !busy.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit Dork?"
        let claude = busy.filter { $0.agentSession != nil }.count
        alert.informativeText = "\(busy.count) tab\(busy.count == 1 ? " has" : "s have") a running process"
            + (claude > 0 ? ", including \(claude) Claude session\(claude == 1 ? "" : "s")" : "")
            + ". Quitting ends them. Claude conversations stay saved and can be resumed from History."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        WorkspaceStore.shared.saveNow()
    }

    /// Clicking the Dock icon after closing the window brings it back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow?.showWindow(nil)
        mainWindow?.window?.makeKeyAndOrderFront(nil)
        return true
    }

    /// Closing the window keeps Dork and its sessions running; only ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// ⌥⌘Q: pauses every workspace (tabs, splits and Claude sessions saved, processes closed), saves and
    /// quits without asking about running processes. Next launch every workspace is there, paused: resume
    /// the ones you need.
    @objc func pauseAllAndQuit(_ sender: Any?) {
        let store = WorkspaceStore.shared
        for workspace in store.workspaces where !workspace.isPaused && !workspace.tabs.isEmpty { store.pause(workspace) }
        store.saveNow()
        NSApp.terminate(nil)
    }

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil { settingsWindow = SettingsWindowController() }
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    /// Help → Third-Party Notices: the licenses of the software and fonts inside Dork.app
    /// (written by scripts/third-party-notices.py, copied in by scripts/build-app.sh).
    @objc func showThirdPartyNotices(_ sender: Any?) {
        let bundled = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "txt")
        // `swift run` has no app bundle: use the file in the repository.
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Resources/THIRD_PARTY_NOTICES.txt").standardizedFileURL
        guard let url = bundled ?? (FileManager.default.fileExists(atPath: source.path) ? source : nil) else { return }
        NSWorkspace.shared.open(url)
    }
}
