import AppKit

/// Local: everything running on this Mac that listens on a port, and Docker. For each server: what it
/// is, whose it is (project, branch, folder), who started it (a Dork tab, Claude, an app, the
/// background), whether anything is connected, and Open / Go to Tab / Logs / Stop.
///
/// Dork's take on the `devlocal` tool, with its safety rules: only dev servers and databases are
/// stopped in bulk; system services and apps are listed (folded away) but never swept up.
@MainActor
final class LocalPanelViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row {
        case header(String, String?)
        case server(LocalServer)
        case project(LocalProject)
        case container(LocalContainer, nested: Bool)
        case systemToggle(Int)
        case note(String)
    }

    private let summary = Theme.label("", size: 16, weight: .semibold)
    private let subtitle = Theme.label("", size: 11, color: Theme.faint)
    private let bulk = NSButton(title: "Stop…", target: nil, action: nil)
    private let table = NSTableView()
    private var rows: [Row] = []
    private var showSystem = false

    override func loadView() {
        let root = NSView()
        bulk.bezelStyle = .push
        bulk.controlSize = .small
        bulk.target = self
        bulk.action = #selector(showBulkMenu(_:))
        bulk.toolTip = "Stop dev servers, databases or Docker in one go (system services and apps are never included)"
        PanelStyle.style(table)
        table.dataSource = self
        table.delegate = self
        table.selectionHighlightStyle = .none
        table.usesAutomaticRowHeights = false
        let scroll = PanelStyle.scrollView(for: table)
        for view in [summary, subtitle, bulk, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            summary.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            summary.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            bulk.centerYAnchor.constraint(equalTo: summary.centerYAnchor),
            bulk.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            summary.trailingAnchor.constraint(lessThanOrEqualTo: bulk.leadingAnchor, constant: -8),
            subtitle.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 2),
            subtitle.leadingAnchor.constraint(equalTo: summary.leadingAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: LocalMonitor.didUpdate, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: WorkspaceStore.didChange, object: nil)
        reload()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        LocalMonitor.shared.isVisible = true
        reload()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        LocalMonitor.shared.isVisible = false
    }

    @objc private func reload() {
        guard isViewLoaded else { return }
        let snapshot = LocalMonitor.shared.snapshot
        let dev = snapshot.servers.filter { $0.kind == .server }
        let databases = snapshot.servers.filter { $0.kind == .database }
        let system = snapshot.servers.filter { $0.kind == .system }
        var parts: [String] = []
        parts.append(dev.count == 1 ? "1 server" : "\(dev.count) servers")
        if !databases.isEmpty { parts.append(databases.count == 1 ? "1 database" : "\(databases.count) databases") }
        if snapshot.dockerCount > 0 { parts.append("\(snapshot.dockerCount) container\(snapshot.dockerCount == 1 ? "" : "s")") }
        summary.stringValue = LocalMonitor.shared.hasScanned ? parts.joined(separator: " · ") : "Looking…"
        let forgotten = snapshot.servers.filter(\.looksForgotten).count
        subtitle.stringValue = forgotten > 0
            ? "\(forgotten) look\(forgotten == 1 ? "s" : "") forgotten: up over a day, nothing connected"
            : "Servers and databases listening on this Mac, and Docker"
        subtitle.textColor = forgotten > 0 ? Theme.working : Theme.faint

        rows = []
        if !snapshot.projects.isEmpty || !snapshot.containers.isEmpty {
            rows.append(.header("Docker", nil))
            for project in snapshot.projects {
                rows.append(.project(project))
                rows += project.containers.map { .container($0, nested: true) }
            }
            rows += snapshot.containers.map { .container($0, nested: false) }
        } else if LocalScanner.docker != nil, snapshot.dockerStatus == nil, LocalMonitor.shared.hasScanned {
            rows.append(.header("Docker", nil))
            rows.append(.note("Docker isn't running."))
        }
        rows.append(.header("Dev servers & databases", nil))
        if dev.isEmpty && databases.isEmpty { rows.append(.note(LocalMonitor.shared.hasScanned ? "Nothing running." : "Looking…")) }
        rows += (dev + databases).map { .server($0) }
        if !system.isEmpty {
            rows.append(.systemToggle(system.count))
            if showSystem { rows += system.map { .server($0) } }
        }
        bulk.isEnabled = !(dev.isEmpty && databases.isEmpty && snapshot.dockerCount == 0)
        table.reloadData()
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .header: 28
        case .note, .systemToggle: 26
        case .server(let server): server.kind == .system ? 58 : 96
        case .project: 74
        case .container(_, let nested): nested ? 52 : 74
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title, _):
            let label = Theme.label(title.uppercased(), size: 10.5, weight: .semibold, color: Theme.faint)
            return Self.cell(with: label, leading: 10, bottom: -4)
        case .note(let text):
            return Self.cell(with: Theme.label(text, size: 11.5, color: Theme.faint), leading: 12, bottom: -6)
        case .systemToggle(let count):
            let toggle = ClosureButton(title: "\(count) system service\(count == 1 ? "" : "s") and app\(count == 1 ? "" : "s") · never stopped in bulk") { [weak self] in
                self?.showSystem.toggle()
                self?.reload()
            }
            toggle.isBordered = false
            toggle.font = Theme.font(11)
            toggle.contentTintColor = Theme.muted
            toggle.image = NSImage(systemSymbolName: showSystem ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
            toggle.imagePosition = .imageLeading
            return Self.cell(with: toggle, leading: 6, bottom: -4)
        case .server(let server):
            return serverRow(server)
        case .project(let project):
            return projectRow(project)
        case .container(let container, let nested):
            return containerRow(container, nested: nested)
        }
    }

    private static func cell(with content: NSView, leading: CGFloat, bottom: CGFloat) -> NSView {
        let cell = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading),
            content.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -10),
            content.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: bottom),
        ])
        return cell
    }

    // MARK: Rows

    private func serverRow(_ server: LocalServer) -> NSView {
        let row = LocalRowView()
        row.dotColor = server.connections > 0 ? Theme.ok : (server.looksForgotten ? Theme.working : Theme.idle)
        row.title = server.kind == .system ? server.name : server.command
        row.portsOpen = server.kind == .server
        row.ports = server.ports
        row.trailingText = Format.memory(server.memory)
        let place = [server.project.map { "\($0)\(server.branch.map { " · \($0)" } ?? "")" }, server.directory.map(Format.path)]
            .compactMap { $0 }.joined(separator: " — ")
        var activity = ["up \(Format.duration(server.uptime))"]
        activity.append(server.connections == 0 ? "nothing connected" : "\(server.connections) connection\(server.connections == 1 ? "" : "s")")
        if server.kind == .system {
            row.lines = [(([server.name == server.command ? nil : server.command, place.isEmpty ? nil : place].compactMap { $0 }.first ?? server.executable), Theme.faint)]
        } else {
            row.lines = [
                (place.isEmpty ? server.executable : place, Theme.muted),
                (activity.joined(separator: " · ") + " · " + originText(server.origin), server.looksForgotten ? Theme.working : Theme.faint),
            ]
        }
        row.toolTip = "pid \(server.pid) · \(server.command)\n\(server.executable)"
        guard server.kind != .system else { return row }

        // Databases speak their own protocols, not HTTP: no Open for them.
        if server.kind == .server, let port = server.ports.first {
            row.addButton("Open") { NSWorkspace.shared.open(URL(string: "http://localhost:\(port)")!) }
        }
        if let tab = tab(of: server.origin) {
            row.addButton("Go to Tab") { WorkspaceStore.shared.select(tab) }
        }
        if server.logFile != nil {
            row.addButton("Logs") { [weak self] in self?.showLogs(server: server) }
        }
        row.addButton("Stop", destructive: true) { [weak self] in self?.confirmStop(server) }
        row.setMore { menu in
            menu.addItem(ClosureMenuItem("Force Stop") { [weak self] in self?.confirmStop(server, force: true) })
            if let directory = server.directory {
                menu.addItem(ClosureMenuItem("Show Folder in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: directory) })
            }
            menu.addItem(ClosureMenuItem("Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(server.command, forType: .string)
            })
            if server.ports.count > 1 {
                menu.addItem(.separator())
                for port in server.ports {
                    menu.addItem(ClosureMenuItem("Open :\(port)") { NSWorkspace.shared.open(URL(string: "http://localhost:\(port)")!) })
                }
            }
        }
        return row
    }

    private func projectRow(_ project: LocalProject) -> NSView {
        let row = LocalRowView()
        row.dotColor = Theme.accent
        row.title = project.name
        row.trailingText = "compose"
        row.lines = [(project.directory.map(Format.path) ?? "Compose project", Theme.muted),
                     ("\(project.containers.count) container\(project.containers.count == 1 ? "" : "s")\(project.hasDatabase ? " · has a database" : "")", Theme.faint)]
        row.addButton("Stop") { [weak self] in self?.dockerAction(.stop, project: project.name, label: project.name) }
        row.addButton("Restart") { [weak self] in self?.dockerAction(.restart, project: project.name, label: project.name) }
        row.addButton("Logs") { [weak self] in self?.showLogs(project: project.name) }
        row.setMore { menu in
            menu.addItem(ClosureMenuItem("Down (stop and remove containers)…") { [weak self] in
                self?.confirm("Take down “\(project.name)”?", "Its containers stop and are removed. Volumes are kept.", button: "Down") {
                    self?.dockerAction(.down, project: project.name, label: project.name)
                }
            })
            menu.addItem(ClosureMenuItem("Kill") { [weak self] in self?.dockerAction(.kill, project: project.name, label: project.name) })
            if let directory = project.directory {
                menu.addItem(ClosureMenuItem("Show Folder in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: directory) })
            }
        }
        return row
    }

    private func containerRow(_ container: LocalContainer, nested: Bool) -> NSView {
        let row = LocalRowView()
        row.indent = nested ? 14 : 0
        row.dotColor = Theme.ok
        row.title = container.name
        row.trailingText = container.isDatabase ? "db" : nil
        row.lines = [("\(container.image) · \(container.status)", Theme.muted)]
        if !nested, !container.ports.isEmpty { row.lines.append((container.ports, Theme.faint)) }
        row.toolTip = container.ports.isEmpty ? container.image : container.ports
        if nested {
            row.setMore { menu in self.containerMenu(menu, container) }
        } else {
            row.addButton("Stop") { [weak self] in self?.dockerAction(.stop, container: container.id, label: container.name) }
            row.addButton("Restart") { [weak self] in self?.dockerAction(.restart, container: container.id, label: container.name) }
            row.addButton("Logs") { [weak self] in self?.showLogs(container: container) }
            row.setMore { menu in self.containerMenu(menu, container) }
        }
        return row
    }

    private func containerMenu(_ menu: NSMenu, _ container: LocalContainer) {
        menu.addItem(ClosureMenuItem("Stop") { [weak self] in self?.dockerAction(.stop, container: container.id, label: container.name) })
        menu.addItem(ClosureMenuItem("Restart") { [weak self] in self?.dockerAction(.restart, container: container.id, label: container.name) })
        menu.addItem(ClosureMenuItem("Kill") { [weak self] in self?.dockerAction(.kill, container: container.id, label: container.name) })
        menu.addItem(ClosureMenuItem("Logs") { [weak self] in self?.showLogs(container: container) })
    }

    /// "Started in Dork · Video project › server", "Started by Claude in …", "Started from VS Code"…
    private func originText(_ origin: LocalServer.Origin) -> String {
        switch origin {
        case .dork(let id):
            guard let tab = WorkspaceStore.shared.tab(id: id) else { return "Started in a closed Dork tab" }
            return "Started in \(tab.workspace?.displayName ?? "Dork") › \(tab.displayTitle)"
        case .claude(let id):
            guard let id, let tab = WorkspaceStore.shared.tab(id: id) else { return "Started by Claude" }
            return "Started by Claude in \(tab.workspace?.displayName ?? "Dork") › \(tab.displayTitle)"
        case .app(let name, _):
            return "Started from \(name)"
        case .background:
            return "Running in the background"
        }
    }

    private func tab(of origin: LocalServer.Origin) -> Tab? {
        switch origin {
        case .dork(let id): WorkspaceStore.shared.tab(id: id)
        case .claude(let id): id.flatMap(WorkspaceStore.shared.tab(id:))
        default: nil
        }
    }

    // MARK: Actions

    private func confirm(_ title: String, _ text: String, button: String, then action: @escaping () -> Void) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in if response == .alertFirstButtonReturn { action() } }
    }

    private func confirmStop(_ server: LocalServer, force: Bool = false) {
        var text = server.command
        if let directory = server.directory { text += "\nin \(Format.path(directory))" }
        text += "\n\n" + (server.connections > 0
            ? "\(server.connections) connection\(server.connections == 1 ? " is" : "s are") open to it right now."
            : "Nothing is connected to it right now.")
        if server.kind == .database { text += " It's a database: open connections will drop." }
        if force { text += "\n\nForce stop ends it at once, without letting it clean up." }
        confirm(force ? "Force stop \(server.name)?" : "Stop \(server.command)?", text, button: force ? "Force Stop" : "Stop") { [weak self] in
            LocalMonitor.shared.stop(server, force: force) { gone in
                guard !gone, !force else { return }
                self?.confirm("\(server.name) is still running", "It didn't stop within 2 seconds. Force stop it?", button: "Force Stop") {
                    LocalMonitor.shared.stop(server, force: true)
                }
            }
        }
    }

    private func dockerAction(_ action: LocalMonitor.DockerAction, container: String? = nil, project: String? = nil, label: String) {
        subtitle.stringValue = "\(action.rawValue.capitalized)… \(label)"
        LocalMonitor.shared.docker(action, container: container, project: project) { [weak self] error in
            guard let self, let error else { return }
            self.confirm("Docker couldn't \(action.rawValue) \(label)", error, button: "OK") {}
        }
    }

    private func showLogs(server: LocalServer? = nil, container: LocalContainer? = nil, project: String? = nil) {
        LocalMonitor.shared.logs(server: server, container: container?.id, project: project) { [weak self] title, text in
            guard let window = self?.view.window else { return }
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 620, height: 380))
            scroll.hasVerticalScroller = true
            scroll.borderType = .noBorder
            let textView = NSTextView(frame: scroll.contentView.bounds)
            textView.isEditable = false
            textView.font = Theme.mono(11)
            textView.textColor = Theme.text
            textView.backgroundColor = Theme.background
            textView.string = text
            textView.autoresizingMask = [.width]
            scroll.documentView = textView
            textView.scrollToEndOfDocument(nil)
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = "The last 300 lines."
            alert.accessoryView = scroll
            alert.addButton(withTitle: "Close")
            alert.beginSheetModal(for: window)
        }
    }

    // MARK: Bulk

    @objc private func showBulkMenu(_ sender: NSButton) {
        let snapshot = LocalMonitor.shared.snapshot
        let dev = snapshot.servers.filter { $0.kind == .server }
        let databases = snapshot.servers.filter { $0.kind == .database }
        let menu = NSMenu()
        func add(_ title: String, _ servers: [LocalServer], docker: Bool) {
            let dockerCount = docker ? snapshot.projects.count + snapshot.containers.count : 0
            let count = servers.count + dockerCount
            let item = ClosureMenuItem("\(title) (\(count))") { [weak self] in self?.confirmBulk(title, servers, docker: docker) }
            item.isEnabled = count > 0
            menu.addItem(item)
        }
        add("Stop Dev Servers", dev, docker: false)
        add("Stop Dev Servers and Databases", dev + databases, docker: false)
        add("Stop Docker", [], docker: true)
        add("Stop Everything", dev + databases, docker: true)
        menu.addItem(.separator())
        let note = NSMenuItem(title: "System services and apps are never included", action: nil, keyEquivalent: "")
        note.isEnabled = false
        menu.addItem(note)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    private func confirmBulk(_ title: String, _ servers: [LocalServer], docker: Bool) {
        let snapshot = LocalMonitor.shared.snapshot
        var names = servers.map { "• \($0.command)\($0.ports.first.map { " (:\($0))" } ?? "")" }
        if docker { names += snapshot.projects.map { "• \($0.name) (compose)" } + snapshot.containers.map { "• \($0.name) (docker)" } }
        let databases = servers.filter { $0.kind == .database }.count + (docker ? snapshot.projects.filter(\.hasDatabase).count + snapshot.containers.filter(\.isDatabase).count : 0)
        var text = names.prefix(14).joined(separator: "\n") + (names.count > 14 ? "\n• and \(names.count - 14) more" : "")
        if databases > 0 { text += "\n\nIncludes \(databases) database\(databases == 1 ? "" : "s"): open connections will drop." }
        confirm("\(title)?", text, button: "Stop") {
            for server in servers { LocalMonitor.shared.stop(server) }
            guard docker else { return }
            for project in snapshot.projects { LocalMonitor.shared.docker(.stop, project: project.name) { _ in } }
            for container in snapshot.containers { LocalMonitor.shared.docker(.stop, container: container.id) { _ in } }
        }
    }
}

