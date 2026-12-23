import AppKit

/// Every Claude session on this Mac: memory, age, state. Close stale ones, resume closed ones.
@MainActor
final class AgentsPanelViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    enum Sort: Int { case memory, age, state }

    /// Claude sessions, or every app on the Mac by memory.
    enum Mode: Int { case claude, apps }

    private enum Row {
        case app(SystemMemory.AppUsage)
        case session(AgentSession)
        case closed(ClosedSession)
        case header(String)
    }

    private let total = Theme.label("", size: 20, weight: .semibold)
    private let subtitle = Theme.label("", size: 11, color: Theme.faint)
    private let closeStaleButton = NSButton(title: "", target: nil, action: nil)
    private let sortControl = ThemedSegmentedControl(labels: ["Memory", "Age", "State"], trackingMode: .selectOne, target: nil, action: nil)
    private let table = NSTableView()
    private var rows: [Row] = []
    private var sort: Sort = .memory
    private(set) var mode: Mode = .claude
    private let modeControl = ThemedSegmentedControl(labels: ["Claude sessions", "All apps"], trackingMode: .selectOne, target: nil, action: nil)
    private let note = Theme.label("", size: 10.5, color: Theme.faint)
    private var buttonsHeight: NSLayoutConstraint?
    /// Sessions whose processes are shown (by Claude's pid).
    private var expanded: Set<pid_t> = []
    static let processRowHeight: CGFloat = 24

    override func loadView() {
        let root = NSView()
        closeStaleButton.bezelStyle = .push
        closeStaleButton.controlSize = .small
        closeStaleButton.target = self
        closeStaleButton.action = #selector(closeStale)
        sortControl.controlSize = .small
        sortControl.selectedSegment = 0
        sortControl.target = self
        sortControl.action = #selector(sortChanged)

        modeControl.controlSize = .small
        modeControl.segmentDistribution = .fillEqually
        modeControl.selectedSegment = 0
        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        note.maximumNumberOfLines = 2
        note.lineBreakMode = .byWordWrapping
        note.isHidden = true

        PanelStyle.style(table)
        table.usesAutomaticRowHeights = false
        table.dataSource = self
        table.delegate = self
        table.selectionHighlightStyle = .none

        let scroll = PanelStyle.scrollView(for: table)
        for view in [modeControl, total, subtitle, note, closeStaleButton, sortControl, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            modeControl.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            modeControl.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            modeControl.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            total.topAnchor.constraint(equalTo: modeControl.bottomAnchor, constant: 12),
            total.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            total.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -14),
            subtitle.topAnchor.constraint(equalTo: total.bottomAnchor, constant: 2),
            subtitle.leadingAnchor.constraint(equalTo: total.leadingAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -14),
            note.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 4),
            note.leadingAnchor.constraint(equalTo: total.leadingAnchor),
            note.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            closeStaleButton.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 10),
            closeStaleButton.leadingAnchor.constraint(equalTo: total.leadingAnchor),
            sortControl.centerYAnchor.constraint(equalTo: closeStaleButton.centerYAnchor),
            sortControl.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            closeStaleButton.trailingAnchor.constraint(lessThanOrEqualTo: sortControl.leadingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: closeStaleButton.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reload), name: AgentMonitor.didUpdate, object: nil)
        center.addObserver(self, selector: #selector(reload), name: WorkspaceStore.didChange, object: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        AgentMonitor.shared.wantsAppBreakdown = mode == .apps
        AgentMonitor.shared.refresh()
        reload()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        // The per-app scan only runs while this list is on screen.
        AgentMonitor.shared.wantsAppBreakdown = false
    }

    func setMode(_ newMode: Mode) {
        mode = newMode
        modeControl.selectedSegment = newMode.rawValue
        AgentMonitor.shared.wantsAppBreakdown = newMode == .apps && view.window != nil
        if newMode == .apps { AgentMonitor.shared.refresh() }
        reload()
    }

    @objc private func modeChanged() { setMode(Mode(rawValue: modeControl.selectedSegment) ?? .claude) }

    @objc private func sortChanged() {
        sort = Sort(rawValue: sortControl.selectedSegment) ?? .memory
        reload()
    }

    @objc private func reload() {
        guard isViewLoaded else { return }
        let monitor = AgentMonitor.shared
        let showingApps = mode == .apps
        closeStaleButton.isHidden = showingApps
        sortControl.isHidden = showingApps
        note.isHidden = !showingApps
        if showingApps {
            reloadApps()
            return
        }
        let sessions = monitor.sessions.sorted { lhs, rhs in
            switch sort {
            case .memory: lhs.memory > rhs.memory
            case .age: lhs.age > rhs.age
            case .state: state(of: lhs).priority < state(of: rhs).priority
            }
        }
        let stale = monitor.staleSessions
        total.stringValue = Format.memory(monitor.totalMemory)
        subtitle.stringValue = sessions.isEmpty
            ? "No Claude sessions running"
            : monitor.isOverMemoryLimit
                ? "Over your \(Settings.memoryLimitGB) GB limit · \(sessions.count) session\(sessions.count == 1 ? "" : "s")"
                : "across \(sessions.count) Claude session\(sessions.count == 1 ? "" : "s") · stale after \(Settings.staleAfterHours)h idle"
        subtitle.textColor = monitor.isOverMemoryLimit ? Theme.needsYou : Theme.faint
        total.textColor = monitor.isOverMemoryLimit ? Theme.needsYou : Theme.text
        closeStaleButton.title = stale.isEmpty ? "No stale sessions" : "Close \(stale.count) stale · frees \(Format.memory(stale.reduce(0) { $0 + $1.memory }))"
        closeStaleButton.isEnabled = !stale.isEmpty

        rows = sessions.map { .session($0) }
        if !monitor.closed.isEmpty {
            rows.append(.header("Closed · conversations saved"))
            rows += monitor.closed.map { .closed($0) }
        }
        table.reloadData()
    }

    /// Every app on the Mac by memory, helpers grouped under their app.
    private func reloadApps() {
        let monitor = AgentMonitor.shared
        if let system = monitor.systemMemory {
            total.stringValue = "\(Format.memory(system.used)) of \(Format.memory(system.total))"
            let pressure = system.pressure == .normal ? "normal" : (system.pressure == .warning ? "high" : "critical")
            subtitle.stringValue = "used on this Mac · swap \(Format.memory(system.swapUsed)) · pressure \(pressure)"
            total.textColor = system.pressure == .normal ? Theme.text : (system.pressure == .warning ? Theme.working : Theme.needsYou)
        }
        subtitle.textColor = Theme.faint
        note.stringValue = "Includes compressed and swapped memory. System processes aren't listed."
        rows = monitor.apps.isEmpty ? [.header("Measuring…")] : monitor.apps.prefix(60).map { .app($0) }
        table.reloadData()
    }

    private func state(of session: AgentSession) -> AgentState {
        if let tabID = session.tabID, WorkspaceStore.shared.tab(id: tabID)?.needsAttention == true { return .needsYou }
        if session.isWorking { return .working }
        return AgentMonitor.shared.isStale(session) ? .stale : .idle
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { return 28 }
        if case .app = rows[row] { return 46 }
        if case .session(let session) = rows[row], expanded.contains(session.pid) {
            return 84 + CGFloat(max(session.processes.count, 1)) * Self.processRowHeight + 8
        }
        return 84
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let text):
            let label = Theme.label(text.uppercased(), size: 10.5, weight: .semibold, color: Theme.faint)
            let cell = NSView()
            cell.addSubview(label)
            label.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                label.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -4),
            ])
            return cell
        case .app(let usage):
            let cell = AppMemoryRowView()
            cell.configure(usage, maxMemory: AgentMonitor.shared.apps.first?.memory ?? 1)
            if usage.canQuit {
                cell.menu = appMenu(for: usage)
                cell.onMenuButton = { [weak cell] button in
                    cell?.menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
                }
            }
            return cell
        case .session(let session):
            let cell = AgentRowView()
            let maxMemory = AgentMonitor.shared.sessions.map(\.memory).max() ?? 1
            cell.configureRunning(session, state: state(of: session), maxMemory: maxMemory, expanded: expanded.contains(session.pid), owner: self)
            return cell
        case .closed(let item):
            let cell = AgentRowView()
            cell.configureClosed(item, owner: self)
            return cell
        }
    }

    // MARK: Actions

    /// Quit, Force Quit… and Show in Finder for a regular app in All apps.
    private func appMenu(for usage: SystemMemory.AppUsage) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("Quit \(usage.name)") { [weak self] in
            SystemMemory.quit(usage)
            self?.refreshSoon()
        })
        menu.addItem(ClosureMenuItem("Force Quit \(usage.name)…") { [weak self] in self?.confirmForceQuit(usage) })
        menu.addItem(.separator())
        if let path = usage.appPath {
            menu.addItem(ClosureMenuItem("Show in Finder") { NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "") })
        }
        return menu
    }

    private func confirmForceQuit(_ usage: SystemMemory.AppUsage) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Force quit \(usage.name)?"
        alert.informativeText = "It ends at once (\(usage.processes) process\(usage.processes == 1 ? "" : "es"), \(Format.memory(usage.memory))). Unsaved changes in it are lost."
        alert.addButton(withTitle: "Force Quit")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            SystemMemory.forceQuit(usage)
            self?.refreshSoon()
        }
    }

    /// Re-measure shortly after quitting something, so the list updates.
    private func refreshSoon() {
        for delay in [1.0, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { AgentMonitor.shared.refresh() } }
        }
    }

    func toggleProcesses(_ session: AgentSession) {
        if expanded.contains(session.pid) { expanded.remove(session.pid) } else { expanded.insert(session.pid) }
        reload()
    }

    /// Stop asks first: stopping an MCP server or a dev server can break what Claude is doing.
    func confirmStop(_ process: SessionProcess, in session: AgentSession) {
        guard let window = view.window else { return }
        let below = session.processes.drop { $0 != process }.dropFirst().prefix { $0.depth > process.depth }.count
        let alert = NSAlert()
        alert.messageText = "Stop “\(process.name)”?"
        var text = process.command
        if !process.ports.isEmpty { text += "\n\nListening on " + process.ports.map { ":\($0)" }.joined(separator: ", ") + "." }
        if below > 0 { text += "\n\nIt started \(below) more process\(below == 1 ? "" : "es"), which stop too." }
        alert.informativeText = text + "\n\nClaude keeps running; if it needs this again it may restart it."
        alert.addButton(withTitle: "Stop")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { AgentMonitor.shared.stop(process, in: session) }
        }
    }

    func goTo(_ session: AgentSession) {
        guard let tabID = session.tabID, let tab = WorkspaceStore.shared.tab(id: tabID) else { return }
        WorkspaceStore.shared.select(tab)
    }

    func confirmClose(_ sessions: [AgentSession]) {
        guard !sessions.isEmpty, let window = view.window else { return }
        let freed = sessions.reduce(0) { $0 + $1.memory }
        let alert = NSAlert()
        alert.messageText = sessions.count == 1
            ? "Close “\(AgentMonitor.shared.title(for: sessions[0]))”?"
            : "Close \(sessions.count) stale Claude sessions?"
        alert.informativeText = "This ends the Claude process\(sessions.count == 1 ? "" : "es") and frees about \(Format.memory(freed)). Conversations stay saved and can be resumed."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            for session in sessions { AgentMonitor.shared.close(session) }
        }
    }

    @objc private func closeStale() { confirmClose(AgentMonitor.shared.staleSessions) }

    func resume(_ item: ClosedSession) {
        let command = AgentMonitor.resumeCommand(sessionID: item.sessionID, configDirectory: item.configDirectory)
        let workspace = WorkspaceStore.shared.workspaces.first { item.directory.hasPrefix($0.folder) } ?? WorkspaceStore.shared.activeWorkspace
        WorkspaceStore.shared.addTab(to: workspace, cwd: item.directory, initialInput: command)
        AgentMonitor.shared.forgetClosed(item)
    }
}

