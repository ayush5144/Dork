#if DEBUG
import AppKit

/// Developer tool, debug builds only: `swift run Dork --self-test <close|organize> out.txt` drives real
/// actions through a set of scenarios and writes what happened, one line each, ending with PASS or FAIL.
///
/// - close: closing tabs and workspaces (including the last one), and when Dork asks first.
/// - organize: renaming tabs (and that names are saved), reordering tabs and workspaces.
/// - theme: switching theme live: no view keeps an old color, terminals carry over, terminal colors follow.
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
