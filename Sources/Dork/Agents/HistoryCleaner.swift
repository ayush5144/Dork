import Foundation

/// Clears Claude conversations from History: by time range (the Clear menu in History) or
/// automatically after a set age (Settings → Claude).
///
/// Cleared conversations move to the Trash, never deleted outright, so they can be put back.
/// A conversation that is running right now (in Dork or another app) is always kept.
enum HistoryCleaner {
    struct Conversation: Sendable {
        let url: URL
        let modified: Date
        /// Its project folder under `<claude config>/projects/`.
        let projectFolder: String
    }

    /// Every conversation across all Claude accounts on this Mac.
    static func allConversations() -> [Conversation] {
        let fm = FileManager.default
        var result: [Conversation] = []
        for config in TranscriptStore.configDirectories() {
            let projects = config.appendingPathComponent("projects")
            for folder in (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
                let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                for url in items where url.pathExtension == "jsonl" {
                    let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                    result.append(Conversation(url: url, modified: modified, projectFolder: folder.lastPathComponent))
                }
            }
        }
        return result
    }

    /// Conversations last active in `range`, optionally only those started in `directory`,
    /// leaving out `running` session IDs.
    static func matching(_ all: [Conversation], in range: ClosedRange<Date>, directory: String?, running: Set<String>) -> [Conversation] {
        let folder = directory.map(TranscriptStore.projectFolderName(for:))
        return all.filter { conversation in
            range.contains(conversation.modified)
                && (folder == nil || conversation.projectFolder == folder)
                && !running.contains(conversation.url.deletingPathExtension().lastPathComponent)
        }
    }

    /// Moves the conversations (and each one's side folder of subagent logs, if any) to the Trash.
    /// Returns how many moved.
    @discardableResult
    static func moveToTrash(_ conversations: [Conversation]) -> Int {
        let fm = FileManager.default
        var moved = 0
        for conversation in conversations {
            guard (try? fm.trashItem(at: conversation.url, resultingItemURL: nil)) != nil else { continue }
            moved += 1
            let sideFolder = conversation.url.deletingPathExtension()
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: sideFolder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                try? fm.trashItem(at: sideFolder, resultingItemURL: nil)
            }
        }
        return moved
    }

    // MARK: Automatic clearing

    @MainActor private static var timer: Timer?

    /// Runs the automatic clear a minute after launch (once running sessions are known), then every 6 hours.
    @MainActor
    static func startAutomatic() {
        timer?.invalidate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { runAutomatic() }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            MainActor.assumeIsolated { runAutomatic() }
        }
    }

    @MainActor
    static func runAutomatic() {
        let days = Settings.historyAutoClearDays
        guard days > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let running = runningSessionIDs()
        DispatchQueue.global(qos: .utility).async {
            let old = matching(allConversations(), in: Date.distantPast...cutoff, directory: nil, running: running)
            let moved = moveToTrash(old)
            if moved > 0 { NSLog("Dork: moved \(moved) Claude conversations older than \(days) days to the Trash") }
        }
    }

    /// Session IDs of Claude sessions running on this Mac right now.
    @MainActor
    static func runningSessionIDs() -> Set<String> {
        Set(AgentMonitor.shared.sessions.compactMap(\.sessionID))
    }
}
