#if DEBUG
import AppKit
import GhosttyKit

/// Developer tool, debug builds only: `swift run Dork --self-test <close|organize> out.txt` drives real
/// actions through a set of scenarios and writes what happened, one line each, ending with PASS or FAIL.
///
/// - close: closing tabs and workspaces (including the last one), and when Dork asks first.
/// - organize: renaming tabs (and that names are saved), reordering tabs and workspaces.
/// - theme: switching theme live: no view keeps an old color, terminals carry over, terminal colors follow.
/// - keys: what the program in the terminal receives for Enter, Tab, Escape, Backspace, arrows… with
///   modifiers, in normal mode and in the enhanced keyboard mode Claude Code turns on.
/// - panes: splitting right and down, moving between panes, the tab following its focused pane,
///   closing panes (asking when busy), a shell exiting closes only its pane.
/// - paste: ⌘-click on a link (pointer and opening), ⌘V with an image and with copied files.
///   Uses a private pasteboard and catches the link, so the real clipboard and browser are untouched.
/// - switchers: clicking the middle of each drawn segment (Files/Find/Agents/History, Claude sessions/All apps,
///   sort) selects that segment, with the right panel opened from its title-bar button.
/// - workspacedrag: reordering workspaces (what a dropped card does) and the memory bars' chevron.
/// - quitapps: which All apps rows can be quit (not macOS, Dork, or loose programs) and that Quit /
///   Force Quit end a stand-in app's processes. No real app is touched.
/// - pause: pausing a workspace (asks first) ends its processes and keeps its tabs, splits, names and
///   Claude sessions; it survives a save; resuming reopens them; a paused workspace asks before closing.
/// - local: Local finds a server the test starts in a Dork tab (on a port macOS reports free), with its
///   project, branch and tab, counts a connection, and stops it, only after checking it's the test's own.
///   Also Dev Local's classification rules.
/// - stop: Stop in a session's process list ends the process and everything under it, forcing one
///   that ignores SIGTERM, and never touches an unrelated process.
/// - tabstoworkspace: ⌘-click selects several tabs; dragged into empty sidebar space they make a new
///   workspace; onto a card they move there; right-click Move to New Workspace.
/// - groupdrag: dragging tabs between groups (splits): onto another group's tab row, onto the edge of
///   its terminal (a new split), into its middle; an emptied group disappears; pointless drops do nothing.
/// - tabdrag: dragging a tab across several slots moves that tab (not the one its view shows next);
///   holding it at the edge scrolls the row.
/// - restore-setup, then restore-check (after Dork is killed): workspaces, tabs, names, splits, pane
///   folders and a Claude session reported by hooks come back after a crash. Run by scripts, see CLAUDE.md.
/// - git: the uncommitted-changes check: clean, changed, and a git that hangs (must be cut off).
/// - history: which conversations a clear picks (time range, folder, running sessions kept). Touches no files.
@MainActor
enum SelfTest {
    static func run() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--self-test"), arguments.indices.contains(index + 2) else { return }
        if arguments[index + 1] == "organize" { organize(output: arguments[index + 2]); return }
        if arguments[index + 1] == "hooks" { hooks(output: arguments[index + 2]); return }
        if arguments[index + 1] == "drop" { drop(output: arguments[index + 2]); return }
        if arguments[index + 1] == "window" { window(output: arguments[index + 2]); return }
        if arguments[index + 1] == "theme" { theme(output: arguments[index + 2]); return }
        if arguments[index + 1] == "keys" { keys(output: arguments[index + 2]); return }
        if arguments[index + 1] == "git" { git(output: arguments[index + 2]); return }
        if arguments[index + 1] == "panes" { panes(output: arguments[index + 2]); return }
        if arguments[index + 1] == "paste" { paste(output: arguments[index + 2]); return }
        if arguments[index + 1] == "workspacedrag" { workspaceDrag(output: arguments[index + 2]); return }
        if arguments[index + 1] == "quitapps" { quitApps(output: arguments[index + 2]); return }
        if arguments[index + 1] == "pause" { pauseWorkspace(output: arguments[index + 2]); return }
        if arguments[index + 1] == "local" { local(output: arguments[index + 2]); return }
        if arguments[index + 1] == "stop" { stopProcesses(output: arguments[index + 2]); return }
        if arguments[index + 1] == "tabstoworkspace" { tabsToWorkspace(output: arguments[index + 2]); return }
        if arguments[index + 1] == "groupdrag" { groupDrag(output: arguments[index + 2]); return }
        if arguments[index + 1] == "tabdrag" { tabDrag(output: arguments[index + 2]); return }
        if arguments[index + 1] == "restore-setup" { restoreSetup(output: arguments[index + 2]); return }
        if arguments[index + 1] == "restore-check" { restoreCheck(output: arguments[index + 2]); return }
        if arguments[index + 1] == "switchers" { switchers(output: arguments[index + 2]); return }
        if arguments[index + 1] == "history" { history(output: arguments[index + 2]); return }
        guard arguments[index + 1] == "close" else { return }
        let output = arguments[index + 2]
        var lines: [String] = []
        var failed = false
        let store = WorkspaceStore.shared

