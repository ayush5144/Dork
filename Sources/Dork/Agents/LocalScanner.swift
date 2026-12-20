import Foundation

/// Everything running locally that listens on a port, plus Docker: what it is, whose it is (project,
/// folder, branch, who started it), whether anything is using it, and how to stop it.
///
/// Dork's take on the `devlocal` tool. Its safety rules carry over: only recognised dev servers and
/// databases can be stopped in bulk; system services and apps are listed but never swept up.
struct LocalServer: Sendable, Identifiable, Equatable {
    enum Kind: Sendable, Equatable { case server, database, system }

    /// Who started it, found by walking up its parent processes.
    enum Origin: Sendable, Equatable {
        /// A Dork tab's terminal.
        case dork(tab: UUID)
        /// A Claude session (in a Dork tab, or elsewhere).
        case claude(tab: UUID?)
        /// An app: VS Code, cmux, Terminal, iTerm…
        case app(name: String, path: String)
        /// Launched in the background (nohup, launchd, a script that exited).
        case background
    }

    let pid: pid_t
    let startTime: Int
    var id: pid_t { pid }
    let name: String
    /// What was run, readably: `npm run dev`, `next dev`, `python manage.py runserver`.
    let command: String
    let executable: String
    let ports: [Int]
    /// Open connections to its ports right now (0 = nothing is using it).
    let connections: Int
    let directory: String?
    /// The git repository it runs in, and its branch.
    let project: String?
    let branch: String?
    let origin: Origin
    let kind: Kind
    /// Where its output goes, when that's a file.
    let logFile: String?
    let memory: UInt64

    var started: Date { Date(timeIntervalSince1970: TimeInterval(startTime)) }
    var uptime: TimeInterval { Date().timeIntervalSince(started) }
    /// Up more than a day with nothing connected: most likely forgotten.
    var looksForgotten: Bool { kind != .system && uptime > 24 * 3600 && connections == 0 }
}

struct LocalContainer: Sendable, Identifiable, Equatable {
    let id: String
    let name: String
    let image: String
    let status: String
    let ports: String
    /// Its Compose project, and the folder that project lives in.
    let project: String?
    let projectDirectory: String?
    var isDatabase: Bool { LocalScanner.databaseImageHints.contains { image.lowercased().contains($0) } }
}

struct LocalProject: Sendable, Identifiable, Equatable {
    var id: String { name }
    let name: String
    let status: String
    let directory: String?
    let containers: [LocalContainer]
    var hasDatabase: Bool { containers.contains(where: \.isDatabase) }
}

struct LocalSnapshot: Sendable, Equatable {
    var servers: [LocalServer] = []
    /// Compose projects with their containers, then standalone containers.
    var projects: [LocalProject] = []
    var containers: [LocalContainer] = []
    /// nil: Docker isn't installed or isn't running.
    var dockerStatus: String?

    var devCount: Int { servers.filter { $0.kind == .server }.count }
    var databaseCount: Int { servers.filter { $0.kind == .database }.count }
    var dockerCount: Int { projects.reduce(0) { $0 + $1.containers.count } + containers.count }
}

/// Runs on one background queue only.
final class LocalScanner: @unchecked Sendable {
    // Dev Local's rules (github.com/ayush5144/devlocal).
    static let devServerNames: Set<String> = [
        "postgres", "postgresql", "mysqld", "mariadbd", "mongod", "redis-server", "memcached", "elasticsearch",
        "clickhouse", "influxd", "cockroach", "node", "deno", "bun", "next-server", "vite", "webpack", "esbuild",
        "python", "python3", "gunicorn", "uvicorn", "hypercorn", "celery", "ruby", "rails", "puma", "php", "java",
        "dotnet", "air", "flask", "http-server", "serve", "rackup", "cargo", "ng", "tsx", "nodemon", "concurrently",
        "turbo", "remix", "astro", "nuxt", "parcel", "rollup",
    ]
    static let databaseNames: Set<String> = [
        "postgres", "postgresql", "mysqld", "mariadbd", "mongod", "redis-server", "memcached", "elasticsearch",
        "clickhouse", "influxd", "cockroach",
    ]
    static let databaseImageHints = ["postgres", "pgvector", "mysql", "mariadb", "mongo", "redis", "valkey", "memcached",
                                     "elasticsearch", "clickhouse", "influxdb", "cockroach", "timescale"]
    static let devPorts: [ClosedRange<Int>] = [3000...3010, 4000...4010, 4200...4200, 5173...5180, 8000...8010,
                                               8080...8090, 8888...8888, 9000...9010]
    static let protectedPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/Applications/", "/Library/"]
    private static let dockerHints = ["com.docke", "docker", "vpnkit", "com.apple.doc"]

