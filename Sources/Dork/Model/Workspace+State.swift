import Foundation

extension Tab {
    var agentSession: AgentSession? { AgentMonitor.shared.session(forTab: id) }

    var agentState: AgentState {
        if needsAttention { return .needsYou }
        // Exact state from Claude's hooks when available; otherwise inferred from the process and terminal.
        if let hook = claudeHook {
            switch hook.phase {
            case .needsYou: return .needsYou
            case .working: return .working
            case .idle:
                if let session = agentSession, AgentMonitor.shared.isStale(session) { return .stale }
                return .idle
            }
        }
        guard let session = agentSession else { return .shell }
        if session.isWorking { return .working }
        return AgentMonitor.shared.isStale(session) ? .stale : .idle
    }

    /// What Claude is doing right now, from its hooks ("Reading Workspace.swift").
    var claudeActivity: String? { claudeHook?.activity }
}

extension Workspace {
    /// The activity of the tab in the most urgent state, for the workspace card.
    var claudeActivity: String? {
        tabs.min { $0.agentState.priority < $1.agentState.priority }?.claudeActivity
    }

    /// The most urgent state among its tabs.
    var agentState: AgentState {
        tabs.map(\.agentState).min { $0.priority < $1.priority } ?? .shell
    }

    var agentMemory: UInt64 { tabs.compactMap(\.agentSession).reduce(0) { $0 + $1.memory } }
    /// Everything running in its tabs (shells, servers, Claude), or at least Claude's memory.
    var memoryInUse: UInt64 {
        max(tabs.reduce(0) { $0 + (AgentMonitor.shared.memoryByTab[$1.id] ?? 0) }, agentMemory)
    }
    var staleCount: Int { tabs.filter { $0.agentState == .stale }.count }
}