        func split() -> MainSplitViewController? {
            NSApp.windows.first { $0.contentViewController is MainSplitViewController }?.contentViewController as? MainSplitViewController
        }
        func sheet() -> NSWindow? { NSApp.windows.first { $0.contentViewController is MainSplitViewController }?.attachedSheet }
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func at(_ seconds: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(step) }
        }

        // 1. A tab closed while its shell is still starting closes without asking.
        at(1.0) {
            store.addTab()
            split()?.closeTab(nil)
            check("1 close while starting", sheet() == nil && store.activeWorkspace?.tabs.count == 1,
                  "question shown: \(sheet() != nil), tabs: \(store.activeWorkspace?.tabs.count ?? -1)")
        }
        // 2. The only tab of the only workspace, idle at its prompt: closes without asking, workspace stays.
        at(4.5) {
            split()?.closeTab(nil)
            check("2 close idle last tab", sheet() == nil && store.workspaces.count == 1 && store.activeWorkspace?.tabs.isEmpty == true,
                  "question shown: \(sheet() != nil), workspaces: \(store.workspaces.count), tabs: \(store.activeWorkspace?.tabs.count ?? -1)")
        }
        // 3. A tab running something asks first; Cancel keeps it.
        at(5.0) { store.addTab(initialInput: "sleep 30\n") }
        at(9.5) {
            split()?.closeTab(nil)
            let asked = sheet() != nil
            if let sheet = sheet(), let window = sheet.sheetParent {
                window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
            }
            check("3 close busy tab", asked && store.activeWorkspace?.tabs.count == 1,
                  "question shown: \(asked), tabs after Cancel: \(store.activeWorkspace?.tabs.count ?? -1)")
        }
        // 4. Closing the only tab of a second workspace closes that workspace.
        at(10.0) { store.addWorkspace() }
        at(14.0) {
            split()?.closeTab(nil)
            check("4 close last tab of second workspace", sheet() == nil && store.workspaces.count == 1,
                  "question shown: \(sheet() != nil), workspaces: \(store.workspaces.count)")
        }
        func confirm() {
            if let sheet = sheet(), let window = sheet.sheetParent { window.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
        }
        // 5. Closing a workspace with two idle tabs asks (like cmux) and then closes it.
        at(14.5) {
            let second = store.addWorkspace()
            store.addTab(to: second)
        }
        at(18.5) {
            guard let second = store.activeWorkspace else { return }
            split()?.requestClose(second)
            let asked = sheet() != nil
            confirm()
            check("5 close workspace with 2 tabs", asked && store.workspaces.count == 1,
                  "question shown: \(asked), workspaces after confirming: \(store.workspaces.count)")
        }
        // 6. Closing the only workspace asks, leaves none, and ⌘T starts a new one.
        at(19.0) {
            guard let only = store.activeWorkspace else { return }
            split()?.requestClose(only)
            let asked = sheet() != nil
            confirm()
            let none = store.workspaces.isEmpty
            split()?.newTab(nil)
            check("6 close only workspace, then ⌘T", asked && none && store.workspaces.count == 1 && store.activeWorkspace?.tabs.count == 1,
                  "question shown: \(asked), none left: \(none), after ⌘T: \(store.workspaces.count) workspace, \(store.activeWorkspace?.tabs.count ?? 0) tab")
            lines.append(failed ? "FAIL" : "PASS")
            try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            exit(failed ? 1 : 0) // skip the quit question: this is a test run
        }
    }

    /// Sends real `Dork hook` messages (as Claude would) and checks the tab's state follows.
    private static func hooks(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func send(_ json: String, tab: Tab) {
            let process = Process()
            process.executableURL = Bundle.main.executableURL
            process.arguments = ["hook"]
            process.environment = ["DORK_TAB_ID": tab.id.uuidString, "HOME": NSHomeDirectory()]
            let input = Pipe()
            process.standardInput = input
            try? process.run()
            input.fileHandleForWriting.write(Data(json.utf8))
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated {
                let fm = FileManager.default
                let shim = ClaudeHooks.binDirectory.appendingPathComponent("claude").path
                check("shim installed", fm.isExecutableFile(atPath: shim), shim)
                check("zsh loader installed", fm.fileExists(atPath: ClaudeHooks.zshDirectory.appendingPathComponent(".zshenv").path), "")
                let settings = (try? String(contentsOf: ClaudeHooks.settingsURL, encoding: .utf8)) ?? ""
                check("hook settings", settings.contains("PermissionRequest") && settings.contains(" hook"), "\(settings.count) bytes")
                check("socket private", ((try? fm.attributesOfItem(atPath: ClaudeHooks.socketPath)[.posixPermissions] as? Int) ?? 0) == 0o600, "")
                guard let tab = store.activeTab else { return }
                send(#"{"hook_event_name":"PreToolUse","session_id":"s1","tool_name":"Read","tool_input":{"file_path":"/x/Workspace.swift"}}"#, tab: tab)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    MainActor.assumeIsolated {
                        check("working with activity", tab.claudeHook?.phase == .working && tab.claudeActivity == "Reading Workspace.swift",
                              "activity: \(tab.claudeActivity ?? "nil")")
                        send(#"{"hook_event_name":"PermissionRequest","session_id":"s1","tool_name":"Bash","tool_input":{"command":"rm -rf build","description":"Remove build folder"}}"#, tab: tab)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            MainActor.assumeIsolated {
                                check("needs you", tab.agentState == .needsYou, "state: \(tab.agentState.label), activity: \(tab.claudeActivity ?? "nil")")
                                send(#"{"hook_event_name":"Stop","session_id":"s1"}"#, tab: tab)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                    MainActor.assumeIsolated {
                                        check("idle after stop", tab.claudeHook?.phase == .idle, "phase idle: \(tab.claudeHook?.phase == .idle)")
                                        let prompt = #"{"hook_event_name":"UserPromptSubmit","session_id":"s1","prompt":"SECRET-PROMPT-TEXT"}"#
                                        send(prompt, tab: tab)
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                            MainActor.assumeIsolated {
                                                check("prompt not kept", !(tab.claudeActivity ?? "").contains("SECRET"), "activity: \(tab.claudeActivity ?? "nil")")
                                                lines.append(failed ? "FAIL" : "PASS")
                                                try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                                                exit(failed ? 1 : 0)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Switches Dork → Forest with a busy tab open, then checks every view in the window for a
    /// leftover Dork color, that the tab's terminal moved into the new window, and the terminal config.
    private static func theme(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func mainWindow() -> NSWindow? { NSApp.windows.first { $0.contentViewController is MainSplitViewController } }
        func hex(_ color: NSColor?) -> Int? {
            guard let c = color?.usingColorSpace(.sRGB), c.alphaComponent > 0.99 else { return nil }
            return Int((c.redComponent * 255).rounded()) << 16 | Int((c.greenComponent * 255).rounded()) << 8 | Int((c.blueComponent * 255).rounded())
        }
        let old = ThemePalette.dork
        let oldColors: Set<Int> = [old.background, old.raised, old.border, old.text, old.muted, old.faint, old.accent]
        /// Views (and labels) still painted in one of the old theme's colors.
        func leftovers(in view: NSView) -> [String] {
            var found: [String] = []
            var colors: [NSColor?] = []
            if let cg = view.layer?.backgroundColor { colors.append(NSColor(cgColor: cg)) }
            if let cg = view.layer?.borderColor { colors.append(NSColor(cgColor: cg)) }
            if let field = view as? NSTextField { colors.append(field.textColor) }
            if let button = view as? NSButton { colors.append(button.contentTintColor) }
            if colors.contains(where: { hex($0).map(oldColors.contains) == true }) {
                found.append(String(describing: type(of: view)) + ((view as? NSTextField).map { " \"\($0.stringValue.prefix(20))\"" } ?? ""))
            }
            for sub in view.subviews where !(sub is TerminalSurfaceView) { found += leftovers(in: sub) }
            return found
        }

        Settings.themeID = old.id
        Appearance.apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated { _ = store.addTab(initialInput: "sleep 60\n") }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            MainActor.assumeIsolated {
                let tab = store.activeTab
                let oldContent = mainWindow()?.contentViewController
                // Control: in the Dork theme the same scan must find Dork colors, or the check proves nothing.
                let before = mainWindow()?.contentView.map(leftovers(in:))?.count ?? 0
                check("scan finds colors (control)", before > 20, "\(before) Dork-colored views before switching")
                Settings.themeID = "forest"
                Appearance.apply()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    MainActor.assumeIsolated {
                        let window = mainWindow()
                        check("window rebuilt", window?.contentViewController !== oldContent && window?.isVisible == true,
                              "new views: \(window?.contentViewController !== oldContent)")
                        let found = (window?.contentView.map(leftovers(in:)) ?? ["no window"])
                            + (window?.titlebarAccessoryViewControllers.flatMap { leftovers(in: $0.view) } ?? [])
                        check("no old colors left", found.isEmpty, found.isEmpty ? "every view uses Forest" : found.prefix(12).joined(separator: ", "))
                        check("window background", hex(window?.backgroundColor) == 0x121815, String(format: "%06x", hex(window?.backgroundColor) ?? 0))
                        check("terminal carried over", tab?.surface.window === window && store.activeTab?.needsConfirmBeforeClosing == true,
                              "in window: \(tab?.surface.window === window), still running: \(store.activeTab?.needsConfirmBeforeClosing ?? false)")
                        let config = (try? String(contentsOf: TerminalConfigFile.url, encoding: .utf8)) ?? ""
                        check("terminal colors", config.contains("background = 121815") && config.contains("cursor-color = 6fd39a"),
                              config.split(separator: "\n").filter { $0.hasPrefix("background") || $0.hasPrefix("cursor-color") }.joined(separator: ", "))
                        Settings.themeID = old.id
                        Appearance.apply()
                        let back = (try? String(contentsOf: TerminalConfigFile.url, encoding: .utf8)) ?? ""
                        check("back to Dork", back.contains("background = 15161c") && Theme.palette == .dork, "palette: \(Theme.palette.name)")
                        lines.append(failed ? "FAIL" : "PASS")
                        try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                        exit(failed ? 1 : 0)
                    }
                }
            }
        }
    }

    /// Sends key presses the way AppKit delivers them (key equivalents first, then keyDown) to a tab
    /// running a small reader, and compares the bytes the reader gets with what each key should send.
    private static func keys(output: String) {
        struct Key {
            let name: String
            let code: UInt16
            let flags: NSEvent.ModifierFlags
            let characters: String
            let ignoring: String
            let normal: String?   // expected bytes (hex), nil = not checked in this mode
            let enhanced: String?
        }
        let esc = "1b"
        func hex(_ s: String) -> String { s.utf8.map { String(format: "%02x", $0) }.joined(separator: " ") }
        let list: [Key] = [
            Key(name: "Enter", code: 36, flags: [], characters: "\r", ignoring: "\r", normal: "0d", enhanced: "0d"),
            Key(name: "Shift+Enter", code: 36, flags: .shift, characters: "\r", ignoring: "\r",
                normal: esc + " " + hex("[27;2;13~"), enhanced: esc + " " + hex("[13;2u")),
            Key(name: "Option+Enter", code: 36, flags: .option, characters: "\r", ignoring: "\r",
                normal: "1b 0d", enhanced: esc + " " + hex("[13;3u")),
            Key(name: "Ctrl+Enter", code: 36, flags: .control, characters: "\r", ignoring: "\r",
                normal: esc + " " + hex("[27;5;13~"), enhanced: esc + " " + hex("[13;5u")),
            Key(name: "Tab", code: 48, flags: [], characters: "\t", ignoring: "\t", normal: "09", enhanced: "09"),
            Key(name: "Shift+Tab", code: 48, flags: .shift, characters: "\u{19}", ignoring: "\t",
                normal: esc + " " + hex("[Z"), enhanced: esc + " " + hex("[9;2u")),
            Key(name: "Escape", code: 53, flags: [], characters: "\u{1b}", ignoring: "\u{1b}", normal: "1b", enhanced: esc + " " + hex("[27u")),
            Key(name: "Backspace", code: 51, flags: [], characters: "\u{7f}", ignoring: "\u{7f}", normal: "7f", enhanced: "7f"),
            Key(name: "Option+Backspace", code: 51, flags: .option, characters: "\u{7f}", ignoring: "\u{7f}",
                normal: "1b 7f", enhanced: esc + " " + hex("[127;3u")),
            Key(name: "Cmd+Backspace", code: 51, flags: .command, characters: "\u{7f}", ignoring: "\u{7f}", normal: "15", enhanced: "15"),
            Key(name: "Ctrl+C", code: 8, flags: .control, characters: "\u{3}", ignoring: "c", normal: "03", enhanced: esc + " " + hex("[99;5u")),
            Key(name: "a", code: 0, flags: [], characters: "a", ignoring: "a", normal: "61", enhanced: "61"),
            Key(name: "Shift+A", code: 0, flags: .shift, characters: "A", ignoring: "a", normal: "41", enhanced: "41"),
            Key(name: "Left", code: 123, flags: .function, characters: "\u{F702}", ignoring: "\u{F702}",
                normal: esc + " " + hex("[D"), enhanced: esc + " " + hex("[D")),
            Key(name: "Option+Left", code: 123, flags: [.option, .function], characters: "\u{F702}", ignoring: "\u{F702}",
                normal: "1b 62", enhanced: "1b 62"),
            Key(name: "Cmd+Left", code: 123, flags: [.command, .function], characters: "\u{F702}", ignoring: "\u{F702}",
                normal: "01", enhanced: "01"),
            Key(name: "Ctrl+/", code: 44, flags: .control, characters: "/", ignoring: "/", normal: "1f", enhanced: nil),
        ]

        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        let dir = TerminalConfigFile.directory
        let reader = dir.appendingPathComponent("key-reader.py")
        // Prints READY, then writes each chunk it reads as one hex line, until it gets "q".
        try? """
        import os, sys, termios, tty, select
        out, mode = sys.argv[1], sys.argv[2]
        old = termios.tcgetattr(0); tty.setraw(0)
        if mode == "enhanced": os.write(1, b"\\x1b[>1u")
        open(out + ".ready", "w").close()
        with open(out, "w") as f:
            while True:
                r, _, _ = select.select([0], [], [], 20)
                if not r: break
                data = os.read(0, 1024)
                if data == b"q": break
                f.write(data.hex(" ") + "\\n"); f.flush()
        if mode == "enhanced": os.write(1, b"\\x1b[<u")
        termios.tcsetattr(0, termios.TCSADRAIN, old)
        """.write(to: reader, atomically: true, encoding: .utf8)

        func mainWindow() -> NSWindow? { NSApp.windows.first { $0.contentViewController is MainSplitViewController } }
        /// Delivered like AppKit does: the window's views and the menu get a chance as key equivalents first.
        func press(_ key: Key) {
            guard let view = store.activeTab?.surface, let window = mainWindow() else { return }
            window.makeFirstResponder(view)
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: key.flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: key.characters,
                                               charactersIgnoringModifiers: key.ignoring, isARepeat: false, keyCode: key.code) else { return }
            if window.performKeyEquivalent(with: event) { return }
            if !key.flags.intersection([.command, .control]).isEmpty, NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return }
            window.sendEvent(event)
        }

        func run(mode: String, then next: @escaping @MainActor () -> Void) {
            let out = dir.appendingPathComponent("keys-\(mode).txt").path
            try? FileManager.default.removeItem(atPath: out)
            try? FileManager.default.removeItem(atPath: out + ".ready")
            store.addTab(initialInput: "python3 '\(reader.path)' '\(out)' \(mode)\n")
            func waitReady(_ tries: Int) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    MainActor.assumeIsolated {
                        guard FileManager.default.fileExists(atPath: out + ".ready") else {
                            if tries > 0 { waitReady(tries - 1) } else { check(mode, nil); next() }
                            return
                        }
                        send(0)
                    }
                }
            }
            func send(_ index: Int) {
                guard index < list.count else {
                    store.activeTab?.surface.insertPlainText("q")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { check(mode, out); next() } }
                    return
                }
                press(list[index])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { MainActor.assumeIsolated { send(index + 1) } }
            }
            waitReady(80)
        }
        func check(_ mode: String, _ out: String?) {
            guard let out, let text = try? String(contentsOfFile: out, encoding: .utf8) else {
                lines.append("FAIL \(mode): the reader did not start"); failed = true; return
            }
            let got = text.split(separator: "\n").map(String.init)
            for (index, key) in list.enumerated() {
                guard let expected = mode == "enhanced" ? key.enhanced : key.normal else { continue }
                let actual = index < got.count ? got[index] : "(nothing)"
                let ok = actual == expected
                if !ok { failed = true }
                lines.append("\(ok ? "ok  " : "FAIL") \(mode) \(key.name): got \(actual)\(ok ? "" : ", expected \(expected)")")
            }
            if got.count != list.count { lines.append("note \(mode): \(got.count) chunks for \(list.count) keys") }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            MainActor.assumeIsolated {
                run(mode: "normal") {
                    run(mode: "enhanced") {
                        lines.append(failed ? "FAIL" : "PASS")
                        try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                        exit(failed ? 1 : 0)
                    }
                }
            }
        }
    }

    private static func paste(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func at(_ seconds: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(step) }
        }
        var opened: URL?
        TerminalSurfaceView.linkOpener = { opened = $0 }
        let dir = TerminalConfigFile.directory
        let typed = dir.appendingPathComponent("paste-typed.txt")
        try? FileManager.default.removeItem(at: typed)

        // Lines like Claude's: "- 9:16: ~/…/portrait-sheet.jpg", pointing at a real image.
        let sheet = dir.appendingPathComponent("renders/portrait-sheet.jpg")
        try? FileManager.default.createDirectory(at: sheet.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data([0xFF, 0xD8, 0xFF, 0xE0]).write(to: sheet)
        let shownPath = "~/" + sheet.path.dropFirst(NSHomeDirectory().count + 1)
        at(2.5) {
            store.activeTab?.surface.performBinding("text:for i in $(seq 80); do echo '- 9:16: \(shownPath)'; done\\r")
        }
        at(4.5) {
            guard let view = store.activeTab?.surface, let surface = view.surface, let window = view.window else { return }
            let size = ghostty_surface_size(surface)
            let scale = window.backingScaleFactor
            // A point well inside the link text, in the middle row of the screen.
            let point = NSPoint(x: 14 + CGFloat(size.cell_width_px) / scale * 14, y: view.bounds.height / 2)
            let location = view.convert(point, to: nil)
            let windowNumber = window.windowNumber
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: location, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            view.mouseMoved(with: mouse(.mouseMoved))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                MainActor.assumeIsolated {
                    check("1 pointer over a path with ⌘", view.currentCursor == .pointingHand, "hand: \(view.currentCursor == .pointingHand)")
                    view.mouseDown(with: mouse(.leftMouseDown))
                    view.mouseUp(with: mouse(.leftMouseUp))
                }
            }
        }
        at(6.5) {
            check("2 ⌘-click on an image path opens the image", opened?.standardizedFileURL.path == sheet.standardizedFileURL.path,
                  opened?.path ?? "nothing opened")
            try? FileManager.default.removeItem(at: sheet.deletingLastPathComponent())
            let here = FileManager.default.currentDirectoryPath
            func link(_ text: String, in dir: String? = nil) -> String {
                TerminalSurfaceView.url(forLink: text, relativeTo: dir)?.absoluteString ?? "nil"
            }
            let cases: [(String, String?, String)] = [
                ("~/dev", nil, URL(fileURLWithPath: NSHomeDirectory() + "/dev").absoluteString),
                ("github.com/x", nil, "https://github.com/x"),
                ("mailto:me@example.com", nil, "mailto:me@example.com"),
                ("Package.swift", here, URL(fileURLWithPath: here + "/Package.swift").absoluteString),
                ("./Sources", here, URL(fileURLWithPath: here + "/Sources").absoluteString),
                ("Package.swift:12:5", here, URL(fileURLWithPath: here + "/Package.swift").absoluteString),
                ("./missing.mp4", here, "nil"),
            ]
            let wrong = cases.filter { link($0.0, in: $0.1) != $0.2 }.map { "\($0.0) → \(link($0.0, in: $0.1))" }
            check("2 link forms (paths, relative paths, line numbers, web, mail)", wrong.isEmpty,
                  wrong.isEmpty ? "\(cases.count) forms right" : wrong.joined(separator: "; "))
            // Program-made (OSC 8) links follow Ghostty's rules.
            let untrusted: [(String, String)] = [
                ("https://example.com", "open"),
                ("file://" + here + "/Package.swift", "open"),
                ("file:///System/Applications/Calculator.app", "block"),
                ("file:///bin/ls", "block"),
                ("vscode://file/x", "ask"),
                ("https://exa\u{202E}mple.com", "block"),
            ]
            let off = untrusted.filter { TerminalSurfaceView.untrustedDecision($0.0) != $0.1 }.map { "\($0.0) → \(TerminalSurfaceView.untrustedDecision($0.0))" }
            check("2 program links: web opens, apps and programs blocked, other schemes ask", off.isEmpty,
                  off.isEmpty ? "\(untrusted.count) cases right" : off.joined(separator: "; "))
            // Paths shown in the text (the engine reports them as kind "unknown").
            let image = dir.appendingPathComponent("link test.jpg")
            try? Data([0xFF, 0xD8, 0xFF, 0xE0]).write(to: image)
            let shown: [(String, String?, String)] = [
                (image.path, nil, "open"),
                ("~/" + image.path.dropFirst(NSHomeDirectory().count + 1), nil, "open"),
                ("link test.jpg", dir.path, "open"),
                ("Package.swift:12:5", here, "open"),
                ("Sources", here, "open"),
                ("https://example.com/x", nil, "open"),
                ("/System/Applications/Calculator.app", nil, "block"),
                ("/bin/ls", nil, "block"),
                ("missing.mp4", here, "block"),
            ]
            let bad = shown.filter { TerminalSurfaceView.shownDecision($0.0, in: $0.1) != $0.2 }
                .map { "\($0.0) → \(TerminalSurfaceView.shownDecision($0.0, in: $0.1))" }
            check("2 shown paths: images, files, folders open; apps and programs blocked", bad.isEmpty,
                  bad.isEmpty ? "\(shown.count) cases right" : bad.joined(separator: "; "))
            try? FileManager.default.removeItem(at: image)
            // ⌘V with only an image: saved as a PNG, its quoted path typed.
            store.activeTab?.surface.performBinding("text:clear; read -r line; printf '%s' \\\"$line\\\" > '\(typed.path)'\\r")
        }
        at(7.5) {
            guard let view = store.activeTab?.surface else { return }
            let board = NSPasteboard(name: NSPasteboard.Name("dev.dork.selftest.\(UUID().uuidString)"))
            board.clearContents()
            let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
                NSColor.red.setFill(); rect.fill(); return true
            }
            let tiff = image.tiffRepresentation!
            board.setData(NSBitmapImageRep(data: tiff)!.representation(using: .png, properties: [:]), forType: .png)
            view.paste(from: board)
            view.performBinding("text:\\r")
            board.releaseGlobally()
        }
        at(9.0) {
            let text = (try? String(contentsOf: typed, encoding: .utf8)) ?? ""
            let path = text.trimmingCharacters(in: CharacterSet(charactersIn: "' "))
            let data = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
            check("3 ⌘V image types a saved PNG's path", path.contains("/pasted-images/image-") && data.starts(with: [0x89, 0x50, 0x4E, 0x47]),
                  "typed \(text.isEmpty ? "nothing" : text), PNG: \(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))")
            if !path.isEmpty { try? FileManager.default.removeItem(atPath: path) }
            try? FileManager.default.removeItem(at: typed)
            store.activeTab?.surface.performBinding("text:clear; read -r line; printf '%s' \\\"$line\\\" > '\(typed.path)'\\r")
        }
        at(10.5) {
            guard let view = store.activeTab?.surface else { return }
            let board = NSPasteboard(name: NSPasteboard.Name("dev.dork.selftest.\(UUID().uuidString)"))
            board.clearContents()
            board.writeObjects([URL(fileURLWithPath: "/tmp/a file.txt") as NSURL, URL(fileURLWithPath: "/tmp/b.txt") as NSURL])
            view.paste(from: board)
            view.performBinding("text:\\r")
            board.releaseGlobally()
        }
        at(12.0) {
            let text = (try? String(contentsOf: typed, encoding: .utf8)) ?? ""
            // (The shell's `read` drops the trailing space Dork types after the paths.)
            check("4 ⌘V copied files types their paths", text == "'/tmp/a file.txt' '/tmp/b.txt'", "typed \(text)")
            try? FileManager.default.removeItem(at: typed)
            lines.append(failed ? "FAIL" : "PASS")
            try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            exit(failed ? 1 : 0)
        }
    }

    private static func workspaceDrag(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func names() -> String { store.workspaces.map(\.displayName).joined(separator: " ") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated {
                store.rename(store.workspaces[0], to: "A")
                for name in ["B", "C", "D"] { store.addWorkspace(name: name) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated {
                // Dropping a dragged card calls moveWorkspace (the system drag; a gap shows the spot).
                store.moveWorkspace(from: 0, to: 2)
                check("a dropped card moves there", names() == "B C A D", names())
                store.moveWorkspace(from: 3, to: 0)
                check("…including to the top", names() == "D B C A", names())
                // The chevron folds the memory bars away and back; open by default; remembered.
                let window = NSApp.windows.first { $0.contentViewController is MainSplitViewController }
                let sidebar = (window?.contentViewController as? MainSplitViewController)?.children.compactMap { $0 as? WorkspaceSidebarViewController }.first
                if let sidebar {
                    Settings.memoryBarsCollapsed = false
                    let openHeight = sidebar.testBottomAreaHeight
                    check("memory bars open by default", sidebar.testMemoryBarsVisible, "visible: \(sidebar.testMemoryBarsVisible)")
                    sidebar.toggleMemoryBars()
                    let foldedHeight = sidebar.testBottomAreaHeight
                    check("chevron folds them away", Settings.memoryBarsCollapsed && foldedHeight < openHeight,
                          "remembered: \(Settings.memoryBarsCollapsed), bottom area \(Int(openHeight)) → \(Int(foldedHeight)) pt")
                    sidebar.toggleMemoryBars()
                    check("…and brings them back", !Settings.memoryBarsCollapsed && sidebar.testMemoryBarsVisible && sidebar.testBottomAreaHeight == openHeight,
                          "visible: \(sidebar.testMemoryBarsVisible), height \(Int(sidebar.testBottomAreaHeight)) pt")
                }
                lines.append(failed ? "FAIL" : "PASS")
                try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                exit(failed ? 1 : 0)
            }
        }
    }

    private static func quitApps(output: String) {
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func usage(_ path: String?, name: String = "X", pids: [(pid: pid_t, startTime: Int)] = []) -> SystemMemory.AppUsage {
            SystemMemory.AppUsage(id: path ?? name, name: name, appPath: path, memory: 0, processes: pids.count, pids: pids)
        }
        let rules: [(String, Bool, Bool)] = [
            ("/Applications/Google Chrome.app", usage("/Applications/Google Chrome.app").canQuit, true),
            ("/System/Library/CoreServices/Dock.app", usage("/System/Library/CoreServices/Dock.app").canQuit, false),
            ("/System/Library/PrivateFrameworks/SkyLight.framework/…/WindowServer", usage(nil, name: "WindowServer").canQuit, false),
            ("Dork.app", usage("/Applications/Dork.app").canQuit, false),
            ("node (loose program)", usage(nil, name: "node").canQuit, false),
        ]
        let wrong = rules.filter { $0.1 != $0.2 }.map(\.0)
        check("who can be quit", wrong.isEmpty, wrong.isEmpty ? "apps yes; macOS, Dork, loose programs no" : "wrong: \(wrong.joined(separator: ", "))")
        func spawn(_ script: String) -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", script]
            try? p.run()
            return p
        }
        // Stand-ins for an app's processes: one that quits politely, one that ignores it.
        let polite = spawn("while :; do sleep 1; done")
        let stubborn = spawn("trap '' TERM; while :; do sleep 1; done")
        let bystander = spawn("while :; do sleep 1; done")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated {
                func entry(_ p: Process) -> (pid: pid_t, startTime: Int) { (p.processIdentifier, ProcessScanner.startTime(of: p.processIdentifier) ?? 0) }
                let fake = usage("/tmp/Dork Selftest Stand-in.app", pids: [entry(polite), entry(stubborn)])
                SystemMemory.quit(fake)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    MainActor.assumeIsolated {
                        check("Quit asks politely", !polite.isRunning && stubborn.isRunning, "polite ended: \(!polite.isRunning), stubborn still up: \(stubborn.isRunning)")
                        SystemMemory.forceQuit(fake)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                            MainActor.assumeIsolated {
                                check("Force Quit ends the rest", !stubborn.isRunning, "stubborn running: \(stubborn.isRunning)")
                                check("other processes untouched", bystander.isRunning, "running: \(bystander.isRunning)")
                                bystander.terminate()
                                lines.append(failed ? "FAIL" : "PASS")
                                try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                                exit(failed ? 1 : 0)
                            }
                        }
                    }
                }
            }
        }
    }

    private static func pauseWorkspace(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func at(_ seconds: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(step) }
        }
        func split() -> MainSplitViewController? {
            NSApp.windows.first { $0.contentViewController is MainSplitViewController }?.contentViewController as? MainSplitViewController
        }
        func sheet() -> NSWindow? { NSApp.windows.first { $0.contentViewController is MainSplitViewController }?.attachedSheet }
        func answer(_ code: NSApplication.ModalResponse) {
            if let sheet = sheet(), let window = sheet.sheetParent { window.endSheet(sheet, returnCode: code) }
        }
        func sleepers() -> Int {
            ProcessScanner.userProcesses().filter { ProcessScanner.arguments(of: $0.pid)?.arguments == ["sleep", "4242"] }.count
        }
        var workspace: Workspace?
        at(1.5) {
            guard let w = store.activeWorkspace, let first = w.tabs.first else { return }
            workspace = w
            store.rename(w, to: "Project")
            store.rename(first, to: "server")
            first.surface.performBinding("text:sleep 4242\\r")
            guard let second = store.addTab(to: w, cwd: "/tmp") else { return }
            store.rename(second, to: "claude")
            // A split below: a new group with its own tab, where Claude "runs".
            guard let below = store.split(sideBySide: false) else { return }
            store.rename(below, to: "below")
            store.handleHook(ClaudeHooks.Event(event: "SessionStart", tab: below.id.uuidString, pane: below.focusedPane.id.uuidString,
                                               session: "pause-session", transcript: nil, activity: nil, message: nil))
        }
        at(5.0) {
            guard let w = workspace else { return }
            check("setup", sleepers() == 1 && w.tabs.count == 3 && w.groups.count == 2, "sleep running: \(sleepers()), tabs: \(w.tabs.count), groups: \(w.groups.count)")
            split()?.togglePauseWorkspace(nil)
            let asked = sheet() != nil
            answer(.alertFirstButtonReturn)
            check("pause asks, then pauses", asked && w.isPaused && w.tabs.isEmpty && w.displayName == "Project",
                  "asked: \(asked), paused: \(w.isPaused), open tabs: \(w.tabs.count), name: \(w.displayName)")
            check("saved what's needed", w.paused?.tabCount == 3 && w.paused?.claudeCount == 1 && w.paused?.names == ["server", "claude", "below"],
                  "tabs \(w.paused?.tabCount ?? 0), Claude \(w.paused?.claudeCount ?? 0), names \(w.paused?.names.map { $0 ?? "-" } ?? [])")
            store.saveNow()
        }
        at(7.0) {
            guard let w = workspace else { return }
            check("its processes ended", sleepers() == 0, "sleep still running: \(sleepers())")
            let saved = (try? String(contentsOf: TerminalConfigFile.directory.appendingPathComponent("workspaces.json"), encoding: .utf8)) ?? ""
            check("paused state is saved", saved.contains("pausedAt") && saved.contains("pause-session"), saved.contains("pausedAt") ? "pausedAt saved" : "missing")
            split()?.togglePauseWorkspace(nil)
            let tabs = w.tabs
            var stacked = false
            if case .split(_, let side, _, _, _)? = w.layout { stacked = !side }
            check("resume reopens groups, tabs and names", !w.isPaused && tabs.map(\.displayTitle) == ["server", "claude", "below"] && stacked && w.groups.count == 2,
                  "paused: \(w.isPaused), tabs: \(tabs.map(\.displayTitle)), groups \(w.groups.count), split below: \(stacked)")
            let resume = tabs.last?.panes.last?.pendingInput ?? ""
            check("Claude ready to continue in its pane", resume.contains("claude --resume pause-session"), resume.isEmpty ? "nothing typed" : resume)
            for pane in tabs.flatMap(\.panes) { pane.pendingInput = nil }
            // The menus: the card's ⋯ and the ⋯ next to "WORKSPACES".
            let other = store.addWorkspace(name: "Second")
            store.addTab(to: other, cwd: "/tmp")
            let sidebar = split()?.children.compactMap { $0 as? WorkspaceSidebarViewController }.first
            let cardTitles = sidebar?.workspaceMenuItems(for: w).map(\.title).filter { !$0.isEmpty } ?? []
            check("card ⋯ has Pause", cardTitles.contains { $0.hasPrefix("Pause Workspace") } && cardTitles.contains("Close Workspace…"), cardTitles.joined(separator: " | "))
            let headerTitles = sidebar?.sidebarMenuItems().map(\.title).filter { !$0.isEmpty } ?? []
            check("WORKSPACES ⋯ has Pause All", headerTitles.contains("Pause All Workspaces…") && headerTitles.contains("Resume All Workspaces"), headerTitles.joined(separator: " | "))
            // Pause All asks, then pauses every running workspace.
            split()?.requestPauseAll()
            let askedAll = sheet() != nil
            answer(.alertFirstButtonReturn)
            check("Pause All asks, then pauses everything", askedAll && store.allTabs.isEmpty && store.workspaces.allSatisfy(\.isPaused),
                  "open tabs \(store.allTabs.count), paused \(store.workspaces.filter(\.isPaused).count) of \(store.workspaces.count)")
            store.resume(w)
            // Pause again, then close: a paused workspace asks before its saved tabs are forgotten.
            store.pause(w)
            store.addWorkspace(name: "Other")
            split()?.requestClose(w)
            let asked = sheet() != nil
            answer(.alertSecondButtonReturn)
            check("closing a paused workspace asks", asked && store.workspaces.contains { $0 === w }, "asked: \(asked)")
            lines.append(failed ? "FAIL" : "PASS")
            try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            exit(failed ? 1 : 0)
        }
    }

    private static func local(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func finish() {
            lines.append(failed ? "FAIL" : "PASS")
            try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            exit(failed ? 1 : 0)
        }
        func at(_ seconds: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(step) }
        }
        let rules: [(String, String, [Int], LocalServer.Kind)] = [
            ("Python", "/Library/Frameworks/Python.framework/Versions/3.13/Resources/Python.app/Contents/MacOS/Python", [8000], .server),
            ("python3.13", "/opt/homebrew/Cellar/python@3.13/bin/python3.13", [5000], .server),
            ("postgres", "/Applications/Postgres.app/Contents/Versions/16/bin/postgres", [5432], .database),
            ("ControlCenter", "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter", [5000, 7000], .system),
            ("myserver", NSHomeDirectory() + "/bin/myserver", [3001], .server),
            ("myserver", NSHomeDirectory() + "/bin/myserver", [7777], .system),
            ("Slack Helper", "/Applications/Slack.app/Contents/Frameworks/Slack Helper", [3000], .system),
        ]
        let wrong = rules.filter { LocalScanner.kind(name: $0.0, executable: $0.1, ports: $0.2) != $0.3 }.map { "\($0.0) \($0.2)" }
        check("classification", wrong.isEmpty, wrong.isEmpty ? "\(rules.count) cases" : "wrong: \(wrong.joined(separator: ", "))")
        // Cost of one scan without Docker (what runs every 12 s in the background), on this Mac.
        let scanner = LocalScanner()
        _ = scanner.scan(includeDocker: false)
        let started = Date()
        let measured = scanner.scan(includeDocker: false)
        let cost = Date().timeIntervalSince(started)
        check("background scan is cheap", cost < 0.25, String(format: "%.0f ms for %d processes' sockets (%d listening)", cost * 1000, ProcessScanner.userProcesses().count, measured.servers.count))

        // A port nothing uses: bind port 0 on 127.0.0.1 and let macOS pick, then release it.
        func freePort() -> Int {
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            defer { close(fd) }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            address.sin_port = 0
            _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
            return Int(UInt16(bigEndian: address.sin_port))
        }
        let port = freePort()
        let www = FileManager.default.temporaryDirectory.appendingPathComponent("dork-local-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: www, withIntermediateDirectories: true)
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var tab: Tab?
        at(1.5) {
            tab = store.addTab(cwd: repo.path, initialInput: "python3 -m http.server \(port) --bind 127.0.0.1 --directory '\(www.path)'\n")
        }
        /// Only a server started from the test's own tab counts (never touch anything else).
        func ours(_ server: LocalServer) -> Bool {
            if case .dork(let id) = server.origin { return id == tab?.id }
            return false
        }
        func find(_ tries: Int, then next: @escaping @MainActor (LocalServer?) -> Void) {
            LocalMonitor.shared.refresh()
            at(1.0) {
                let server = LocalMonitor.shared.snapshot.servers.first { $0.ports.contains(port) && ours($0) }
                if server == nil, tries > 0 { find(tries - 1, then: next) } else { next(server) }
            }
        }
        var socket: Int32 = -1
        at(4.0) {
            find(12) { server in
                guard let server else { check("found", false, "no server from the test tab on :\(port)"); finish(); return }
                check("found with project, branch and kind", server.kind == .server && server.project == repo.lastPathComponent && server.branch != nil,
                      "\(server.command) · project \(server.project ?? "none") · branch \(server.branch ?? "none") · \(server.kind)")
                check("knows the tab that started it", ours(server), "\(server.origin)")
                check("nothing connected yet", server.connections == 0, "\(server.connections)")
                socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
                var address = sockaddr_in()
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = in_port_t(UInt16(port).bigEndian)
                address.sin_addr.s_addr = inet_addr("127.0.0.1")
                _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                at(0.5) {
                    find(4) { connected in
                        check("an open connection is counted", (connected?.connections ?? 0) >= 1, "\(connected?.connections ?? -1)")
                        close(socket)
                        guard let connected, ours(connected) else { finish(); return }
                        LocalMonitor.shared.stop(connected) { gone in
                            check("Stop ends it", gone, "gone: \(gone)")
                            try? FileManager.default.removeItem(at: www)
                            finish()
                        }
                    }
                }
            }
        }
    }

    private static func stopProcesses(output: String) {
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func spawn(_ script: String) -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", script]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            return p
        }
        // A "server" that ignores SIGTERM, with a child; and a bystander that must survive.
        let server = spawn("sleep 120 & trap '' TERM; while :; do sleep 1; done")
        let bystander = spawn("sleep 120")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            MainActor.assumeIsolated {
                let records = ProcessScanner.userProcesses()
                let child = records.first { $0.ppid == server.processIdentifier }
                func entry(_ pid: pid_t, depth: Int) -> SessionProcess {
                    SessionProcess(pid: pid, startTime: ProcessScanner.startTime(of: pid) ?? 0, name: "test", command: "test",
                                   memory: 0, ports: [], depth: depth)
                }
                guard let child else { check("setup", false, "child not found"); return }
                let processes = [entry(server.processIdentifier, depth: 1), entry(child.pid, depth: 2), entry(bystander.processIdentifier, depth: 1)]
                let session = AgentSession(pid: 1, started: Date(), memory: 0, directory: "/", tabID: nil, paneID: nil, sessionID: nil,
                                           configDirectory: nil, lastActivity: Date(), processes: processes, isWorking: false)
                AgentMonitor.shared.stop(processes[0], in: session)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    MainActor.assumeIsolated {
                        check("child stops right away", ProcessScanner.startTime(of: child.pid) == nil, "child running: \(ProcessScanner.startTime(of: child.pid) != nil)")
                        check("a process ignoring SIGTERM is still up at first", server.isRunning, "running: \(server.isRunning)")
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
                    MainActor.assumeIsolated {
                        check("…and is forced to stop after 3 s", !server.isRunning, "running: \(server.isRunning)")
                        check("nothing left of the stopped tree", ProcessScanner.startTime(of: child.pid) == nil, "child running: \(ProcessScanner.startTime(of: child.pid) != nil)")
                        check("unrelated process untouched", bystander.isRunning, "running: \(bystander.isRunning)")
                        bystander.terminate()
                        lines.append(failed ? "FAIL" : "PASS")
                        try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                        exit(failed ? 1 : 0)
                    }
                }
            }
        }
    }

    private static func tabsToWorkspace(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func at(_ seconds: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(step) }
        }
        func split() -> MainSplitViewController? {
            NSApp.windows.first { $0.contentViewController is MainSplitViewController }?.contentViewController as? MainSplitViewController
        }
        func names(_ workspace: Workspace?) -> String { workspace?.tabs.map { $0.customTitle ?? "?" }.joined(separator: " ") ?? "-" }
        var origin: Workspace?
        at(1.5) {
            guard let workspace = store.activeWorkspace, let first = workspace.tabs.first else { return }
            origin = workspace
            store.rename(workspace, to: "Origin")
            store.rename(first, to: "T1")
            for name in ["T2", "T3", "T4"] { store.addTab(to: workspace).map { store.rename($0, to: name) } }
            store.select(first)
        }
        at(3.0) {
            guard let workspace = origin, let group = workspace.focusedGroup, let sidebar = split()?.sidebar else { return }
            let bar = group.view.tabBar
            let t2 = group.tabs[1], t3 = group.tabs[2]
            // ⌘-click T2 and T3 (T1 is active): T1 joins the selection first, so take it out again.
            bar.testClick(t2, modifiers: .command)
            bar.testClick(t3, modifiers: .command)
            bar.testClick(group.tabs[0], modifiers: .command)
            check("⌘-click selects tabs", bar.testSelectedCount == 2 && bar.testHighlighted == 2, "selected \(bar.testSelectedCount), highlighted \(bar.testHighlighted)")
            // Drag T2 (carrying T3) into empty sidebar space.
            let empty = sidebar.testEmptySpacePoint
            bar.testDrag(t2, toWindowPoint: empty)
            check("empty sidebar space shows the New workspace box", sidebar.testNewWorkspaceDropVisible, "shown: \(sidebar.testNewWorkspaceDropVisible)")
            bar.testEndDrag(atWindowPoint: empty)
            let created = store.activeWorkspace
            check("dropped there: a new workspace with both tabs", created !== workspace && names(created) == "T2 T3" && names(workspace) == "T1 T4"
                  && store.workspaces.firstIndex { $0 === created } == (store.workspaces.firstIndex { $0 === workspace } ?? -2) + 1
                  && !sidebar.testNewWorkspaceDropVisible,
                  "new: \(names(created)); origin: \(names(workspace)); workspaces \(store.workspaces.count)")
        }
        at(4.0) {
            guard let workspace = origin, let created = store.workspaces.first(where: { $0 !== workspace }),
                  let sidebar = split()?.sidebar else { return }
            store.select(workspace)
            // T4 onto the new workspace's card.
            guard let group = workspace.focusedGroup, let card = sidebar.testCardPoint(created) else { return }
            let t4 = group.tabs.last!
            group.view.tabBar.testDrag(t4, toWindowPoint: card)
            group.view.tabBar.testEndDrag(atWindowPoint: card)
            check("dropped on a card: moves there", names(created) == "T2 T3 T4" && names(workspace) == "T1", "new: \(names(created)); origin: \(names(workspace))")
            // Right-click → Move to New Workspace on T1: Origin is left empty and closes.
            store.select(workspace)
            guard let t1 = workspace.tabs.first else { return }
            let titles = workspace.focusedGroup?.view.tabBar.testMenuTitles(for: t1) ?? []
            check("tab menu has the move options", titles.contains("Move to New Workspace") && titles.contains("Move to Workspace"), titles.joined(separator: " | "))
            workspace.focusedGroup?.view.tabBar.testMenuAction("Move to New Workspace", for: t1)
            check("Move to New Workspace; emptied workspace closes", !store.workspaces.contains { $0 === workspace } && names(store.activeWorkspace) == "T1" && store.workspaces.count == 2,
                  "workspaces: \(store.workspaces.map(names).joined(separator: " | "))")
            lines.append(failed ? "FAIL" : "PASS")
            try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            exit(failed ? 1 : 0)
        }
    }

    private static func groupDrag(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func at(_ seconds: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(step) }
        }
        func split() -> MainSplitViewController? {
            NSApp.windows.first { $0.contentViewController is MainSplitViewController }?.contentViewController as? MainSplitViewController
        }
        /// A point on a group, in window coordinates: its tab row at x, or its terminal at fractions.
        func rowPoint(_ group: TabGroup, x: CGFloat) -> NSPoint {
            let bar = group.view.tabBar
            return bar.convert(NSPoint(x: x, y: bar.bounds.midY), to: nil)
        }
        func contentPoint(_ group: TabGroup, fx: CGFloat, fy: CGFloat) -> NSPoint {
            let area = group.view.testContentFrame
            return group.view.convert(NSPoint(x: area.minX + area.width * fx, y: area.minY + area.height * fy), to: nil)
        }
        func names(_ group: TabGroup?) -> String { group?.tabs.map { $0.customTitle ?? "?" }.joined(separator: " ") ?? "-" }
        var a: TabGroup?, b: TabGroup?
        at(1.5) {
            guard let workspace = store.activeWorkspace, let first = workspace.tabs.first else { return }
            store.rename(first, to: "A1")
            store.addTab(to: workspace).map { store.rename($0, to: "A2") }
            store.addTab(to: workspace).map { store.rename($0, to: "A3") }
            a = workspace.focusedGroup
            store.split(sideBySide: true).map { store.rename($0, to: "B1") }
            b = workspace.focusedGroup
        }
        at(3.0) {
            guard let workspace = store.activeWorkspace, let a, let b else { return }
            check("setup: two groups", workspace.groups.count == 2 && names(a) == "A1 A2 A3" && names(b) == "B1", "\(names(a)) | \(names(b))")
            // 1. A2 onto B's tab row, before B1.
            let a2 = a.tabs[1]
            let target = rowPoint(b, x: 4)
            a.view.tabBar.testDrag(a2, toWindowPoint: target)
            check("1 hovering another row shows its insertion line", b.view.tabBar.testInsertionShown, "shown: \(b.view.tabBar.testInsertionShown)")
            a.view.tabBar.testEndDrag(atWindowPoint: target)
            check("1 dropped on another row: lands there", names(a) == "A1 A3" && names(b) == "A2 B1" && workspace.activeTab === a2,
                  "\(names(a)) | \(names(b))")
            // 2. A3 onto B's terminal, right edge: a new group to B's right.
            let a3 = a.tabs[1]
            let edge = contentPoint(b, fx: 0.95, fy: 0.5)
            a.view.tabBar.testDrag(a3, toWindowPoint: edge)
            check("2 hovering an edge previews the split", b.view.testPreviewVisible, "preview: \(b.view.testPreviewVisible)")
            a.view.tabBar.testEndDrag(atWindowPoint: edge)
            let groups = workspace.groups
            let c = groups.last
            check("2 dropped on an edge: a new split there", groups.count == 3 && groups[1] === b && names(c) == "A3" && names(a) == "A1",
                  "groups \(groups.map(names).joined(separator: " | "))")
        }
        at(4.0) {
            guard let workspace = store.activeWorkspace, let a, let b, let c = workspace.groups.last else { return }
            check("2 no preview left over", !b.view.testPreviewVisible && !b.view.tabBar.testInsertionShown, "preview \(b.view.testPreviewVisible)")
            let bFrame = b.view.convert(b.view.bounds, to: nil), cFrame = c.view.convert(c.view.bounds, to: nil)
            check("2 the new split sits right of B, both usable", cFrame.minX >= bFrame.maxX - 2 && bFrame.width > 150 && cFrame.width > 150,
                  "B \(Int(bFrame.width)) wide, C \(Int(cFrame.width)) wide at x \(Int(cFrame.minX))")
            // 3. A1 (A's last tab) into B's middle: it joins B, and the empty group A disappears.
            let a1 = a.tabs[0]
            let middle = contentPoint(b, fx: 0.5, fy: 0.5)
            a.view.tabBar.testDrag(a1, toWindowPoint: middle)
            a.view.tabBar.testEndDrag(atWindowPoint: middle)
            check("3 dropped in the middle: joins; emptied group disappears", workspace.groups.count == 2 && workspace.groups.first === b && names(b) == "A2 B1 A1",
                  "groups \(workspace.groups.map(names).joined(separator: " | "))")
            // 4. C's only tab onto C's own edge: nothing happens.
            let a3 = c.tabs[0]
            let ownEdge = contentPoint(c, fx: 0.05, fy: 0.5)
            c.view.tabBar.testDrag(a3, toWindowPoint: ownEdge)
            let previewed = c.view.testPreviewVisible
            c.view.tabBar.testEndDrag(atWindowPoint: ownEdge)
            check("4 own edge with one tab: no preview, no change", !previewed && workspace.groups.count == 2 && names(c) == "A3",
                  "previewed \(previewed), groups \(workspace.groups.count)")
            // The layout survives a save.
            store.saveNow()
            let saved = (try? String(contentsOf: TerminalConfigFile.directory.appendingPathComponent("workspaces.json"), encoding: .utf8)) ?? ""
            check("groups are saved", saved.contains("\"groups\"") && saved.contains("\"sideBySide\":true"), saved.contains("\"groups\"") ? "saved" : "missing")
            lines.append(failed ? "FAIL" : "PASS")
            try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            exit(failed ? 1 : 0)
        }
    }

    private static func tabDrag(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func finish() {
            lines.append(failed ? "FAIL" : "PASS")
            try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            exit(failed ? 1 : 0)
        }
        func at(_ seconds: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(step) }
        }
        func split() -> MainSplitViewController? {
            NSApp.windows.first { $0.contentViewController is MainSplitViewController }?.contentViewController as? MainSplitViewController
        }
        func bar() -> TabBarView? { split()?.terminalArea.tabBar }
        var main: Workspace?
        var other: Workspace?
        at(1.5) {
            guard let workspace = store.activeWorkspace else { return }
            main = workspace
            store.rename(workspace, to: "Main")
            other = store.addWorkspace(name: "Other")
            store.select(workspace)
            for _ in 2...10 { store.addTab(to: workspace) }
            for (index, tab) in workspace.tabs.enumerated() { tab.customTitle = "T\(index + 1)" }
            store.select(workspace.tabs[0])
        }
        func names(_ workspace: Workspace?) -> String { workspace?.tabs.map { $0.customTitle ?? "?" }.joined(separator: " ") ?? "" }
        at(3.0) {
            guard let workspace = main, let bar = bar() else { return }
            let first = workspace.tabs[0]
            let width = bar.testTabWidth
            check("setup: row overflows", bar.testVisibleWidth < width * CGFloat(workspace.tabs.count),
                  "\(workspace.tabs.count) tabs × \(Int(width)) pt in \(Int(bar.testVisibleWidth)) pt")
            // Drag T1 to the boundary after T4: a floating copy follows, nothing moves until the drop.
            for slot in [1.0, 2.0, 3.0, 4.0] { bar.testDrag(first, toBarX: width * CGFloat(slot) + 3 - bar.testScrollOffset) }
            check("while dragging: floating copy, order unchanged", bar.testGhostVisible && names(workspace).hasPrefix("T1 T2 T3 T4"),
                  "copy shown: \(bar.testGhostVisible), order \(names(workspace))")
            bar.testEndDrag()
            check("drop lands at the line", names(workspace).hasPrefix("T2 T3 T4 T1 T5") && !bar.testGhostVisible, names(workspace))
            // Hold it at the right edge until the row has scrolled to the end, then drop.
            bar.testDrag(first, toBarX: bar.testVisibleWidth - 5)
        }
        func waitForEnd(_ tries: Int) {
            at(0.25) {
                guard let workspace = main, let bar = bar() else { return }
                let maxOffset = bar.testTabWidth * CGFloat(workspace.tabs.count) - bar.testVisibleWidth
                if bar.testScrollOffset < maxOffset - 1, tries > 0 { waitForEnd(tries - 1); return }
                check("holding at the edge scrolls the row", bar.testScrollOffset > 1, "scrolled \(Int(bar.testScrollOffset)) of \(Int(maxOffset)) pt")
                bar.testEndDrag()
                check("…and the drop lands at the end", workspace.tabs.last?.customTitle == "T1", names(workspace))
                // Dropped in the middle of the terminal: nothing happens.
                let before = names(workspace)
                let t2 = workspace.tabs[0]
                if let window = bar.window, let content = window.contentView {
                    let middle = NSPoint(x: content.bounds.midX, y: content.bounds.midY - 100)
                    bar.testDrag(t2, toWindowPoint: middle)
                    bar.testEndDrag(atWindowPoint: middle)
                }
                check("drop elsewhere does nothing", names(workspace) == before && store.workspaces.count == 2, names(workspace))
                // Dropped on the Other workspace's card: the tab moves there.
                guard let other, let sidebar = split()?.sidebar,
                      let row = store.workspaces.firstIndex(where: { $0 === other }) else { finish(); return }
                let table = sidebar.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTableView }.first
                guard let table else { check("sidebar", false, "no table"); finish(); return }
                let rect = table.rect(ofRow: row)
                let card = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
                bar.testDrag(t2, toWindowPoint: card)
                let highlighted = (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? WorkspaceRowView)?.isDropTarget == true
                bar.testEndDrag(atWindowPoint: card)
                check("hovering a card highlights it", highlighted, "highlighted: \(highlighted)")
                check("drop on a card moves the tab there", other.tabs.contains { $0 === t2 } && !workspace.tabs.contains { $0 === t2 } && store.activeWorkspace === other,
                      "Other: \(names(other)); Main has \(workspace.tabs.count) tabs; open: \(store.activeWorkspace?.displayName ?? "none")")
                finish()
            }
        }
        at(3.5) { waitForEnd(40) }
    }

    /// Phase 1 of the crash test: builds two workspaces with tabs, names, a split and a Claude
    /// session (reported through a hook event), waits for the automatic save, then writes `output`.
    /// The test script then kills Dork with SIGKILL: nothing is saved on the way out.
    private static func restoreSetup(output: String) {
        let store = WorkspaceStore.shared
        func at(_ seconds: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(step) }
        }
        at(1.5) {
            guard let first = store.activeWorkspace, let a1 = first.tabs.first else { return }
            store.rename(first, to: "Alpha")
            store.rename(a1, to: "alpha one")
            guard let a2 = store.addTab(to: first, cwd: "/tmp") else { return }
            store.rename(a2, to: "alpha two")
            let second = store.addWorkspace(folder: "/usr", name: "Beta")
            guard let b1 = second.tabs.first else { return }
            store.rename(b1, to: "beta left")
            // A split to the right: its own group and tab, where Claude "runs".
            guard let right = store.split(sideBySide: true) else { return }
            store.rename(right, to: "beta right")
            // A second tab in the left group.
            store.select(b1)
            store.addTab(to: second, cwd: "/var").map { store.rename($0, to: "beta var") }
            // Once its shell is up: focus the left group, then cd in the right one, so an unfocused
            // group's folder must be saved too.
            @MainActor func whenReady(_ tries: Int) {
                at(0.25) {
                    guard right.hasShownPrompt || tries == 0 else { whenReady(tries - 1); return }
                    store.select(b1)
                    store.select(a2)
                    right.surface.performBinding("text:cd /tmp\\r")
                    waitForSave(80)
                }
            }
            // Claude "starts" in the right group's tab: its hooks report a session there.
            store.handleHook(ClaudeHooks.Event(event: "SessionStart", tab: right.id.uuidString, pane: right.focusedPane.id.uuidString,
                                               session: "selftest-session", transcript: nil, activity: nil, message: nil))
            store.select(a2)
            whenReady(120)
        }
        // Ready once the cd has been seen and saved (a save runs within a second of a change).
        @MainActor func waitForSave(_ tries: Int) {
            at(0.25) {
                let panes = store.allTabs.flatMap(\.panes)
                let cdSeen = panes.filter { $0.cwd == "/tmp" || $0.cwd == "/private/tmp" }.count >= 2 && panes.count == 5
                guard cdSeen || tries == 0 else { waitForSave(tries - 1); return }
                at(1.5) {
                    let state = store.allTabs.flatMap { tab in tab.panes.map { "\(tab.displayTitle): \($0.cwd) prompt=\($0.hasShownPrompt)" } }
                    try? (["ready"] + state).joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                }
            }
        }
    }

    /// Phase 2: Dork was killed and relaunched; checks what came back (before any shell has typed).
    private static func restoreCheck(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        let names = store.workspaces.map(\.displayName)
        check("workspaces", names == ["Alpha", "Beta"], names.joined(separator: ", "))
        let alpha = store.workspaces.first, beta = store.workspaces.dropFirst().first
        check("Alpha's tabs and names", alpha?.tabs.map(\.displayTitle) == ["alpha one", "alpha two"],
              alpha?.tabs.map(\.displayTitle).joined(separator: ", ") ?? "none")
        check("tab folders", alpha?.tabs.last?.cwd == "/tmp" || alpha?.tabs.last?.cwd == "/private/tmp", alpha?.tabs.last?.cwd ?? "none")
        check("active workspace and tab", store.activeWorkspace === alpha && alpha?.activeTab === alpha?.tabs.last,
              "\(store.activeWorkspace?.displayName ?? "none"), tab \(store.activeTab?.displayTitle ?? "none")")
        let groups = beta?.groups ?? []
        var sideBySide = false
        if case .split(_, let side, _, _, _)? = beta?.layout { sideBySide = side }
        let left = groups.first?.tabs ?? [], right = groups.last?.tabs ?? []
        check("Beta's groups came back", groups.count == 2 && sideBySide && left.map(\.displayTitle) == ["beta left", "beta var"] && right.map(\.displayTitle) == ["beta right"],
              "groups \(groups.count), side by side \(sideBySide), left \(left.map(\.displayTitle)), right \(right.map(\.displayTitle))")
        check("each tab's own folder", left.first?.cwd == "/usr" && (right.first?.cwd == "/tmp" || right.first?.cwd == "/private/tmp"),
              "left \(left.first?.cwd ?? "-"), right \(right.first?.cwd ?? "-")")
        check("focused group", beta?.focusedGroup === groups.first && groups.first?.activeTab === left.first,
              "left focused: \(beta?.focusedGroup === groups.first)")
        let resume = right.first?.panes.first?.pendingInput ?? ""
        check("Claude resumes in its own tab", resume.contains("claude --resume selftest-session") && left.allSatisfy { $0.panes.first?.pendingInput == nil },
              "right: \(resume.isEmpty ? "nothing" : resume)")
        // Quitting again before pressing Return keeps the session to resume.
        store.saveNow()
        let again = (try? String(contentsOf: TerminalConfigFile.directory.appendingPathComponent("workspaces.json"), encoding: .utf8)) ?? ""
        check("a second restart still offers the resume", again.contains("selftest-session"), again.contains("selftest-session") ? "kept" : "lost")
        // Don't let the shells type the resume command in this test copy.
        for pane in store.allTabs.flatMap(\.panes) { pane.pendingInput = nil }
        lines.append(failed ? "FAIL" : "PASS")
        try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
        exit(failed ? 1 : 0)
    }

    private static func switchers(output: String) {
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func mainWindow() -> NSWindow? { NSApp.windows.first { $0.contentViewController is MainSplitViewController } }
        func controls(in view: NSView) -> [ThemedSegmentedControl] {
            (view as? ThemedSegmentedControl).map { [$0] } ?? view.subviews.flatMap(controls(in:))
        }
        /// A real click: mouse down and up at the point, through the window like AppKit delivers them.
        func click(_ control: NSSegmentedControl, at point: NSPoint) {
            guard let window = control.window else { return }
            let location = control.convert(point, to: nil)
            let time = ProcessInfo.processInfo.systemUptime
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            }
            // The control may track the mouse in its own loop; the mouse-up waiting in the queue ends it.
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
            window.sendEvent(event(.leftMouseDown))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            MainActor.assumeIsolated {
                guard let split = mainWindow()?.contentViewController as? MainSplitViewController else { return }
                // Like the report: History shown, panel closed, then opened with its title-bar button.
                split.showHistory(nil)
                split.toggleRightPanel(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { split.toggleRightPanel(nil) } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    MainActor.assumeIsolated {
                        guard let window = mainWindow(), let content = window.contentView else { return }
                        // The section switcher, then (on Agents) the Claude sessions / All apps and sort switchers.
                        @MainActor func run(_ control: ThemedSegmentedControl, name: String) {
                            let frames = control.drawnSegmentFrames
                            var results: [String] = []
                            var ok = true
                            for (index, frame) in frames.enumerated() {
                                click(control, at: NSPoint(x: frame.midX, y: frame.midY))
                                let got = control.selectedSegment
                                if got != index { ok = false }
                                results.append("\(control.label(forSegment: index) ?? "?")→\(got >= 0 ? control.label(forSegment: got) ?? "?" : "none")")
                            }
                            check("\(name): each drawn label selects itself", ok, results.joined(separator: ", "))
                        }
                        let all = controls(in: content)
                        guard let sections = all.first(where: { $0.label(forSegment: 0) == "Files" }) else {
                            check("found switchers", false, "none")
                            try? (lines + ["FAIL"]).joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                            exit(1)
                        }
                        check("switchers take the first click in an inactive window", sections.acceptsFirstMouse(for: nil),
                              "accepts first click: \(sections.acceptsFirstMouse(for: nil)) (window active now: \(window.isKeyWindow))")
                        run(sections, name: (0..<sections.segmentCount).compactMap { sections.label(forSegment: $0) }.joined(separator: "/"))
                        // Back to Agents by clicking it, then its own switchers.
                        if let agents = sections.drawnSegmentFrames[safe: 2] { click(sections, at: NSPoint(x: agents.midX, y: agents.midY)) }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            MainActor.assumeIsolated {
                                // Sort first: choosing "All apps" hides it.
                                let inner = controls(in: content).filter { $0 !== sections && $0.window != nil && !$0.isHiddenOrHasHiddenAncestor }
                                    .sorted { $0.segmentCount > $1.segmentCount }
                                for control in inner { run(control, name: (0..<control.segmentCount).compactMap { control.label(forSegment: $0) }.joined(separator: "/")) }
                                lines.append(failed ? "FAIL" : "PASS")
                                try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                                exit(failed ? 1 : 0)
                            }
                        }
                    }
                }
            }
        }
    }

    private static func panes(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func split() -> MainSplitViewController? {
            NSApp.windows.first { $0.contentViewController is MainSplitViewController }?.contentViewController as? MainSplitViewController
        }
        func sheet() -> NSWindow? { NSApp.windows.first { $0.contentViewController is MainSplitViewController }?.attachedSheet }
        func frame(_ group: TabGroup) -> NSRect { group.view.convert(group.view.bounds, to: nil) }
        func at(_ seconds: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(step) }
        }
        var first: TabGroup?, second: TabGroup?, third: TabGroup?
        at(3.0) {
            guard let workspace = store.activeWorkspace else { return }
            first = workspace.focusedGroup
            split()?.splitRight(nil)
            second = workspace.focusedGroup
            let surface = workspace.activeTab?.surface
            check("1 split right: a new group with its own tab, focused", workspace.groups.count == 2 && second !== first
                  && second?.tabs.count == 1 && surface?.window?.firstResponder === surface,
                  "groups \(workspace.groups.count), new group's tabs \(second?.tabs.count ?? 0)")
            split()?.splitDown(nil)
            third = workspace.focusedGroup
        }
        at(4.5) {
            guard let workspace = store.activeWorkspace, let first, let second, let third else { return }
            let a = frame(first), b = frame(second), c = frame(third)
            check("2 placed: right, then below it", b.minX >= a.maxX - 2 && abs(a.width - b.width) < 4 && c.maxY <= b.minY + 2 && abs(c.minX - b.minX) < 2,
                  "left \(Int(a.width)) wide, right \(Int(b.width)) wide; lower below upper: \(c.maxY <= b.minY + 2)")
            check("2 every group has its own tab row", [first, second, third].allSatisfy { $0.view.tabBar.window != nil && $0.view.tabBar.frame.height > 20 },
                  "rows on screen: \([first, second, third].filter { $0.view.tabBar.window != nil }.count)")
            let dimmed = workspace.groups.map(\.view.isDimmed)
            check("2 only unfocused groups dimmed", dimmed == [true, true, false], "\(dimmed)")
            // A new tab goes into the focused group only.
            store.addTab(to: third)
            check("3 new tab stays in its group", third.tabs.count == 2 && first.tabs.count == 1 && second.tabs.count == 1,
                  "tabs per group: \(workspace.groups.map(\.tabs.count))")
        }
        at(6.5) {
            guard let workspace = store.activeWorkspace, let first, let second, let third else { return }
            split()?.focusPaneLeft(nil)
            check("4 ⌥⌘← focuses the left group", workspace.focusedGroup === first, "left focused: \(workspace.focusedGroup === first)")
            split()?.nextPane(nil)
            check("4 ⌘] next group", workspace.focusedGroup === second, "second focused: \(workspace.focusedGroup === second)")
            split()?.previousPane(nil)
            split()?.previousPane(nil)
            check("4 ⌘[ wraps around", workspace.focusedGroup === third, "third focused: \(workspace.focusedGroup === third)")
            // ⌘W on the third group's second tab, then its first: the group disappears.
            split()?.closeTab(nil)
            split()?.closeTab(nil)
            check("5 ⌘W on a group's last tab removes the group", sheet() == nil && workspace.groups.count == 2 && workspace.groups.last === second,
                  "asked: \(sheet() != nil), groups \(workspace.groups.count)")
            store.activeTab?.surface.performBinding("text:sleep 30\\r")
        }
        at(9.0) {
            guard let workspace = store.activeWorkspace, let first else { return }
            split()?.closeTab(nil)
            let asked = sheet() != nil
            if let sheet = sheet(), let window = sheet.sheetParent { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
            check("6 busy tab asks; Cancel keeps it", asked && workspace.groups.count == 2, "asked: \(asked), groups \(workspace.groups.count)")
            // The left group's shell exits: only that group closes.
            store.select(first.tabs[0])
            first.tabs[0].surface.performBinding("text:exit\\r")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                MainActor.assumeIsolated {
                    check("7 exit closes only its group", workspace.groups.count == 1 && store.activeWorkspace === workspace,
                          "groups \(workspace.groups.count)")
                    check("7 one group, not dimmed", workspace.groups.first?.view.isDimmed == false, "dimmed: \(workspace.groups.first?.view.isDimmed ?? true)")
                    // A theme switch keeps every group's terminal running and on screen.
                    Settings.themeID = "ocean"
                    split()?.splitRight(nil)
                    Appearance.apply()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        MainActor.assumeIsolated {
                            let window = NSApp.windows.first { $0.contentViewController is MainSplitViewController }
                            let onScreen = workspace.groups.allSatisfy { $0.activeTab?.surface.window === window && $0.view.window === window }
                            check("8 theme switch keeps groups", workspace.groups.count == 2 && onScreen, "groups on screen: \(onScreen)")
                            Settings.themeID = "dork"
                            Appearance.apply()
                            lines.append(failed ? "FAIL" : "PASS")
                            try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                            exit(failed ? 1 : 0)
                        }
                    }
                }
            }
        }
    }

    /// Runs on a background queue like the real check, in throwaway repositories.
    private static func git(output: String) {
        DispatchQueue.global().async {
            var lines: [String] = []
            var failed = false
            func check(_ name: String, _ ok: Bool, _ detail: String) {
                lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
                if !ok { failed = true }
            }
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent("dork-git-test-\(UUID().uuidString)")
            let repo = root.appendingPathComponent("repo")
            try? fm.createDirectory(at: repo, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: root) }
            func run(_ args: [String]) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: GitChanges.gitPath ?? "/usr/bin/git")
                p.arguments = ["-C", repo.path, "-c", "user.name=Dork", "-c", "user.email=test@dork.invalid"] + args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try? p.run()
                p.waitUntilExit()
            }
            check("git found", GitChanges.gitPath != nil, GitChanges.gitPath ?? "none")
            guard let git = GitChanges.gitPath else { return }
            run(["init", "-q"])
            try? "one\n".write(to: repo.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
            run(["add", "file.txt"])
            run(["commit", "-q", "-m", "first"])
            let clean = GitChanges.status(git: git, directory: repo.path, timeout: 3)
            check("clean repo", clean == false, "\(String(describing: clean))")
            try? "two\n".write(to: repo.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
            let dirty = GitChanges.status(git: git, directory: repo.path, timeout: 3)
            check("changed file", dirty == true, "\(String(describing: dirty))")
            try? "new\n".write(to: repo.appendingPathComponent("untracked.txt"), atomically: true, encoding: .utf8)
            run(["checkout", "-q", "file.txt"])
            let untracked = GitChanges.status(git: git, directory: repo.path, timeout: 3)
            check("only an untracked file", untracked == false, "\(String(describing: untracked)) (untracked files don't count)")
            // A git that never answers.
            let stuck = root.appendingPathComponent("stuck-git")
            try? "#!/bin/sh\nsleep 30\n".write(to: stuck, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stuck.path)
            let started = Date()
            let hung = GitChanges.status(git: stuck.path, directory: repo.path, timeout: 1)
            let took = Date().timeIntervalSince(started)
            check("stuck git is cut off", hung == nil && took < 3, String(format: "gave up after %.1f s", took))
            // The scan's call returns at once even while a check is running.
            let callStart = Date()
            _ = GitInfo.read(for: repo.path)
            let callTook = Date().timeIntervalSince(callStart)
            check("scan never waits", callTook < 0.05, String(format: "%.1f ms", callTook * 1000))
            lines.append(failed ? "FAIL" : "PASS")
            try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            exit(failed ? 1 : 0)
        }
    }

    /// The selection logic behind History's Clear menu and the automatic clear, on made-up conversations.
    private static func history(output: String) {
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        let now = Date()
        let here = TranscriptStore.projectFolderName(for: "/Users/test/dev/app")
        let elsewhere = TranscriptStore.projectFolderName(for: "/Users/test/other")
        func conversation(_ id: String, hoursAgo: Double, folder: String) -> HistoryCleaner.Conversation {
            HistoryCleaner.Conversation(url: URL(fileURLWithPath: "/nonexistent/\(folder)/\(id).jsonl"),
                                        modified: now.addingTimeInterval(-hoursAgo * 3600), projectFolder: folder)
        }
        let all = [
            conversation("a", hoursAgo: 0.5, folder: here),
            conversation("b", hoursAgo: 30, folder: here),
            conversation("c", hoursAgo: 24 * 10, folder: here),
            conversation("d", hoursAgo: 2, folder: elsewhere),
            conversation("running", hoursAgo: 0.1, folder: here),
        ]
        func ids(_ list: [HistoryCleaner.Conversation]) -> String {
            list.map { $0.url.deletingPathExtension().lastPathComponent }.sorted().joined(separator: ",")
        }
        let lastDay = now.addingTimeInterval(-86_400)...Date.distantFuture
        let r1 = HistoryCleaner.matching(all, in: lastDay, directory: "/Users/test/dev/app", running: ["running"])
        check("last 24 hours, this folder", ids(r1) == "a", ids(r1))
        let r2 = HistoryCleaner.matching(all, in: lastDay, directory: nil, running: ["running"])
        check("last 24 hours, all folders", ids(r2) == "a,d", ids(r2))
        let r3 = HistoryCleaner.matching(all, in: Date.distantPast...Date.distantFuture, directory: "/Users/test/dev/app", running: [])
        check("all time, nothing running", ids(r3) == "a,b,c,running", ids(r3))
        let older = HistoryCleaner.matching(all, in: Date.distantPast...now.addingTimeInterval(-7 * 86_400), directory: nil, running: ["running"])
        check("automatic: older than 7 days", ids(older) == "c", ids(older))
        lines.append(failed ? "FAIL" : "PASS")
        try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
        exit(failed ? 1 : 0)
    }

    /// Closing the window hides it and keeps sessions running; the Dock icon brings it back.
    private static func window(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        func mainWindow() -> NSWindow? { NSApp.windows.first { $0.contentViewController is MainSplitViewController } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated { _ = store.addTab(initialInput: "sleep 60\n") }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            MainActor.assumeIsolated {
                let tabID = store.activeTab?.id
                mainWindow()?.performClose(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    MainActor.assumeIsolated {
                        check("window hidden", mainWindow()?.isVisible == false, "visible: \(mainWindow()?.isVisible ?? false)")
                        check("app still running", true, "this line ran after closing")
                        check("tab still open", tabID.flatMap(store.tab(id:)) != nil && store.activeTab?.needsConfirmBeforeClosing == true,
                              "busy: \(store.activeTab?.needsConfirmBeforeClosing ?? false)")
                        _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            MainActor.assumeIsolated {
                                check("Dock click reopens", mainWindow()?.isVisible == true && store.activeTab?.id == tabID,
                                      "visible: \(mainWindow()?.isVisible ?? false), same tab: \(store.activeTab?.id == tabID)")
                                lines.append(failed ? "FAIL" : "PASS")
                                try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                                exit(failed ? 1 : 0)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Drops two files (one with a space in its name) on the terminal and checks the typed text.
    private static func drop(output: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            MainActor.assumeIsolated {
                var lines: [String] = []
                let pasteboard = NSPasteboard(name: NSPasteboard.Name("dev.dork.selftest.\(UUID().uuidString)"))
                pasteboard.clearContents()
                let files = [URL(fileURLWithPath: "/tmp/plain.txt"), URL(fileURLWithPath: "/tmp/My Notes/it's.md")]
                pasteboard.writeObjects(files as [NSURL])
                let text = TerminalSurfaceView.dropText(from: pasteboard) ?? "nil"
                let expected = "'/tmp/plain.txt' '/tmp/My Notes/it'\\''s.md' "
                lines.append("\(text == expected ? "ok  " : "FAIL") quoted paths: \(text)")
                let accepted = WorkspaceStore.shared.activeTab?.surface.acceptDrop(from: pasteboard) ?? false
                lines.append("\(accepted ? "ok  " : "FAIL") typed into terminal: \(accepted)")
                lines.append(text == expected && accepted ? "PASS" : "FAIL")
                pasteboard.releaseGlobally()
                try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            }
        }
    }

    private static func organize(output: String) {
        let store = WorkspaceStore.shared
        var lines: [String] = []
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated {
                guard let workspace = store.activeWorkspace, let first = workspace.activeTab else { return }
                let second = store.addTab()!
                let third = store.addTab()!

                store.rename(first, to: "server")
                check("rename shows", first.displayTitle == "server", "title: \(first.displayTitle)")
                store.saveNow()
                let saved = (try? String(contentsOf: TerminalConfigFile.directory.appendingPathComponent("workspaces.json"), encoding: .utf8)) ?? ""
                check("rename is saved", saved.contains("\"server\""), "found in workspaces.json: \(saved.contains("\"server\""))")
                store.rename(first, to: "  ")
                check("empty name resets", first.customTitle == nil, "custom title: \(first.customTitle ?? "nil")")

                store.moveTab(first, to: 2)
                let order = workspace.tabs.map { $0 === first ? "1" : $0 === second ? "2" : $0 === third ? "3" : "?" }.joined()
                check("move tab to end", order == "231", "order: \(order)")
                store.moveTab(first, to: 0)
                let back = workspace.tabs.map { $0 === first ? "1" : $0 === second ? "2" : $0 === third ? "3" : "?" }.joined()
                check("move tab to start", back == "123", "order: \(back)")

                let other = store.addWorkspace(name: "Second")
                store.moveWorkspace(from: 1, to: 0)
                check("move workspace up", store.workspaces.first === other, "first: \(store.workspaces.first?.displayName ?? "-")")

                // Naming like cmux: follows the active tab's title until renamed.
                let followed = store.addWorkspace()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    MainActor.assumeIsolated {
                        check("name follows tab title", followed.customName == nil && followed.displayName == "~", "name: \(followed.displayName)")
                        store.rename(followed, to: "Work")
                        check("rename sticks", followed.displayName == "Work", "name: \(followed.displayName)")
                        store.rename(followed, to: "")
                        check("empty rename follows again", followed.customName == nil && followed.displayName == "~", "name: \(followed.displayName)")
                        lines.append(failed ? "FAIL" : "PASS")
                        try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                        exit(failed ? 1 : 0)
                    }
                }
            }
        }
    }
}
#endif
