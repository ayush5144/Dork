import Foundation

/// The git branch of a folder.
///
/// `isDirty` (uncommitted changes, shown as `main*`) is not filled in yet: running `git status` from
/// Dork's scan stalled, so for now only the branch is read, from the HEAD file, without starting git.
struct GitInfo: Sendable, Equatable {
    let branch: String
    let isDirty: Bool

    /// "main" or "main*" when there are uncommitted changes.
    var label: String { isDirty ? branch + "*" : branch }

    /// Reads the branch from the repository's HEAD file (cheap) and asks git whether tracked files changed.
    /// Runs on a background queue.
    static func read(for directory: String) -> GitInfo? {
        guard let gitDir = findGitDirectory(from: directory),
              let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8)
        else { return nil }
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = trimmed.hasPrefix("ref: refs/heads/") ? String(trimmed.dropFirst("ref: refs/heads/".count)) : String(trimmed.prefix(7))
        return GitInfo(branch: branch, isDirty: false)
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

    /// Whether tracked files have uncommitted changes. Bounded: output goes to a temporary file (a helper
    /// git starts can't hold it open), git's file-monitor daemon and optional index lock are off, and it
    /// gives up after 2 seconds so a slow repository never stalls the scan.
    private static func hasChanges(in directory: String) -> Bool {
        let fm = FileManager.default
        let output = fm.temporaryDirectory.appendingPathComponent("dork-git-\(UUID().uuidString)")
        guard fm.createFile(atPath: output.path, contents: nil), let handle = try? FileHandle(forWritingTo: output) else { return false }
        defer {
            try? handle.close()
            try? fm.removeItem(at: output)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory, "-c", "core.fsmonitor=false", "status", "--porcelain",
                             "--untracked-files=no", "--ignore-submodules=dirty"]
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        guard (try? process.run()) != nil else { return false }
        if finished.wait(timeout: .now() + 2) == .timedOut {
            process.terminate()
            return false
        }
        let size = (try? fm.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
        return size > 0
    }
}
