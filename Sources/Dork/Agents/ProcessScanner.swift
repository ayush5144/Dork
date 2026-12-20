import Darwin
import Foundation

/// Cheap, read-only queries of the macOS process table for the current user.
enum ProcessScanner {
    struct Record: Sendable {
        let pid: pid_t
        let ppid: pid_t
        let startTime: Int
        /// Controlling terminal device, or -1 when there is none.
        let tty: dev_t
    }

    struct Arguments: Sendable {
        let executablePath: String
        let arguments: [String]
        let environment: [String: String]
    }

    /// Every process owned by the current user. One system call.
    static func userProcesses() -> [Record] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        size += size / 8
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [] }
        return procs.prefix(size / MemoryLayout<kinfo_proc>.stride).map { proc in
            Record(
                pid: proc.kp_proc.p_pid,
                ppid: proc.kp_eproc.e_ppid,
                startTime: proc.kp_proc.p_un.__p_starttime.tv_sec,
                tty: proc.kp_eproc.e_tdev
            )
        }
    }

    /// Executable path, arguments and environment of a process the user owns.
    /// The process's start time (seconds), as in `Record.startTime`, or nil if it isn't running.
    static func startTime(of pid: pid_t) -> Int? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Int(info.pbi_start_tvsec)
    }

    static func arguments(of pid: pid_t) -> Arguments? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }

        let argc = Int(buffer.withUnsafeBytes { $0.load(as: Int32.self) })
        var index = MemoryLayout<Int32>.size
        let pathStart = index
        while index < size, buffer[index] != 0 { index += 1 }
        let executablePath = String(decoding: buffer[pathStart..<index], as: UTF8.self)
        while index < size, buffer[index] == 0 { index += 1 }

        var strings: [String] = []
        var start = index
        while index < size {
            if buffer[index] == 0 {
                if index == start { break } // an empty string marks the end of the environment
                strings.append(String(decoding: buffer[start..<index], as: UTF8.self))
                start = index + 1
            }
            index += 1
        }

        var environment: [String: String] = [:]
        for item in strings.dropFirst(argc) {
            guard let equals = item.firstIndex(of: "=") else { continue }
            environment[String(item[..<equals])] = String(item[item.index(after: equals)...])
        }
        return Arguments(executablePath: executablePath, arguments: Array(strings.prefix(argc)), environment: environment)
    }

    /// Physical memory footprint (what Activity Monitor shows as Memory) and total CPU time.
    static func usage(of pid: pid_t) -> (footprint: UInt64, cpuTime: UInt64)? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { return nil }
        return (info.ri_phys_footprint, info.ri_user_time + info.ri_system_time)
    }

    static func currentDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    /// TCP ports a process is listening on (dev servers and the like).
    static func listeningPorts(of pid: pid_t) -> [Int] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / MemoryLayout<proc_fdinfo>.stride)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, bytes)
        guard filled > 0 else { return [] }
        var ports: [Int] = []
        for fd in fds.prefix(Int(filled) / MemoryLayout<proc_fdinfo>.stride) where fd.proc_fdtype == PROX_FDTYPE_SOCKET {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == Int32(SOCKINFO_TCP),
                  info.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            let port = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport)))
            if port > 0 { ports.append(port) }
        }
        return ports
    }

    /// The ports a process listens on, and how many connections to them are open right now
    /// (accepted connections: a browser tab, an app, another server talking to it).
    static func serverSockets(of pid: pid_t) -> (ports: [Int], connections: Int) {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return ([], 0) }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / MemoryLayout<proc_fdinfo>.stride)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, bytes)
        guard filled > 0 else { return ([], 0) }
        var listening = Set<Int>()
        var established: [Int] = []
        for fd in fds.prefix(Int(filled) / MemoryLayout<proc_fdinfo>.stride) where fd.proc_fdtype == PROX_FDTYPE_SOCKET {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            let port = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport)))
            if tcp.tcpsi_state == TSI_S_LISTEN, port > 0 { listening.insert(port) }
            if tcp.tcpsi_state == TSI_S_ESTABLISHED { established.append(port) }
        }
        return (listening.sorted(), established.filter(listening.contains).count)
    }

    /// The file a process writes its output to (a `nohup … > server.log` server), if stdout or stderr is
    /// a regular file. Servers running in a terminal have none: their output is in that terminal.
    static func outputFile(of pid: pid_t) -> String? {
        for fd: Int32 in [1, 2] {
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            var st = stat()
            if path.hasPrefix("/"), stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG { return path }
        }
        return nil
    }

    /// The executable's path.
    static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Last time the user typed into a terminal (input) and the last time anything was printed to it (output).
    /// This is the same signal the `w` command uses for idle time.
    static func terminalActivity(_ tty: dev_t) -> (input: Date, output: Date)? {
        guard tty != -1, let name = devname(tty, S_IFCHR) else { return nil }
        var info = stat()
        guard stat("/dev/" + String(cString: name), &info) == 0 else { return nil }
        return (
            Date(timeIntervalSince1970: TimeInterval(info.st_atimespec.tv_sec)),
            Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
        )
    }
}
