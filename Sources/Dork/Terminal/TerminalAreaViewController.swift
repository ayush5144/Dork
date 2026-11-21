import AppKit

/// Center pane: tab bar on top, terminal below.
/// Milestone 0: one tab running the login shell. Tabs and splits come in milestone 1.
@MainActor
final class TerminalAreaViewController: NSViewController {
    private let tabTitle = Theme.label("zsh", size: 13, color: Theme.text)
    private let terminalContainer = NSView()
    private var terminal: TerminalSurfaceView?

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.background.cgColor

        let tabBar = NSView()
        tabBar.wantsLayer = true
        tabBar.layer?.backgroundColor = Theme.panel.cgColor
        let divider = NSBox()
        divider.boxType = .custom
        divider.fillColor = Theme.border
        divider.borderWidth = 0

        for v in [tabBar, divider, terminalContainer] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        tabTitle.translatesAutoresizingMaskIntoConstraints = false
        tabBar.addSubview(tabTitle)

        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: 36),
            tabTitle.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor, constant: 14),
            tabTitle.trailingAnchor.constraint(lessThanOrEqualTo: tabBar.trailingAnchor, constant: -14),
            tabTitle.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor),
            divider.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            terminalContainer.topAnchor.constraint(equalTo: divider.bottomAnchor),
            terminalContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            terminalContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            terminalContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        openShell()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if let terminal { view.window?.makeFirstResponder(terminal) }
    }

    /// Starts a shell in the user's home folder. When it exits, a fresh one replaces it.
    private func openShell() {
        terminal?.removeFromSuperview()
        let surface = TerminalSurfaceView(workingDirectory: NSHomeDirectory())
        surface.onTitleChange = { [weak self] title in self?.tabTitle.stringValue = title }
        surface.onProcessExit = { [weak self] in
            self?.tabTitle.stringValue = "zsh"
            self?.openShell()
        }
        surface.translatesAutoresizingMaskIntoConstraints = false
        terminalContainer.addSubview(surface)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: terminalContainer.topAnchor),
            surface.leadingAnchor.constraint(equalTo: terminalContainer.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: terminalContainer.trailingAnchor),
            surface.bottomAnchor.constraint(equalTo: terminalContainer.bottomAnchor),
        ])
        terminal = surface
        view.window?.makeFirstResponder(surface)
    }
}
