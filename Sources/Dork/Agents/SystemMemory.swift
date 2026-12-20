import AppKit
import Darwin

/// The whole Mac's memory, and which apps use it. Read-only.
enum SystemMemory {
    enum Pressure: Sendable { case normal, warning, critical }

    struct Snapshot: Sendable {
        /// Same idea as Activity Monitor's "Memory Used": app memory + wired + compressed.
        let used: UInt64
        let total: UInt64
        let swapUsed: UInt64
        let pressure: Pressure
    }

    /// One app (its helpers included) or one program.
    struct AppUsage: Sendable, Identifiable {
        let id: String
        let name: String
        let appPath: String?
        let memory: UInt64
        let processes: Int
        /// Its processes (with start times, so a reused pid is never signalled).
        var pids: [(pid: pid_t, startTime: Int)] = []

        /// What Dork lets you do with it: quit regular apps; nothing for macOS itself, Dork, or
        /// loose programs (node, python, claude: those include Claude's own helpers).
        var canQuit: Bool {
            guard let appPath else { return false }
            if appPath.hasPrefix("/System/") || appPath.hasPrefix("/usr/") || appPath.hasPrefix("/Library/Apple/") { return false }
            if appPath == Bundle.main.bundlePath || (appPath as NSString).lastPathComponent == "Dork.app" { return false }
            return true
        }
    }

    /// Cheap: a few kernel calls.
    static func snapshot() -> Snapshot {
        var stats = vm_statistics64()
        // Ask only for the fields Dork reads (they're in the structure's original part). Asking for the
        // whole structure of a newer SDK than the running macOS makes the kernel warn about corruption.
        let needed = (MemoryLayout<vm_statistics64>.offset(of: \vm_statistics64.total_uncompressed_pages_in_compressor) ?? 0)
            + MemoryLayout<UInt64>.size
        var count = mach_msg_type_number_t(needed / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let page = UInt64(pageSize)
        let total = ProcessInfo.processInfo.physicalMemory
        var used: UInt64 = 0
        if result == KERN_SUCCESS {
            let app = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
            used = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let swapUsed: UInt64 = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 ? swap.xsu_used : 0

        var level: Int32 = 1
        var levelSize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0)
        let pressure: Pressure = level >= 4 ? .critical : (level >= 2 ? .warning : .normal)

        return Snapshot(used: min(used, total), total: total, swapUsed: swapUsed, pressure: pressure)
    }

    /// Memory per app for the current user's processes, helpers grouped under their app
    /// (the outermost `.app` in the executable's path), sorted largest first.
    /// Other users' and system processes can't be read individually; the caller shows them as one line.
    static func apps(from records: [ProcessScanner.Record]) -> [AppUsage] {
        var groups: [String: (name: String, appPath: String?, memory: UInt64, count: Int, pids: [(pid_t, Int)])] = [:]
        for record in records {
            guard let footprint = ProcessScanner.usage(of: record.pid)?.footprint, footprint > 0 else { continue }
            let path = executablePath(record.pid)
            let (key, name, appPath) = group(for: path, pid: record.pid)
            var entry = groups[key] ?? (name, appPath, 0, 0, [])
            entry.memory += footprint
            entry.count += 1
            entry.pids.append((record.pid, record.startTime))
            groups[key] = entry
        }
        return groups.map { AppUsage(id: $0.key, name: $0.value.name, appPath: $0.value.appPath, memory: $0.value.memory,
                                     processes: $0.value.count, pids: $0.value.pids.map { (pid: $0.0, startTime: $0.1) }) }
            .sorted { $0.memory > $1.memory }
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// "Google Chrome" for every Chrome helper; "claude", "node", "zsh" for programs outside an app.
    private static func group(for path: String?, pid: pid_t) -> (key: String, name: String, appPath: String?) {
        if let path, let range = path.range(of: ".app/") {
            let appPath = String(path[..<range.lowerBound]) + ".app"
            let name = (appPath as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
            return (appPath, name, appPath)
        }
        if let path {
            var name = (path as NSString).lastPathComponent
            // Claude Code's binary is a version number in ~/.local/share/claude/versions/.
            if path.contains("/claude/versions/") { name = "claude" }
            return ("program:" + name, name, nil)
        }
        var nameBuffer = [CChar](repeating: 0, count: 256)
        let nameLength = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
        let name = String(decoding: nameBuffer.prefix(Int(max(0, nameLength))).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return ("program:" + name, name.isEmpty ? "pid \(pid)" : name, nil)
    }

    // MARK: Quitting apps

    /// The running app for a group, if macOS knows it as an app (has a Dock-style process).
    @MainActor
    static func runningApp(_ usage: AppUsage) -> NSRunningApplication? {
        guard let path = usage.appPath else { return nil }
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL.path == path }
    }

    /// Like ⌘Q: the app may ask to save first, or refuse. Background-only apps get a polite SIGTERM.
    @MainActor
    static func quit(_ usage: AppUsage) {
        guard usage.canQuit else { return }
        if let app = runningApp(usage), app.terminate() { return }
        for (pid, start) in usage.pids where ProcessScanner.startTime(of: pid) == start { kill(pid, SIGTERM) }
    }

    /// Like Force Quit in the Apple menu: ends it at once, unsaved changes are lost.
    @MainActor
    static func forceQuit(_ usage: AppUsage) {
        guard usage.canQuit else { return }
        runningApp(usage)?.forceTerminate()
        for (pid, start) in usage.pids where ProcessScanner.startTime(of: pid) == start { kill(pid, SIGKILL) }
    }
}
