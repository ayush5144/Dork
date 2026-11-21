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

    func refresh() {
        let scanner = self.scanner
        queue.async {
            let found = scanner.scan()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    AgentMonitor.shared.sessions = found
                    AgentMonitor.shared.checkMemoryLimit()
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
        if let tabID = session.tabID, let tab = WorkspaceStore.shared.tab(id: tabID) { return tab.workspace?.name ?? "Dork" }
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

    func scan() -> [AgentSession] {
        let records = ProcessScanner.userProcesses()
        var children: [pid_t: [ProcessScanner.Record]] = [:]
        for record in records { children[record.ppid, default: []].append(record) }

        let live = Set(records.map { Key(pid: $0.pid, start: $0.startTime) })
        known = known.filter { live.contains($0.key) }
        sessionIDs = sessionIDs.filter { live.contains($0.key) }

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