/// A Local row: dot, title, ports as links, a right-hand note, up to two lines, and buttons.
@MainActor
final class LocalRowView: NSView {
    var dotColor: NSColor = Theme.idle { didSet { dot.color = dotColor } }
    var title = "" { didSet { titleLabel.stringValue = title } }
    var trailingText: String? { didSet { trailing.stringValue = trailingText ?? "" } }
    var indent: CGFloat = 0 { didSet { leading?.constant = 10 + indent } }
    /// Ports open in the browser when clicked (web servers); databases just show them.
    var portsOpen = true
    var ports: [Int] = [] {
        didSet {
            for view in portStack.arrangedSubviews { portStack.removeView(view) }
            for port in ports.prefix(4) {
                let link = ClosureButton(title: ":\(port)") { [weak self] in
                    guard self?.portsOpen == true else { return }
                    NSWorkspace.shared.open(URL(string: "http://localhost:\(port)")!)
                }
                link.isBordered = false
                link.attributedTitle = NSAttributedString(string: ":\(port)", attributes: [.font: Theme.mono(11), .foregroundColor: Theme.accent])
                link.toolTip = "Open http://localhost:\(port)"
                portStack.addArrangedSubview(link)
            }
        }
    }
    var lines: [(String, NSColor)] = [] {
        didSet {
            for view in lineStack.arrangedSubviews { lineStack.removeView(view) }
            for (index, (text, color)) in lines.enumerated() {
                let label = Theme.label(text, size: 11, color: color)
                // The first line is a place (cut paths in the middle); later lines are sentences.
                label.lineBreakMode = index == 0 ? .byTruncatingMiddle : .byTruncatingTail
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                lineStack.addArrangedSubview(label)
            }
        }
    }

