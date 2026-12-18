import AppKit

/// A running Claude Code session, found in the process table.
struct AgentSession: Sendable, Identifiable {
    let pid: pid_t
    var id: pid_t { pid }
    let started: Date
    /// Memory of the Claude process plus its helpers (MCP servers, tools), in bytes.
    let memory: UInt64
    let directory: String
    /// The Dork tab it runs in, if any. Sessions in other apps have none.
    let tabID: UUID?
    /// The pane within that tab (DORK_PANE_ID); nil for sessions started before panes had IDs.
    let paneID: UUID?
    let sessionID: String?
    let configDirectory: String?
    let lastActivity: Date
    /// Printed to its terminal in the last few seconds.
    let isWorking: Bool

    var age: TimeInterval { Date().timeIntervalSince(started) }
    var idle: TimeInterval { Date().timeIntervalSince(lastActivity) }

    /// The transcript on disk, if it can be found.
    var transcriptURL: URL? {
        guard let sessionID else { return nil }
        return TranscriptStore.transcript(sessionID: sessionID, directory: directory, configDirectory: configDirectory)
    }
}

/// A session Dork closed. Its conversation is still on disk, so it can be resumed.
struct ClosedSession: Sendable, Identifiable {
    let id = UUID()
    let title: String
    let directory: String
    let sessionID: String?
    let configDirectory: String?
    let freedMemory: UInt64
}

/// Finds Claude Code sessions every few seconds and tracks memory, age and activity.
@MainActor
final class AgentMonitor: NSObject {
    static let shared = AgentMonitor()
    static let didUpdate = Notification.Name("DorkAgentMonitorDidUpdate")
    static let interval: TimeInterval = 5

    private(set) var sessions: [AgentSession] = []
    private(set) var closed: [ClosedSession] = []

    private let queue = DispatchQueue(label: "dork.agent-scan", qos: .utility)
    private let scanner = AgentScanner()
    private var timer: Timer?

