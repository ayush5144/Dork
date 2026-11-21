#if DEBUG
import AppKit

/// Developer tool, debug builds only: `swift run Dork --self-test <close|organize> out.txt` drives real
/// actions through a set of scenarios and writes what happened, one line each, ending with PASS or FAIL.
///
/// - close: closing tabs and workspaces, and when Dork asks first.
/// - organize: renaming tabs (and that names are saved), reordering tabs and workspaces.
@MainActor
enum SelfTest {
    static func run() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--self-test"), arguments.indices.contains(index + 2) else { return }
        if arguments[index + 1] == "organize" { organize(output: arguments[index + 2]); return }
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
            lines.append(failed ? "FAIL" : "PASS")
            try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            exit(failed ? 1 : 0) // skip the quit question: this is a test run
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
                check("move workspace up", store.workspaces.first === other, "first: \(store.workspaces.first?.name ?? "-")")

                lines.append(failed ? "FAIL" : "PASS")
                try? lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
                exit(failed ? 1 : 0)
            }
        }
    }
}
#endif
