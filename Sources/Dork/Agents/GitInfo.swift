import Foundation

/// The git branch of a folder, and whether it has uncommitted changes.
///
/// The branch is read from the HEAD file, without starting git. Uncommitted changes come from
/// `GitChanges`, which runs `git status` on its own queue: the scan only reads its last answer, so a
/// slow or stuck repository can never hold up the scan.
struct GitInfo: Sendable, Equatable {
    let branch: String
    let isDirty: Bool

    /// "main" or "main*" when there are uncommitted changes.
    var label: String { isDirty ? branch + "*" : branch }

    /// Runs on the scan's background queue. Cheap: reads a file and a cached answer.
    static func read(for directory: String) -> GitInfo? {
        guard let gitDir = findGitDirectory(from: directory),
              let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8)
        else { return nil }
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = trimmed.hasPrefix("ref: refs/heads/") ? String(trimmed.dropFirst("ref: refs/heads/".count)) : String(trimmed.prefix(7))
        GitChanges.shared.requestCheck(of: directory)
        return GitInfo(branch: branch, isDirty: GitChanges.shared.isDirty(directory))
    }

    /// The `.git` folder for `directory` or a parent. Worktrees and submodules have a `.git` file pointing to it.
    private static func findGitDirectory(from directory: String) -> URL? {
        var url = URL(fileURLWithPath: directory)
        let fm = FileManager.default
        while url.path != "/" {
            let candidate = url.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: candidate.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue { return candidate }
                if let text = try? String(contentsOf: candidate, encoding: .utf8), text.hasPrefix("gitdir: ") {
                    let path = text.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
                    return URL(fileURLWithPath: path, relativeTo: url).standardizedFileURL
                }
                return nil
            }
            url.deleteLastPathComponent()
        }
        return nil
    }
}

/// Answers "does this folder have uncommitted changes?" without ever blocking the caller.
///
/// - `git status` runs on one serial queue, one at a time, at most every 15 s per folder.
/// - It is bounded: tracked files only, no optional locks, no file-monitor daemon, output to a file
///   (a helper git starts can't hold a pipe open), stopped after 3 s and killed a second later.
/// - A folder that times out is left alone for 5 minutes and shows no marker meanwhile.
/// - It uses a real git binary, not the `/usr/bin/git` stub that may wait on Xcode tools.
final class GitChanges: @unchecked Sendable {
    static let shared = GitChanges()

    private struct Entry {
        var dirty = false
        var nextCheck = Date.distantPast
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var queued: Set<String> = []
    private let queue = DispatchQueue(label: "dev.dork.git-changes", qos: .utility)
    private let interval: TimeInterval = 15
    private let timeout: TimeInterval = 3
    private let backoff: TimeInterval = 300

    /// The last answer for `directory` (false until the first check finishes).
    func isDirty(_ directory: String) -> Bool {
        lock.withLock { entries[directory]?.dirty ?? false }
    }

    /// Schedules a check if one is due and none is waiting. Returns at once.
    func requestCheck(of directory: String) {
        let due: Bool = lock.withLock {
            guard !queued.contains(directory), (entries[directory]?.nextCheck ?? .distantPast) <= Date() else { return false }
            queued.insert(directory)
            return true
        }
        guard due, let git = Self.gitPath else { return }
        queue.async { [self] in
            let answer = Self.status(git: git, directory: directory, timeout: timeout)
            lock.withLock {
                queued.remove(directory)
                var entry = entries[directory] ?? Entry()
                switch answer {
                case .some(let dirty):
                    entry.dirty = dirty
                    entry.nextCheck = Date().addingTimeInterval(interval)
                case .none:
                    entry.dirty = false
                    entry.nextCheck = Date().addingTimeInterval(backoff)
                }
                entries[directory] = entry
            }
        }
    }

    /// A git that runs without the Xcode-tools stub: Homebrew's, then the Command Line Tools', then Xcode's.
    static let gitPath: String? = {
        let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git",
                          "/Library/Developer/CommandLineTools/usr/bin/git",
                          "/Applications/Xcode.app/Contents/Developer/usr/bin/git"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// true / false, or nil if git failed or took too long.
    static func status(git: String, directory: String, timeout: TimeInterval) -> Bool? {
        let fm = FileManager.default
        let output = fm.temporaryDirectory.appendingPathComponent("dork-git-\(UUID().uuidString)")
        guard fm.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let handle = try? FileHandle(forWritingTo: output) else { return nil }
        defer {
            try? handle.close()
            try? fm.removeItem(at: output)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = ["--no-optional-locks", "-C", directory, "-c", "core.fsmonitor=false",
                             "status", "--porcelain", "--untracked-files=no", "--ignore-submodules=dirty"]
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        guard (try? process.run()) != nil else { return nil }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + 1) == .timedOut { kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let size = (try? fm.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
        return size > 0
    }
}