    private let dot = StatusDot()
    private let titleLabel = Theme.label("", size: 12.5, weight: .semibold)
    private let trailing = Theme.label("", size: 11, color: Theme.faint, mono: true)
    private let portStack = NSStackView()
    private let lineStack = NSStackView()
    private let buttons = NSStackView()
    private var leading: NSLayoutConstraint?
    private var moreMenu: NSMenu?

    init() {
        super.init(frame: .zero)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
        portStack.spacing = 2
        lineStack.orientation = .vertical
        lineStack.alignment = .leading
        lineStack.spacing = 2
        buttons.spacing = 6
        for view in [dot, titleLabel, portStack, trailing, lineStack, buttons] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let leading = dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)
        self.leading = leading
        NSLayoutConstraint.activate([
            leading,
            dot.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
            titleLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            portStack.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            portStack.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            trailing.leadingAnchor.constraint(greaterThanOrEqualTo: portStack.trailingAnchor, constant: 6),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            trailing.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            lineStack.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            lineStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            lineStack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            buttons.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            buttons.topAnchor.constraint(equalTo: lineStack.bottomAnchor, constant: 6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func addButton(_ title: String, destructive: Bool = false, _ handler: @escaping () -> Void) {
        let button = ClosureButton(title: title, handler: handler)
        button.bezelStyle = .push
        button.controlSize = .small
        button.font = Theme.font(11)
        if destructive { button.contentTintColor = Theme.needsYou }
        buttons.addArrangedSubview(button)
    }

    /// A ⋯ button (and right-click) with more actions.
    func setMore(_ build: (NSMenu) -> Void) {
        let menu = NSMenu()
        build(menu)
        moreMenu = menu
        self.menu = menu
        let more = ClosureButton(title: "") { [weak self] in
            guard let self, let menu = self.moreMenu, let button = self.buttons.arrangedSubviews.last else { return }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
        }
        more.isBordered = false
        more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More actions")
        more.contentTintColor = Theme.muted
        more.toolTip = "More actions"
        buttons.addArrangedSubview(more)
    }
}
