import Foundation

/// Reads Claude Code conversations from disk. Read-only; nothing is copied or sent anywhere.
enum TranscriptStore {
    struct Summary: Sendable {
        let url: URL
        let sessionID: String
        let title: String
        let modified: Date
        let size: Int
    }

    struct Message: Sendable {
        enum Role: Sendable { case user, assistant, tool }
        let role: Role
        let text: String
        let timestamp: String?
    }

    /// Claude Code config folders on this Mac: ~/.claude and any ~/.claude-accounts/* account.
    static func configDirectories() -> [URL] {
        let fm = FileManager.default
        let home = URL(fileURLWithPath: NSHomeDirectory())
        var result = [home.appendingPathComponent(".claude")]
        let accounts = home.appendingPathComponent(".claude-accounts")
        if let items = try? fm.contentsOfDirectory(at: accounts, includingPropertiesForKeys: nil) {
            result += items.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        return result.filter { fm.fileExists(atPath: $0.appendingPathComponent("projects").path) }
    }

    /// Claude Code stores each folder's sessions under projects/<path with non-alphanumerics as dashes>.
    static func projectFolderName(for directory: String) -> String {
        String(directory.map { $0.isLetter || $0.isNumber ? $0 : "-" }.map { $0.isASCII ? $0 : "-" })
    }

    static func transcript(sessionID: String, directory: String, configDirectory: String?) -> URL? {
        let fm = FileManager.default
        let file = sessionID + ".jsonl"
        var configs = configDirectories()
        if let configDirectory { configs.insert(URL(fileURLWithPath: configDirectory), at: 0) }
        for config in configs {
            let direct = config.appendingPathComponent("projects").appendingPathComponent(projectFolderName(for: directory)).appendingPathComponent(file)
            if fm.fileExists(atPath: direct.path) { return direct }
        }
        // The session may have started in another folder.
        for config in configs {
            let projects = config.appendingPathComponent("projects")
            for folder in (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
                let candidate = folder.appendingPathComponent(file)
                if fm.fileExists(atPath: candidate.path) { return candidate }
            }
        }
        return nil
    }

    /// Conversations started in `directory`, newest first, across all Claude accounts.
    static func sessions(in directory: String, limit: Int = 60) -> [Summary] {
        let fm = FileManager.default
        let folderName = projectFolderName(for: directory)
        var files: [(URL, Date, Int)] = []
        for config in configDirectories() {
            let folder = config.appendingPathComponent("projects").appendingPathComponent(folderName)
            let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
            for url in items where url.pathExtension == "jsonl" {
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                files.append((url, values?.contentModificationDate ?? .distantPast, values?.fileSize ?? 0))
            }
        }
        return files.sorted { $0.1 > $1.1 }.prefix(limit).map { url, modified, size in
            Summary(url: url, sessionID: url.deletingPathExtension().lastPathComponent, title: title(of: url), modified: modified, size: size)
        }
    }

    /// The session's custom title, or its first message. Reads only the start of the file.
    static func title(of url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "Untitled" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 256 * 1024)) ?? Data()
        var firstMessage: String?
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if object["type"] as? String == "custom-title", let title = object["customTitle"] as? String, !title.isEmpty {
                return title
            }
            if firstMessage == nil, object["type"] as? String == "user", object["isMeta"] as? Bool != true,
               let text = userText(object), !text.hasPrefix("<") {
                firstMessage = text
            }
        }
        return firstMessage.map { String($0.prefix(120)).replacingOccurrences(of: "\n", with: " ") } ?? "Untitled"
    }

    /// The conversation as you and Claude saw it: your messages, Claude's replies, and one line per tool used.
    static func messages(in url: URL) -> [Message] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        var messages: [Message] = []
        var pending = Data()
        let userMarker = Data("\"type\":\"user\"".utf8)
        let assistantMarker = Data("\"type\":\"assistant\"".utf8)

        func process(line: Data) {
            // Skip lines that are neither user nor assistant without parsing them.
            guard line.range(of: userMarker) != nil || line.range(of: assistantMarker) != nil,
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  object["isSidechain"] as? Bool != true, object["isMeta"] as? Bool != true
            else { return }
            let timestamp = object["timestamp"] as? String
            switch object["type"] as? String {
            case "user":
                if let text = userText(object), !text.hasPrefix("<") {
                    messages.append(Message(role: .user, text: clip(text), timestamp: timestamp))
                }
            case "assistant":
                guard let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return }
                for item in content {
                    switch item["type"] as? String {
                    case "text":
                        if let text = item["text"] as? String, !text.isEmpty {
                            messages.append(Message(role: .assistant, text: clip(text), timestamp: timestamp))
                        }
                    case "tool_use":
                        messages.append(Message(role: .tool, text: item["name"] as? String ?? "Tool", timestamp: timestamp))
                    default:
                        break
                    }
                }
            default:
                break
            }
        }

        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            pending.append(chunk)
            var start = pending.startIndex
            while let newline = pending[start...].firstIndex(of: UInt8(ascii: "\n")) {
                process(line: pending[start..<newline])
                start = pending.index(after: newline)
            }
            pending = Data(pending[start...])
        }
        if !pending.isEmpty { process(line: pending) }
        return messages
    }

    private static func userText(_ object: [String: Any]) -> String? {
        guard let message = object["message"] as? [String: Any] else { return nil }
        if let text = message["content"] as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let items = message["content"] as? [[String: Any]] {
            let texts = items.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private static func clip(_ text: String) -> String {
        text.count > 6000 ? String(text.prefix(6000)) + "\n…" : text
    }
}
