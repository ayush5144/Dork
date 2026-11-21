import AppKit

/// Every Claude session on this Mac: memory, age, state. Close stale ones, resume closed ones.
@MainActor
final class AgentsPanelViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    enum Sort: Int { case memory, age, state }

    private enum Row {
        case session(AgentSession)
        case closed(ClosedSession)
        case header(String)
    }

    private let total = Theme.label("", size: 20, weight: .semibold)
    private let subtitle = Theme.label("", size: 11, color: Theme.faint)
    private let closeStaleButton = NSButton(title: "", target: nil, action: nil)
    private let sortControl = NSSegmentedControl(labels: ["Memory", "Age", "State"], trackingMode: .selectOne, target: nil, action: nil)
    private let table = NSTableView()
    private var rows: [Row] = []
    private var sort: Sort = .memory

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

        PanelStyle.style(table)
        table.usesAutomaticRowHeights = false
        table.dataSource = self
        table.delegate = self
        table.selectionHighlightStyle = .none

        let scroll = PanelStyle.scrollView(for: table)
        for view in [total, subtitle, closeStaleButton, sortControl, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            total.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            total.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            total.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -14),
            subtitle.topAnchor.constraint(equalTo: total.bottomAnchor, constant: 2),
            subtitle.leadingAnchor.constraint(equalTo: total.leadingAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -14),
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
        AgentMonitor.shared.refresh()
        reload()
    }

    @objc private func sortChanged() {
        sort = Sort(rawValue: sortControl.selectedSegment) ?? .memory
        reload()
    }

    @objc private func reload() {
        guard isViewLoaded else { return }
        let monitor = AgentMonitor.shared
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

    private func state(of session: AgentSession) -> AgentState {
        if let tabID = session.tabID, WorkspaceStore.shared.tab(id: tabID)?.needsAttention == true { return .needsYou }
        if session.isWorking { return .working }
        return AgentMonitor.shared.isStale(session) ? .stale : .idle
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { return 28 }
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
        case .session(let session):
            let cell = AgentRowView()
            let maxMemory = AgentMonitor.shared.sessions.map(\.memory).max() ?? 1
            cell.configureRunning(session, state: state(of: session), maxMemory: maxMemory, owner: self)
            return cell
        case .closed(let item):
            let cell = AgentRowView()
            cell.configureClosed(item, owner: self)
            return cell
        }
    }

    // MARK: Actions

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

    func configureRunning(_ session: AgentSession, state: AgentState, maxMemory: UInt64, owner: AgentsPanelViewController) {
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

/// A thin horizontal bar for relative memory.
final class MemoryBar: NSView {
    var fraction: CGFloat = 0 { didSet { needsDisplay = true } }
    var color: NSColor = .systemBlue { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 1, alpha: 0.07).setFill()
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