    func start() {
        refresh()
        timer = Timer.scheduledTimer(timeInterval: Self.interval, target: self, selector: #selector(timerFired), userInfo: nil, repeats: true)
        timer?.tolerance = 1
    }

    @objc private func timerFired() { refresh() }

    /// Ports each Dork tab's programs are listening on (dev servers), sorted.
    private(set) var portsByTab: [UUID: [Int]] = [:]
    /// Git branch and changes for each workspace's current folder.
    private(set) var gitByDirectory: [String: GitInfo] = [:]
    /// The whole Mac's memory, updated with every scan.
    private(set) var systemMemory: SystemMemory.Snapshot?
    /// Memory per app; only computed while someone is looking at it (`wantsAppBreakdown`).
    private(set) var apps: [SystemMemory.AppUsage] = []
    var wantsAppBreakdown = false

    func refresh() {
        let scanner = self.scanner
        // The folders the workspace cards show: each workspace's active tab.
        let directories = Array(Set(WorkspaceStore.shared.workspaces.compactMap { $0.activeTab?.cwd }))
        let breakdown = wantsAppBreakdown
        queue.async {
            let result = scanner.scan(directories: directories, appBreakdown: breakdown)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let monitor = AgentMonitor.shared
                    monitor.sessions = result.sessions
                    monitor.portsByTab = result.portsByTab
                    monitor.gitByDirectory = result.git
                    monitor.systemMemory = result.system
                    if breakdown { monitor.apps = result.apps }
                    monitor.checkMemoryLimit()
                    NotificationCenter.default.post(name: AgentMonitor.didUpdate, object: nil)
                }
            }
        }
    }

    func session(forTab id: UUID) -> AgentSession? { sessions.first { $0.tabID == id } }

    // MARK: Memory guardrail

    /// True while all Claude sessions together are over the limit in Settings.
    private(set) var isOverMemoryLimit = false
    var memoryLimit: UInt64 { UInt64(Settings.memoryLimitGB) * 1_073_741_824 }

    /// Notifies once when usage crosses the limit; again only after it has dropped below 90% of it.
    fileprivate func checkMemoryLimit() {
        guard Settings.memoryGuardrailEnabled else { isOverMemoryLimit = false; return }
        let total = totalMemory
        if !isOverMemoryLimit, total > memoryLimit {
            isOverMemoryLimit = true
            let stale = staleSessions
            let body = stale.isEmpty
                ? "\(sessions.count) sessions are running. Open Agents to see which ones use the most."
                : "\(stale.count) stale session\(stale.count == 1 ? "" : "s") could free \(Format.memory(stale.reduce(0) { $0 + $1.memory })). Open Agents to close them."
            AttentionNotifier.notifyMemory(title: "Claude sessions are using \(Format.memory(total))", body: body)
        } else if isOverMemoryLimit, Double(total) < Double(memoryLimit) * 0.9 {
            isOverMemoryLimit = false
        }
    }

    var totalMemory: UInt64 { sessions.reduce(0) { $0 + $1.memory } }
    var staleSessions: [AgentSession] { sessions.filter(isStale) }

    func isStale(_ session: AgentSession) -> Bool {
        guard !session.isWorking else { return false }
        if let tabID = session.tabID, WorkspaceStore.shared.tab(id: tabID)?.needsAttention == true { return false }
        return session.idle > TimeInterval(Settings.staleAfterHours) * 3600
    }

    /// Ends the Claude process. The conversation stays on disk and can be resumed.
    func close(_ session: AgentSession) {
        closed.insert(ClosedSession(
            title: title(for: session),
            directory: session.directory,
            sessionID: session.sessionID,
            configDirectory: session.configDirectory,
            freedMemory: session.memory
        ), at: 0)
        closed = Array(closed.prefix(20))
        kill(session.pid, SIGTERM)
        sessions.removeAll { $0.pid == session.pid }
        NotificationCenter.default.post(name: Self.didUpdate, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func forgetClosed(_ item: ClosedSession) {
        closed.removeAll { $0.id == item.id }
        NotificationCenter.default.post(name: Self.didUpdate, object: nil)
    }

    /// Where a session lives, in words: its Dork tab, or the folder for sessions in other apps.
    func title(for session: AgentSession) -> String {
        if let tabID = session.tabID, let tab = WorkspaceStore.shared.tab(id: tabID) { return tab.displayTitle }
        return (session.directory as NSString).lastPathComponent
    }

    func location(for session: AgentSession) -> String {
        if let tabID = session.tabID, let tab = WorkspaceStore.shared.tab(id: tabID) { return tab.workspace?.displayName ?? "Dork" }
        return "Other app"
    }

    /// The shell command that resumes a session's conversation.
    static func resumeCommand(sessionID: String?, configDirectory: String?) -> String {
        var command = sessionID.map { "claude --resume \($0)" } ?? "claude --resume"
        if let configDirectory { command = "CLAUDE_CONFIG_DIR=\(shellQuote(configDirectory)) " + command }
        return command + "\n"
    }

    static func shellQuote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

/// Does the scanning work on a background queue. Only ever used from that one serial queue.
final class AgentScanner: @unchecked Sendable {
    private struct Key: Hashable { let pid: pid_t; let start: Int }
    private struct Known {
        let isClaude: Bool
        let environment: [String: String]
    }

    private var known: [Key: Known] = [:]
    private var sessionIDs: [Key: String] = [:]
    /// Which Dork tab a process belongs to (from DORK_TAB_ID), cached per process.
    private var tabOf: [Key: UUID?] = [:]

    struct Result: Sendable {
        let sessions: [AgentSession]
        let portsByTab: [UUID: [Int]]
        let git: [String: GitInfo]
        let system: SystemMemory.Snapshot
        let apps: [SystemMemory.AppUsage]
    }

    func scan(directories: [String], appBreakdown: Bool) -> Result {
        let records = ProcessScanner.userProcesses()
        var children: [pid_t: [ProcessScanner.Record]] = [:]
        for record in records { children[record.ppid, default: []].append(record) }

        let live = Set(records.map { Key(pid: $0.pid, start: $0.startTime) })
        known = known.filter { live.contains($0.key) }
        sessionIDs = sessionIDs.filter { live.contains($0.key) }
        tabOf = tabOf.filter { live.contains($0.key) }

        var git: [String: GitInfo] = [:]
        for directory in directories { git[directory] = GitInfo.read(for: directory) }

        return Result(sessions: sessions(records: records, children: children),
                      portsByTab: ports(records: records),
                      git: git,
                      system: SystemMemory.snapshot(),
                      apps: appBreakdown ? SystemMemory.apps(from: records) : [])
    }

    /// Listening ports of processes running in Dork tabs, grouped by tab. Dork's direct children are
    /// root-owned `login` processes that this scan can't see, so a process's tab comes from its own
    /// DORK_TAB_ID (read once per process). Only processes attached to a terminal are checked.
    private func ports(records: [ProcessScanner.Record]) -> [UUID: [Int]] {
        var result: [UUID: Set<Int>] = [:]
        for record in records where record.tty != -1 {
            let key = Key(pid: record.pid, start: record.startTime)
            let tab: UUID?
            if let cached = tabOf[key] {
                tab = cached
            } else {
                tab = ProcessScanner.arguments(of: record.pid)?.environment["DORK_TAB_ID"].flatMap(UUID.init(uuidString:))
                tabOf[key] = tab
            }
            guard let tab else { continue }
            let ports = ProcessScanner.listeningPorts(of: record.pid)
            if !ports.isEmpty { result[tab, default: []].formUnion(ports) }
        }
        return result.mapValues { $0.sorted() }
    }

    private func sessions(records: [ProcessScanner.Record], children: [pid_t: [ProcessScanner.Record]]) -> [AgentSession] {
        // Interactive Claude sessions: Claude processes attached to a terminal.
        var claude: [ProcessScanner.Record] = []
        var claudePIDs = Set<pid_t>()
        for record in records where record.tty != -1 {
            if info(for: record).isClaude {
                claude.append(record)
                claudePIDs.insert(record.pid)
            }
        }

        let now = Date()
        return claude.compactMap { record in
            // A Claude started by another Claude is part of that session.
            guard !claudePIDs.contains(record.ppid) else { return nil }
            let key = Key(pid: record.pid, start: record.startTime)
            let environment = info(for: record).environment

            var memory: UInt64 = 0
            var helpers: [ProcessScanner.Record] = []
            var stack = [record]
            while let current = stack.popLast() {
                memory += ProcessScanner.usage(of: current.pid)?.footprint ?? 0
                for child in children[current.pid] ?? [] where !claudePIDs.contains(child.pid) {
                    helpers.append(child)
                    stack.append(child)
                }
            }

            if sessionIDs[key] == nil {
                // Claude exports its session ID to the tools and servers it starts.
                for helper in helpers {
                    if let id = ProcessScanner.arguments(of: helper.pid)?.environment["CLAUDE_CODE_SESSION_ID"] {
                        sessionIDs[key] = id
                        break
                    }
                }
            }

            let started = Date(timeIntervalSince1970: TimeInterval(record.startTime))
            let activity = ProcessScanner.terminalActivity(record.tty)
            let lastActivity = [started, activity?.input, activity?.output].compactMap { $0 }.max() ?? started
            let isWorking = activity.map { now.timeIntervalSince($0.output) < 4 } ?? false

            return AgentSession(
                pid: record.pid,
                started: started,
                memory: memory,
                directory: ProcessScanner.currentDirectory(of: record.pid) ?? environment["PWD"] ?? NSHomeDirectory(),
                tabID: environment["DORK_TAB_ID"].flatMap(UUID.init(uuidString:)),
                paneID: environment["DORK_PANE_ID"].flatMap(UUID.init(uuidString:)),
                sessionID: sessionIDs[key],
                configDirectory: environment["CLAUDE_CONFIG_DIR"],
                lastActivity: lastActivity,
                isWorking: isWorking
            )
        }
    }

    private func info(for record: ProcessScanner.Record) -> Known {
        let key = Key(pid: record.pid, start: record.startTime)
        if let cached = known[key] { return cached }
        let args = ProcessScanner.arguments(of: record.pid)
        let first = args?.arguments.first.map { ($0 as NSString).lastPathComponent } ?? ""
        let isClaude = first == "claude" || (args?.executablePath.contains("/claude/versions/") ?? false)
        let result = Known(isClaude: isClaude, environment: isClaude ? (args?.environment ?? [:]) : [:])
        known[key] = result
        return result
    }
}
