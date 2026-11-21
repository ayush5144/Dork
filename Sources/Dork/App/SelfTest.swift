#if DEBUG
import AppKit

/// Developer tool, debug builds only: `swift run Dork --self-test close out.txt` drives the real
/// close actions through four scenarios and writes what happened, one line each, ending with PASS or FAIL.
@MainActor
enum SelfTest {
    static func run() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--self-test"), arguments.indices.contains(index + 2),
              arguments[index + 1] == "close" else { return }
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
}
#endif
