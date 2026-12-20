import AppKit

/// Keeps `LocalSnapshot` current and carries out Local's actions.
///
/// Scans every 3 s (with Docker) while the Local section is on screen, every 12 s (without Docker)
/// otherwise, only to keep the sidebar's summary roughly right.
@MainActor
final class LocalMonitor {
    static let shared = LocalMonitor()
    static let didUpdate = Notification.Name("DorkLocalMonitorDidUpdate")

    private(set) var snapshot = LocalSnapshot()
    private(set) var hasScanned = false
    /// Set by the Local section while it's on screen: scan often, include Docker.
    var isVisible = false { didSet { if isVisible != oldValue { reschedule(); if isVisible { refresh() } } } }

    private let scanner = LocalScanner()
    private let queue = DispatchQueue(label: "dev.dork.local", qos: .utility)
    private var timer: Timer?
    private var scanning = false

    private init() {}

    func start() {
        reschedule()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { self.refresh() } }
    }

    private func reschedule() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: isVisible ? 3 : 12, repeats: true) { _ in
            MainActor.assumeIsolated { LocalMonitor.shared.refresh() }
        }
    }

    func refresh() {
        guard !scanning else { return }
        scanning = true
        let scanner = self.scanner
        let docker = isVisible
        queue.async {
            let result = scanner.scan(includeDocker: docker)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let monitor = LocalMonitor.shared
                    monitor.scanning = false
                    monitor.hasScanned = true
                    guard result != monitor.snapshot else { return }
                    monitor.snapshot = result
                    NotificationCenter.default.post(name: Self.didUpdate, object: nil)
                }
            }
        }
    }

    // MARK: Actions

    /// SIGTERM, or SIGKILL when `force`. Checks the start time so a reused pid is never signalled.
    /// Calls back with whether it's gone 2 seconds later.
    func stop(_ server: LocalServer, force: Bool = false, then done: ((Bool) -> Void)? = nil) {
        guard ProcessScanner.startTime(of: server.pid) == server.startTime else { done?(true); refresh(); return }
        kill(server.pid, force ? SIGKILL : SIGTERM)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            MainActor.assumeIsolated {
                let gone = ProcessScanner.startTime(of: server.pid) != server.startTime
                done?(gone)
                self.refresh()
            }
        }
    }

    enum DockerAction: String { case stop, restart, kill, down }

    /// `docker <action> <container>` or `docker compose -p <project> <action>`, in the background.
    /// Calls back with an error message, or nil when it worked.
    func docker(_ action: DockerAction, container: String? = nil, project: String? = nil, then done: @escaping @MainActor @Sendable (String?) -> Void) {
        guard let docker = LocalScanner.docker else { done("Docker isn't installed"); return }
        let arguments: [String]
        if let project { arguments = ["compose", "-p", project, action.rawValue] } else if let container { arguments = [action.rawValue, container] } else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            // Stopping gives containers a grace period, so allow much longer than a query.
            let result = LocalScanner.run(docker, arguments, timeout: 180)
            let message = result.status == 0 ? nil : (result.output.split(separator: "\n").last.map(String.init) ?? "docker failed")
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    done(message)
                    LocalMonitor.shared.refresh()
                }
            }
        }
    }

    /// The last 300 lines of output: a server's log file, or `docker logs`.
    func logs(server: LocalServer? = nil, container: String? = nil, project: String? = nil, then done: @escaping @MainActor @Sendable (String, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var title = "Logs"
            var text = ""
            if let server, let file = server.logFile {
                title = file
                text = Self.tail(of: file, lines: 300)
            } else if let docker = LocalScanner.docker, let container {
                title = "docker logs \(container)"
                text = LocalScanner.run(docker, ["logs", "--tail", "300", container], timeout: 8).output
            } else if let docker = LocalScanner.docker, let project {
                title = "docker compose logs \(project)"
                text = LocalScanner.run(docker, ["compose", "-p", project, "logs", "--tail", "300", "--no-color"], timeout: 8).output
            }
            let output = text.isEmpty ? "(no output)" : text
            DispatchQueue.main.async { MainActor.assumeIsolated { done(title, output) } }
        }
    }

    /// The end of a file, reading only its last 256 KB.
    nonisolated static func tail(of path: String, lines: Int) -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 262_144 ? size - 262_144 : 0)
        let text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n")
    }
}
