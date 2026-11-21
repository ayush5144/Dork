import Foundation

extension Tab {
    var agentSession: AgentSession? { AgentMonitor.shared.session(forTab: id) }

    var agentState: AgentState {
        if needsAttention { return .needsYou }
        guard let session = agentSession else { return .shell }
        if session.isWorking { return .working }
        return AgentMonitor.shared.isStale(session) ? .stale : .idle
    }
}

extension Workspace {
    /// The most urgent state among its tabs.
    var agentState: AgentState {
        tabs.map(\.agentState).min { $0.priority < $1.priority } ?? .shell
    }

    var agentMemory: UInt64 { tabs.compactMap(\.agentSession).reduce(0) { $0 + $1.memory } }
    var staleCount: Int { tabs.filter { $0.agentState == .stale }.count }
}