/// One session: dot, name, memory · location, pid, age, state · memory bar · buttons.
@MainActor
final class AgentRowView: NSView {
    private let dot = StatusDot()
    private let name = Theme.label("", size: 13, weight: .semibold)
    private let memory = Theme.label("", size: 12, mono: true)
    private let detail = Theme.label("", size: 11, color: Theme.muted)
    private let bar = MemoryBar()
    private let buttons = NSStackView()

    init() {
        super.init(frame: .zero)
        memory.setContentCompressionResistancePriority(.required, for: .horizontal)
        buttons.orientation = .horizontal
        buttons.spacing = 6
        for view in [dot, name, memory, detail, bar, buttons] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            dot.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            name.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            name.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            memory.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 8),
            memory.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            memory.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            detail.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            detail.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 3),
            bar.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            bar.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 6),
            bar.heightAnchor.constraint(equalToConstant: 4),
            buttons.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            buttons.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 7),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configureRunning(_ session: AgentSession, state: AgentState, maxMemory: UInt64, expanded: Bool, owner: AgentsPanelViewController) {
        let monitor = AgentMonitor.shared
        dot.color = Theme.color(for: state)
        name.stringValue = monitor.title(for: session)
        memory.stringValue = Format.memory(session.memory)
        var parts = [monitor.location(for: session), "pid \(session.pid)", "alive \(Format.duration(session.age))"]
        switch state {
        case .stale: parts.append("idle \(Format.duration(session.idle)) · stale")
        case .idle: parts.append(session.idle < 60 ? "idle" : "idle \(Format.duration(session.idle))")
        default: parts.append(state.label)
        }
        detail.stringValue = parts.joined(separator: " · ")
        detail.textColor = state == .stale ? Theme.working : (state == .needsYou ? Theme.needsYou : Theme.muted)
        toolTip = Format.path(session.directory)
        bar.fraction = CGFloat(Double(session.memory) / Double(max(maxMemory, 1)))
        bar.color = state == .stale ? Theme.working : Theme.accent

        if session.tabID != nil, WorkspaceStore.shared.tab(id: session.tabID!) != nil {
            buttons.addArrangedSubview(action("Go to Tab") { [weak owner] in owner?.goTo(session) })
        }
        buttons.addArrangedSubview(action("Close…", destructive: true) { [weak owner] in owner?.confirmClose([session]) })

        // What the session started: a toggle with a short summary, and the list when open.
        let count = session.processes.count
        let ports = session.processes.flatMap(\.ports)
        var summary = count == 0 ? "No processes" : "\(count) process\(count == 1 ? "" : "es")"
        if !ports.isEmpty { summary += " · " + ports.prefix(3).map { ":\($0)" }.joined(separator: " ") + (ports.count > 3 ? "…" : "") }
        let toggle = ClosureButton(title: summary) { [weak owner] in owner?.toggleProcesses(session) }
        toggle.isBordered = false
        toggle.font = Theme.font(11)
        toggle.contentTintColor = Theme.muted
        toggle.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: expanded ? "Hide processes" : "Show processes")
        toggle.imagePosition = .imageLeading
        toggle.imageScaling = .scaleProportionallyDown
        toggle.toolTip = expanded ? "Hide processes" : "Show the processes this session started"
        toggle.setAccessibilityLabel(summary)
        buttons.addArrangedSubview(toggle)

        guard expanded else { return }
        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 0
        list.translatesAutoresizingMaskIntoConstraints = false
        addSubview(list)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            list.topAnchor.constraint(equalTo: topAnchor, constant: 84),
        ])
        if session.processes.isEmpty {
            list.addArrangedSubview(Theme.label("Claude hasn't started any processes.", size: 11, color: Theme.faint))
        }
        for process in session.processes {
            let row = SessionProcessRowView(process: process, onStop: { [weak owner] in owner?.confirmStop(process, in: session) })
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
    }

    func configureClosed(_ item: ClosedSession, owner: AgentsPanelViewController) {
        dot.hollow = true
        name.stringValue = item.title
        name.textColor = Theme.muted
        memory.stringValue = "—"
        memory.textColor = Theme.faint
        detail.stringValue = "\(Format.path(item.directory)) · freed \(Format.memory(item.freedMemory))"
        bar.isHidden = true
        buttons.addArrangedSubview(action("Resume") { [weak owner] in owner?.resume(item) })
        buttons.addArrangedSubview(action("Dismiss") { AgentMonitor.shared.forgetClosed(item) })
    }

    private func action(_ title: String, destructive: Bool = false, _ handler: @escaping () -> Void) -> NSButton {
        let button = ClosureButton(title: title, handler: handler)
        button.bezelStyle = .push
        button.controlSize = .small
        button.font = Theme.font(11)
        if destructive { button.contentTintColor = Theme.needsYou }
        return button
    }
}

