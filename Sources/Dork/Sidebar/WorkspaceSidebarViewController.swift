import AppKit

/// Left sidebar. Placeholder content until milestone 2 (workspaces) and 4 (memory meter).
@MainActor
final class WorkspaceSidebarViewController: NSViewController {
    override func loadView() {
        let header = Theme.label("WORKSPACES", size: 11, weight: .medium, color: Theme.faint)
        let name = Theme.label("dork", weight: .semibold)
        let path = Theme.label(FileManager.default.currentDirectoryPath.replacingOccurrences(of: NSHomeDirectory(), with: "~"), size: 11, color: Theme.faint, mono: true)
        let row = NSStackView(views: [name, path])
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 2

        let meter = Theme.label("Claude sessions: tracked from milestone 4", size: 11, color: Theme.faint)

        let stack = NSStackView(views: [header, row, NSView(), meter])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 14, right: 14)
        stack.setHuggingPriority(.defaultLow, for: .vertical)

        let root = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
    }
}
