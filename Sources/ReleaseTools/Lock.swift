import Foundation

/// One at a time over a file's lock, which this program and all it starts with the descriptor (`holding`)
/// hold until the last of them ends, however it ends. Asked for from inside the process that holds it, which
/// ends only after this one, it refuses rather than wait for ever: the file holds the number of whoever took
/// it, and a waiter looks for that among the processes that started it.
struct Lock {
    let descriptor: Int32

    /// Starts each process above this one, its number and when it began.
    typealias Above = () -> [pid_t: time_t]

    /// Waits for FILE's lock, for a WHAT, and is then its holder.
    init(_ file: String, for what: String, say: @escaping (String) -> Void) throws {
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        // Opened without emptying it, or a waiter would wipe the holder's number.
        descriptor = open(file, O_RDWR | O_CREAT | O_CLOEXEC, 0o666)
        guard descriptor >= 0 else { throw Refusal("couldn't lock \(file)") }
        do { try Self.take(descriptor, file, what, holder: getpid(), above: { Self.processes(above: getpid()) }, say) } catch { close(descriptor); throw error }
    }

    func letGo() { close(descriptor) }

    /// Whether the number a file holds, written at WHEN, is one of those ABOVE. Numbers are used again, so
    /// one counts only for a process that had begun when it was written, by clocks of whole seconds.
    static func isHeld(by text: Bytes, written when: time_t, above: [pid_t: time_t]) -> pid_t? {
        let digits = text.prefix { $0.isDigit }
        guard !digits.isEmpty, digits.count < 10, text.dropFirst(digits.count).first == 0x0A, let holder = pid_t(String(decoding: digits, as: UTF8.self)),
              let began = above[holder], began <= when + 2 else { return nil }
        return holder
    }

    static func take(_ descriptor: Int32, _ file: String, _ what: String, holder: pid_t, above: Above, _ say: (String) -> Void) throws {
        let failed = Refusal("couldn't lock \(file)")
        // Held from before the lock is taken until the number is written, and while one is read, so the one
        // read is always that of whoever took the lock last.
        let folder = (file as NSString).deletingLastPathComponent
        let door = open(folder.isEmpty ? "." : folder, O_RDONLY | O_CLOEXEC)
        guard door >= 0 else { throw failed }
        defer { close(door) }
        func hold(_ file: Int32, _ how: Int32) -> Bool {
            while flock(file, how) != 0 { guard errno == EINTR else { return false } }
            return true
        }
        var started: [pid_t: time_t]?
        while true {
            guard hold(door, LOCK_EX) else { throw failed }
            if hold(descriptor, LOCK_EX | LOCK_NB) { break }
            guard errno == EWOULDBLOCK else { throw failed }
            var text = Bytes(repeating: 0, count: 32), about = stat()
            let count = pread(descriptor, &text, text.count, 0)
            guard fstat(descriptor, &about) == 0, count >= 0 else { throw failed }
            _ = flock(door, LOCK_UN)
            let first = started == nil
            if first { started = above() }
            if let held = isHeld(by: Bytes(text.prefix(count)), written: about.st_mtimespec.tv_sec, above: started ?? [:]) {
                throw Refusal("couldn't lock \(file) for a \(what): one that started it holds that until it ends (process \(held)), so this would wait for ever")
            }
            if first { say("Waiting for another \(what) in this checkout\n") }
            Ending.shared.park()
            usleep(200_000)
        }
        let number = Bytes("\(holder)\n".utf8)
        guard ftruncate(descriptor, 0) == 0, pwrite(descriptor, number, number.count, 0) == number.count else { throw failed }
    }

    /// Every process that started PROCESS, and when each began.
    static func processes(above process: pid_t) -> [pid_t: time_t] {
        var found: [pid_t: time_t] = [:], at = process
        while true {
            var about = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            // One of root's can't be asked, and nothing above it holds a lock of this account's.
            guard proc_pidinfo(at, PROC_PIDTBSDINFO, 0, &about, size) == size else { return found }
            if at != process { found[at] = time_t(about.pbi_start_tvsec) }
            let up = pid_t(about.pbi_ppid)
            guard up > 1, found[up] == nil, up != process else { return found }
            at = up
        }
    }

    /// Says it on stderr, and for a job of bin/package on descriptor 3 too, its terminal, since a log is
    /// shown only once it fails.
    static func say(_ environment: [String: String]) -> (String) -> Void {
        { line in
            if environment["RK_PACKAGE_RUN"]?.isEmpty == false { signal(SIGPIPE, SIG_IGN); Command.write(line, to: 3); signal(SIGPIPE, SIG_DFL) }
            Command.write(line, to: 2)
        }
    }

    /// `releasekit lock FILE WHAT`, for the scripts that are still shell (scripts/lock.sh): the lock is taken
    /// on descriptor 8 of the shell that asks, which is its holder.
    static func command(_ words: [String], _ world: World) -> Int32 {
        guard words.count == 2 else { return 2 }
        let shell = getppid()
        do {
            try take(8, words[0], words[1], holder: shell, above: { processes(above: shell) }, say(world.environment))
            return 0
        } catch {
            Command.write("\((error as? Refusal)?.words ?? "couldn't lock \(words[0])")\n", to: 2)
            return 1
        }
    }
}

/// Whose build is at a path, in a record beside it: the bin/package run that made it, or nothing. A build
/// writes it, as none's, before it touches the path, and as the run's as its last step.
enum BuildRecord {
    static func record(_ path: String) -> String {
        let path = path as NSString
        return "\(path.deletingLastPathComponent.isEmpty ? "." : path.deletingLastPathComponent)/.\(path.lastPathComponent).made"
    }
    static func write(_ path: String, run: String?) throws {
        let record = record(path)
        do {
            try FileManager.default.createDirectory(atPath: (record as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data("\(run ?? "")\n".utf8).write(to: URL(fileURLWithPath: record))
        } catch { throw Refusal("the record of whose build \(path) is couldn't be written") }
    }
    /// Nil where there is none; "" for a build that hasn't passed, or wasn't a package's.
    static func run(_ path: String) -> String? { (try? Files.read(record(path))).map { RawText.decode($0).trimmingCharacters(in: .newlines) } }
}
