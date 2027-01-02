import Darwin

/// A process as one look at the system saw it. Its number with when it started is what it is: a number
/// alone is another's as soon as its process has gone.
struct Proc: Equatable, Codable {
    var pid: pid_t
    var parent: pid_t
    var group: pid_t
    /// Microseconds since 1970.
    var started: UInt64
    /// It has ended and no one has asked how.
    var ended = false
    var name = ""
}

enum Lookup: Equatable {
    case there(Proc), gone
    /// The system didn't say, which is never "gone".
    case unknown
}

/// A file by what it is, not where.
struct FileID: Equatable, Codable {
    var device: Int64, inode: UInt64
}

/// All that is asked of the system about processes, and all that is done to one, so that a test gives a
/// made-up system whose numbers are no one's.
struct System {
    var table: () -> [Proc]?
    var one: (pid_t) -> Lookup
    /// A process's session, 0 where it has ended.
    var session: (pid_t) -> pid_t
    /// Whether PID holds FILE open as descriptor FD.
    var holds: (pid_t, Int32, FileID) -> Bool
    /// Its command line, nil where the system doesn't give it. Never its environment.
    var arguments: (pid_t) -> [String]?
    /// A signal to a process, or to a group for a number below 0. Only Signals calls it.
    var send: (pid_t, Int32) -> Void
    var ownGroup: () -> pid_t
    /// Seconds on a clock that only goes on.
    var clock: () -> Double
    var sleep: (Double) -> Void
    /// Microseconds since 1970.
    var now: () -> UInt64

    static let real = System(
        table: { Processes.table() }, one: { Processes.one($0) }, session: { max(getsid($0), 0) },
        holds: { Processes.holds($0, $1, $2) }, arguments: { Processes.arguments($0) },
        send: { _ = kill($0, $1) }, ownGroup: { getpgrp() },
        clock: { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9 },
        sleep: { usleep(useconds_t($0 * 1e6)) },
        now: { var time = timeval(); gettimeofday(&time, nil); return UInt64(time.tv_sec) * 1_000_000 + UInt64(time.tv_usec) })
}

/// The one place a signal is sent from, each asked about again right before.
enum Signals {
    /// A plain number above 1, of nine digits at most: 0 is the caller's own group, 1 every process there
    /// is, and a number too large can be cut down to either.
    static func number(_ pid: Int) -> Bool { pid > 1 && pid <= 999_999_999 }

    /// SIGNAL to SEEN, where the process of that number is still the one that started then.
    @discardableResult
    static func send(_ signal: Int32, to seen: Proc, _ system: System) -> Bool {
        guard number(Int(seen.pid)), case .there(let now) = system.one(seen.pid), now.started == seen.started else { return false }
        system.send(seen.pid, signal)
        return true
    }

    /// SIGNAL to GROUP, where one of MEMBERS is still the process a look saw and is in it now.
    static func send(_ signal: Int32, toGroup group: pid_t, holding members: [Proc], _ system: System) {
        guard number(Int(group)), group != system.ownGroup() else { return }
        for seen in members {
            guard number(Int(seen.pid)), case .there(let now) = system.one(seen.pid), now.started == seen.started, now.group == group else { continue }
            system.send(-group, signal)
            return
        }
    }

    enum Group: Equatable {
        case sent
        /// The number is another program's by now.
        case stranger
        /// It can't be told, or it is not a group to signal.
        case unknown
    }

    /// SIGNAL to the group of a run's own, whose first process started no later than BY. A group whose first
    /// process has gone is its leftovers. The caller's own group is never one.
    static func send(_ signal: Int32, toGroup group: pid_t, startedBy by: UInt64, _ system: System) -> Group {
        guard number(Int(group)), group != system.ownGroup() else { return .unknown }
        switch system.one(group) {
        case .there(let now) where now.started > by: return .stranger
        case .unknown: return .unknown
        default:
            system.send(-group, signal)
            return .sent
        }
    }
}

enum Processes {
    private static func list(_ what: Int32, _ pid: pid_t) -> [kinfo_proc]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, what, pid]
        // The table can grow between the two calls, so the second is given room and asked again.
        for _ in 0..<8 {
            var size = 0
            guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return nil }
            var found = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
            size = found.count * MemoryLayout<kinfo_proc>.stride
            if sysctl(&mib, 4, &found, &size, nil, 0) == 0 { return Array(found.prefix(size / MemoryLayout<kinfo_proc>.stride)) }
            guard errno == ENOMEM else { return nil }
        }
        return nil
    }

    private static func read(_ info: kinfo_proc) -> Proc {
        var comm = info.kp_proc.p_comm
        let name = withUnsafeBytes(of: &comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let began = info.kp_proc.p_un.__p_starttime
        return Proc(pid: info.kp_proc.p_pid, parent: info.kp_eproc.e_ppid, group: info.kp_eproc.e_pgid,
                    started: UInt64(began.tv_sec) * 1_000_000 + UInt64(began.tv_usec),
                    ended: Int32(info.kp_proc.p_stat) == SZOMB, name: name)
    }

    static func table() -> [Proc]? {
        // One without this process is a part of one.
        guard let found = list(KERN_PROC_ALL, 0)?.map(read), found.contains(where: { $0.pid == getpid() }) else { return nil }
        return found
    }

    static func one(_ pid: pid_t) -> Lookup {
        guard pid > 0, let found = list(KERN_PROC_PID, pid) else { return .unknown }
        return found.first.map { .there(read($0)) } ?? .gone
    }

    static func file(_ fd: Int32) -> FileID? {
        var stats = stat()
        guard fstat(fd, &stats) == 0 else { return nil }
        return FileID(device: Int64(stats.st_dev), inode: UInt64(stats.st_ino))
    }

    static func holds(_ pid: pid_t, _ fd: Int32, _ file: FileID) -> Bool {
        var info = vnode_fdinfo()
        let size = Int32(MemoryLayout<vnode_fdinfo>.size)
        guard proc_pidfdinfo(pid, fd, PROC_PIDFDVNODEINFO, &info, size) == size else { return false }
        return UInt64(info.pvi.vi_stat.vst_ino) == file.inode && Int64(bitPattern: UInt64(info.pvi.vi_stat.vst_dev)) == file.device
    }

    static func arguments(_ pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        return parse(Array(bytes.prefix(size)))
    }

    /// The system's form: how many arguments, the program's path, NULs, each argument ended by one, then
    /// the environment, which is left behind here.
    static func parse(_ bytes: [UInt8]) -> [String]? {
        guard bytes.count > 4 else { return nil }
        let count = bytes.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        var at = 4
        while at < bytes.count, bytes[at] != 0 { at += 1 }
        while at < bytes.count, bytes[at] == 0 { at += 1 }
        var words: [String] = []
        while words.count < count, at < bytes.count {
            let word = bytes[at...].prefix { $0 != 0 }
            words.append(String(decoding: word, as: UTF8.self))
            at += word.count + 1
        }
        return count > 0 && words.count == count ? words : nil
    }
}