    private struct Key: Hashable { let pid: pid_t; let start: Int }
    private struct Info { let arguments: [String]; let environment: [String: String]; let executable: String }
    private var infos: [Key: Info] = [:]
    private var lastDocker: (time: Date, projects: [LocalProject], containers: [LocalContainer], status: String?)?

    static let docker: String? = ["/opt/homebrew/bin/docker", "/usr/local/bin/docker",
                                  NSHomeDirectory() + "/.docker/bin/docker",
                                  "/Applications/Docker.app/Contents/Resources/bin/docker"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// `includeDocker`: also ask Docker (a few CLI calls; at most every 8 seconds).
    func scan(includeDocker: Bool) -> LocalSnapshot {
        let records = ProcessScanner.userProcesses()
        let byPID = Dictionary(records.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let live = Set(records.map { Key(pid: $0.pid, start: $0.startTime) })
        infos = infos.filter { live.contains($0.key) }

        var snapshot = LocalSnapshot()
        for record in records {
            let sockets = ProcessScanner.serverSockets(of: record.pid)
            guard !sockets.ports.isEmpty else { continue }
            let info = self.info(record)
            let name = Self.shortName(info)
            if Self.dockerHints.contains(where: { name.lowercased().contains($0) }) || info.executable.contains("Docker.app/") { continue }
            let directory = ProcessScanner.currentDirectory(of: record.pid)
            let git = directory.flatMap { $0 == "/" ? nil : GitInfo.read(for: $0) }
            let project = directory.flatMap(Self.repositoryName(for:))
            snapshot.servers.append(LocalServer(
                pid: record.pid, startTime: record.startTime, name: name,
                command: command(for: record, info: info, byPID: byPID), executable: info.executable,
                ports: sockets.ports, connections: sockets.connections, directory: directory,
                project: project, branch: git?.branch, origin: origin(of: record, byPID: byPID),
                kind: Self.kind(name: name, executable: info.executable, ports: sockets.ports),
                logFile: ProcessScanner.outputFile(of: record.pid),
                memory: ProcessScanner.usage(of: record.pid)?.footprint ?? 0
            ))
        }
        snapshot.servers.sort { ($0.kind.order, $0.project ?? $0.name, $0.ports.first ?? 0) < ($1.kind.order, $1.project ?? $1.name, $1.ports.first ?? 0) }

        if includeDocker, let docker = Self.docker {
            if lastDocker == nil || Date().timeIntervalSince(lastDocker!.time) > 8 {
                let (projects, containers, status) = Self.dockerState(docker)
                lastDocker = (Date(), projects, containers, status)
            }
        }
        if let lastDocker {
            snapshot.projects = lastDocker.projects
            snapshot.containers = lastDocker.containers
            snapshot.dockerStatus = lastDocker.status
        }
        return snapshot
    }

    // MARK: Classifying

    /// Dev Local's rule: a known dev binary, or a dev port from a non-system, non-app location.
    static func kind(name: String, executable: String, ports: [Int]) -> LocalServer.Kind {
        // Case-insensitive, and version suffixes dropped: macOS's Python runs as "Python" inside a
        // framework, Homebrew's as "python3.13".
        let base = name.lowercased().replacingOccurrences(of: #"[0-9.]+$"#, with: "", options: .regularExpression)
        for candidate in [name.lowercased(), base] {
            if databaseNames.contains(candidate) { return .database }
            if devServerNames.contains(candidate) || candidate == "python" { return .server }
        }
        if executable.isEmpty || protectedPrefixes.contains(where: executable.hasPrefix) || executable.contains(".app/") { return .system }
        return ports.contains { port in devPorts.contains { $0.contains(port) } } ? .server : .system
    }

    private func info(_ record: ProcessScanner.Record) -> Info {
        let key = Key(pid: record.pid, start: record.startTime)
        if let cached = infos[key] { return cached }
        let args = ProcessScanner.arguments(of: record.pid)
        let info = Info(arguments: args?.arguments ?? [], environment: args?.environment ?? [:],
                        executable: ProcessScanner.executablePath(of: record.pid) ?? args?.executablePath ?? "")
        infos[key] = info
        return info
    }

    private static func shortName(_ info: Info) -> String {
        let path = info.executable.isEmpty ? (info.arguments.first ?? "?") : info.executable
        return (path as NSString).lastPathComponent
    }

    /// The command as you'd have typed it. For a server started through a package manager
    /// (`npm run dev` → node → next-server), the package manager's command is the useful one.
    private func command(for record: ProcessScanner.Record, info: Info, byPID: [pid_t: ProcessScanner.Record]) -> String {
        var current = byPID[record.ppid]
        var hops = 0
        while let ancestor = current, hops < 6 {
            let args = self.info(ancestor).arguments
            let program = ((args.first ?? "") as NSString).lastPathComponent
            if ["npm", "pnpm", "yarn", "bun", "npx", "pnpx", "make", "foreman", "overmind"].contains(program)
                || (program == "node" && args.dropFirst().first.map { ["npm", "pnpm", "yarn"].contains(($0 as NSString).lastPathComponent) || $0.contains("/npm") || $0.contains("/pnpm") || $0.contains("/yarn") } == true) {
                return Self.readable(args)
            }
            current = byPID[ancestor.ppid]
            hops += 1
        }
        return Self.readable(info.arguments.isEmpty ? [info.executable] : info.arguments)
    }

    /// `/opt/homebrew/bin/node /Users/me/app/node_modules/.bin/next dev` → `node next dev`.
    static func readable(_ arguments: [String]) -> String {
        var parts = arguments.map { argument -> String in
            if argument.hasPrefix("/") { return (argument as NSString).lastPathComponent }
            return argument
        }
        // `node …/bin/npm run dev` → `npm run dev`
        if parts.count > 1, parts[0] == "node", ["npm", "pnpm", "yarn", "npm-cli.js", "pnpm.cjs", "yarn.js"].contains(parts[1]) {
            parts.removeFirst()
            parts[0] = parts[0].replacingOccurrences(of: "-cli.js", with: "").replacingOccurrences(of: ".cjs", with: "").replacingOccurrences(of: ".js", with: "")
        }
        return String(parts.joined(separator: " ").prefix(160))
    }

    /// Up the parent chain: a Claude session, a Dork tab, an app, or nobody (background).
    private func origin(of record: ProcessScanner.Record, byPID: [pid_t: ProcessScanner.Record]) -> LocalServer.Origin {
        var current: ProcessScanner.Record? = record
        var hops = 0
        var tab: UUID?
        var app: (String, String)?
        while let process = current, hops < 40 {
            let info = self.info(process)
            if tab == nil { tab = info.environment["DORK_TAB_ID"].flatMap(UUID.init(uuidString:)) }
            if process.pid != record.pid, info.executable.contains("/claude/versions/") || (info.arguments.first.map { ($0 as NSString).lastPathComponent } == "claude") {
                return .claude(tab: tab ?? info.environment["DORK_TAB_ID"].flatMap(UUID.init(uuidString:)))
            }
            if app == nil, let range = info.executable.range(of: ".app/") {
                let path = String(info.executable[..<range.lowerBound]) + ".app"
                app = (((path as NSString).lastPathComponent as NSString).deletingPathExtension, path)
            }
            guard process.ppid > 1, let parent = byPID[process.ppid] else { break }
            current = parent
            hops += 1
        }
        if let tab { return .dork(tab: tab) }
        if let app { return .app(name: app.0, path: app.1) }
        return .background
    }

    /// The name of the git repository folder that contains `directory`.
    static func repositoryName(for directory: String) -> String? {
        var url = URL(fileURLWithPath: directory)
        while url.path != "/" && url.path != NSHomeDirectory() {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) { return url.lastPathComponent }
            url.deleteLastPathComponent()
        }
        return nil
    }

    // MARK: Docker

    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("dork-local-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: output) }
        guard let handle = try? FileHandle(forWritingTo: output) else { return (1, "") }
        defer { try? handle.close() }
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        guard (try? process.run()) != nil else { return (1, "") }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return (124, "timed out")
        }
        let data = (try? Data(contentsOf: output)) ?? Data()
        return (process.terminationStatus, String(decoding: data.prefix(2_000_000), as: UTF8.self))
    }

    private static func dockerState(_ docker: String) -> ([LocalProject], [LocalContainer], String?) {
        let ps = run(docker, ["ps", "--format", "{{json .}}"], timeout: 4)
        guard ps.status == 0 else { return ([], [], nil) }
        var containers: [LocalContainer] = []
        for line in ps.output.split(separator: "\n") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            var labels: [String: String] = [:]
            for pair in (object["Labels"] as? String ?? "").split(separator: ",") {
                let parts = pair.split(separator: "=", maxSplits: 1)
                if parts.count == 2 { labels[String(parts[0])] = String(parts[1]) }
            }
            containers.append(LocalContainer(
                id: object["ID"] as? String ?? "", name: object["Names"] as? String ?? "?", image: object["Image"] as? String ?? "",
                status: object["Status"] as? String ?? "", ports: object["Ports"] as? String ?? "",
                project: labels["com.docker.compose.project"], projectDirectory: labels["com.docker.compose.project.working_dir"]))
        }
        let grouped = Dictionary(grouping: containers.filter { $0.project != nil }, by: { $0.project! })
        let projects = grouped.keys.sorted().map { name -> LocalProject in
            let members = grouped[name]!.sorted { $0.name < $1.name }
            return LocalProject(name: name, status: "\(members.count) running", directory: members.compactMap(\.projectDirectory).first, containers: members)
        }
        return (projects, containers.filter { $0.project == nil }, "running")
    }
}

extension LocalServer.Kind {
    var order: Int { self == .server ? 0 : (self == .database ? 1 : 2) }
}
