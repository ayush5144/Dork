#if DEBUG
import AppKit

/// Developer tool, debug builds only: `swift run Dork --self-test <close|organize> out.txt` drives real
/// actions through a set of scenarios and writes what happened, one line each, ending with PASS or FAIL.
///
/// - close: closing tabs and workspaces (including the last one), and when Dork asks first.
/// - organize: renaming tabs (and that names are saved), reordering tabs and workspaces.
@MainActor
enum SelfTest {
    static func run() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--self-test"), arguments.indices.contains(index + 2) else { return }
        if arguments[index + 1] == "organize" { organize(output: arguments[index + 2]); return }
        if arguments[index + 1] == "hooks" { hooks(output: arguments[index + 2]); return }
        if arguments[index + 1] == "drop" { drop(output: arguments[index + 2]); return }
        if arguments[index + 1] == "window" { window(output: arguments[index + 2]); return }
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