/// One process under a session: name (indented by depth), ports as links, memory, Stop.
@MainActor
final class SessionProcessRowView: NSView {
    init(process: SessionProcess, onStop: @escaping () -> Void) {
        super.init(frame: .zero)
        toolTip = "pid \(process.pid) · \(process.command)"
        let name = Theme.label(process.name, size: 11.5)
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let memory = Theme.label(Format.memory(process.memory), size: 11, color: Theme.muted, mono: true)
        memory.setContentCompressionResistancePriority(.required, for: .horizontal)
        let stop = ClosureButton(title: "", handler: onStop)
        stop.isBordered = false
        stop.image = NSImage(systemSymbolName: "stop.circle", accessibilityDescription: "Stop \(process.name)")
        stop.contentTintColor = Theme.needsYou
        stop.toolTip = "Stop \(process.name)"
        let ports = NSStackView()
        ports.spacing = 4
        for port in process.ports {
            let link = ClosureButton(title: ":\(port)") {
                if let url = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(url) }
            }
            link.isBordered = false
            link.font = Theme.mono(11)
            link.contentTintColor = Theme.accent
            link.toolTip = "Open http://localhost:\(port)"
            ports.addArrangedSubview(link)
        }
        for view in [name, ports, memory, stop] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: AgentsPanelViewController.processRowHeight),
            name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(min(process.depth - 1, 4)) * 12),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            ports.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 6),
            ports.centerYAnchor.constraint(equalTo: centerYAnchor),
            memory.leadingAnchor.constraint(greaterThanOrEqualTo: ports.trailingAnchor, constant: 6),
            memory.trailingAnchor.constraint(equalTo: stop.leadingAnchor, constant: -6),
            memory.centerYAnchor.constraint(equalTo: centerYAnchor),
            stop.trailingAnchor.constraint(equalTo: trailingAnchor),
            stop.centerYAnchor.constraint(equalTo: centerYAnchor),
            stop.widthAnchor.constraint(equalToConstant: 18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

/// One app: icon, name, memory, process count, relative bar.
@MainActor
final class AppMemoryRowView: NSView {
    private let icon = NSImageView()
    private let name = Theme.label("", size: 12.5, weight: .medium)
    private let memory = Theme.label("", size: 12, mono: true)
    private let detail = Theme.label("", size: 10.5, color: Theme.faint)
    private let bar = MemoryBar()
    /// "⋯" for apps that can be quit; shows the row's menu (also on right-click).
    var onMenuButton: ((NSButton) -> Void)? { didSet { more.isHidden = onMenuButton == nil } }
    private lazy var more: NSButton = {
        let button = Theme.iconButton("ellipsis.circle", tooltip: "Quit, Force Quit…", action: #selector(moreClicked), target: self)
        button.isHidden = true
        return button
    }()

    @objc private func moreClicked() { onMenuButton?(more) }

    init() {
        super.init(frame: .zero)
        memory.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [icon, name, memory, detail, bar, more] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            name.centerYAnchor.constraint(equalTo: icon.centerYAnchor, constant: -1),
            memory.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 8),
            memory.trailingAnchor.constraint(equalTo: more.leadingAnchor, constant: -4),
            memory.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            more.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            more.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            more.widthAnchor.constraint(equalToConstant: 20),
            detail.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            detail.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 1),
            bar.leadingAnchor.constraint(equalTo: detail.trailingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            bar.centerYAnchor.constraint(equalTo: detail.centerYAnchor),
            bar.heightAnchor.constraint(equalToConstant: 3),
        ])
        detail.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ usage: SystemMemory.AppUsage, maxMemory: UInt64) {
        name.stringValue = usage.name
        memory.stringValue = Format.memory(usage.memory)
        detail.stringValue = usage.processes == 1 ? "1 process" : "\(usage.processes) processes"
        if let path = usage.appPath {
            icon.image = NSWorkspace.shared.icon(forFile: path)
        } else {
            icon.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)
            icon.contentTintColor = Theme.muted
        }
        bar.fraction = CGFloat(Double(usage.memory) / Double(max(maxMemory, 1)))
        bar.color = Theme.accent
        toolTip = usage.appPath ?? usage.name
    }
}

/// A thin horizontal bar for relative memory.
final class MemoryBar: NSView {
    var fraction: CGFloat = 0 { didSet { needsDisplay = true } }
    var color: NSColor = Theme.accent { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        Theme.track.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2).fill()
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: bounds.width * min(1, max(0, fraction)), height: bounds.height), xRadius: 2, yRadius: 2).fill()
    }
}

/// A button that runs a closure; avoids one selector per row.
final class ClosureButton: NSButton {
    private var handler: (() -> Void)?

    convenience init(title: String, handler: @escaping () -> Void) {
        self.init(frame: .zero)
        self.title = title
        self.handler = handler
        target = self
        action = #selector(run)
    }

    @objc private func run() { handler?() }
}

/// A menu item that runs a closure.
@MainActor
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
    #if DEBUG
    func testRun() { handler() }
    #endif
}
