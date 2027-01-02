import Darwin
import Foundation

/// Runs a command, for so long at most when given a limit, and ends everything it started once it ends,
/// goes over, or is stopped (README.md, "bin/test-limit"; whose a process is: Tracker).
///
/// Three processes: this one, which starts the command in a session of its own, with no input and no
/// terminal; the command; and a guard, started first and deaf to the signals that stop a run, in a group of
/// its own, so that it outlives a KILL of this one's. The guard looks every 2 seconds and stops the run at
/// its limit, when asked, or once this one or what started it has gone. Should the guard be the one to
/// end, this one takes over from what it saved.
struct Limit {
    var limit: Int?
    var running: String?
    var spare: [String] = []
    var command: [String]
    var environment = ProcessInfo.processInfo.environment
    var folder: String?
    /// Where the program is, for the guard to be started from.
    var program = Limit.program
    var system = System.real
    /// The signals that stop the run.
    var signals = [SIGINT, SIGTERM, SIGHUP]

    static var program: String {
        var size: UInt32 = 4096
        var path = [CChar](repeating: 0, count: Int(size))
        return _NSGetExecutablePath(&path, &size) == 0 ? String(cString: path) : ""
    }

    static let usage = "usage: test-limit [--limit SECONDS] [--running FILE] [--spare TEXT]... -- COMMAND [ARG]..."

    /// The command line, or what to say of it.
    static func read(_ words: [String]) -> Swift.Result<Limit, Refusal> {
        var words = words[...], limit = "", running: String?, spare: [String] = []
        while words.first != "--" {
            guard words.count > 1, !words[words.startIndex + 1].isEmpty else { return .failure(Refusal(usage)) }
            let value = words[words.startIndex + 1]
            switch words.first! {
            case "--limit": limit = value
            case "--running": running = value
            case "--spare": spare.append(value)
            default: return .failure(Refusal(usage))
            }
            words = words.dropFirst(2)
        }
        words = words.dropFirst()
        if words.isEmpty { return .failure(Refusal(usage)) }
        var seconds: Int?
        if !limit.isEmpty {
            guard limit.allSatisfy({ $0.isASCII && $0.isNumber }), limit.first != "0", let value = Int(limit) else {
                return .failure(Refusal("test-limit: the limit must be a whole number of seconds above 0, not \"\(limit)\""))
            }
            seconds = value
        }
        return .success(Limit(limit: seconds, running: running, spare: spare, command: Array(words)))
    }

    private static func say(_ words: String) { put("test-limit: \(words)\n", to: 2) }

    /// The command's status, 124 over its limit, 2 where it can't be run, and the signal it was stopped by,
    /// which is the caller's to end by.
    func run() -> (status: Int32, signal: Int32?) {
        let name = command.first ?? ""
        let there = name.contains("/") ? access(name.hasPrefix("/") || folder == nil ? name : "\(folder!)/\(name)", X_OK) == 0
            : Programs.find(name, path: environment["PATH"] ?? "/usr/bin:/bin") != nil
        guard there else {
            Self.say("\(name) isn't a command here")
            return (2, nil)
        }
        // A run inside another holds that one's mark too, so its own has the next number.
        guard let fd = Descriptors.free(from: 200, below: 210) else {
            Self.say("too many runs inside each other")
            return (2, nil)
        }
        // Its folder is in the run's it is inside, if any: that one may have to end this one's guard first.
        var directory: ObjCBool = false
        var within = environment["TMPDIR"] ?? "/tmp"
        if let outer = environment["RKL_WITHIN"], FileManager.default.fileExists(atPath: outer, isDirectory: &directory), directory.boolValue { within = outer }
        var template = Array("\(within.isEmpty ? "/tmp" : within)/test-limit.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else {
            Self.say("its folder couldn't be made in \(within): \(String(cString: strerror(errno)))")
            return (2, nil)
        }
        let dir = String(cString: made)
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let events = Events()
        events.listen(signals)
        signal(SIGPIPE, SIG_IGN)
        var line: [Int32] = [-1, -1], report: [Int32] = [-1, -1]
        defer { for end in line + report + [fd] where end >= 0 { close(end) } }
        let marked = open("\(dir)/mark", O_RDONLY | O_CREAT, 0o600)
        guard marked >= 0, dup2(marked, fd) == fd, pipe(&line) == 0, pipe(&report) == 0, let file = Processes.file(fd) else {
            Self.say("the run couldn't be set up: \(String(cString: strerror(errno)))")
            return (2, nil)
        }
        if marked != fd { close(marked) }
        (line + report).forEach(Descriptors.mine)

        var given = environment
        given["RKL_WITHIN"] = dir
        let guardian: pid_t
        let words = [program, "test-limit-guard", dir, limit.map(String.init) ?? "", running ?? "", "\(getppid())", "\(fd)"] + spare
        switch Spawn.start(words, environment: given, place: .group, also: [(line[0], 212), (report[1], 211)]) {
        case .failure(let failure):
            Self.say("the run couldn't be watched, so it wasn't started: \(failure.words)")
            return (2, nil)
        case .success(let pid): guardian = pid
        }
        close(report[1]); report[1] = -1
        close(line[0]); line[0] = -1
        events.watch(process: guardian)
        func tell(_ words: String) { put(words + "\n", to: line[1]) }
        var byte: UInt8 = 0
        guard Darwin.read(report[0], &byte, 1) == 1 else {
            _ = Spawn.ended(guardian, wait: true)
            Self.say("the run couldn't be watched, so it wasn't started")
            return (2, nil)
        }

        let run: pid_t
        switch Spawn.start(command, environment: given, in: folder, place: .session) {
        case .failure(let failure):
            Self.say(failure.words)
            tell("ended")
            _ = Spawn.ended(guardian, wait: true)
            return (126, nil)
        case .success(let pid): run = pid
        }
        var started: UInt64 = 0
        if case .there(let found) = system.one(run) { started = found.started }
        tell("run \(run) \(started)")
        events.watch(process: run)

        var status: Int32?, watched: Int32?, sent: Int32?
        var closer: Closer?, until: Double?
        while status == nil || watched == nil {
            if status == nil, let ended = Spawn.ended(run) {
                status = ended
                tell("ended")
            }
            if watched == nil, let ended = Spawn.ended(guardian) { watched = ended }
            // A guard that was killed left the end of the command's processes to this one.
            if let watched, watched > 1, closer == nil {
                let taking = Closer(who: .init(run: run, runner: getpid(), me: getpid(), origin: getppid()), mark: (fd, file), spare: spare, system: system)
                if let data = try? Data(contentsOf: URL(fileURLWithPath: "\(dir)/saved")), let saved = try? JSONDecoder().decode(Closer.Saved.self, from: data) {
                    taking.take(over: saved)
                }
                taking.close(.stop)
                closer = taking
                continue
            }
            if status != nil, watched != nil { break }
            // The run has been closed, and the command couldn't be ended (another user's, by sudo, say), which was
            // said. Nothing is left to hold it to its limit, so nor is whoever waits for this one.
            if watched != nil {
                if let until, system.clock() > until { break }
                until = until ?? system.clock() + 2
            }
            for signal in events.wait(0.2).signals where sent == nil {
                sent = signal
                tell("stop")
            }
        }
        if FileManager.default.fileExists(atPath: "\(dir)/over") { status = 124 }
        return (status ?? 1, sent)
    }

    // MARK: - The guard

    /// Looks every 2 seconds until the command has ended or is to stop (HEARD waits, and says how it was told
    /// to close and whether the runner has gone), or it goes over its limit or is left alone. The limit is
    /// by the clock, whether or not a look has an answer.
    static func keep(_ closer: Closer, limit: Int?, system: System, heard: (Double) -> (how: Closer.How?, gone: Bool), over: () -> Void) {
        let began = system.clock()
        var looked = began
        var said: (how: Closer.How?, gone: Bool) = (nil, false)
        while said.how == nil, !said.gone, closer.state == .here {
            var next = max(looked + 2 - system.clock(), 0)
            if let limit {
                let left = began + Double(limit) - system.clock()
                if left <= 0 {
                    // A slow look can hide that the command ended in time: what has been said by now is heard,
                    // and for a command that has ended, its word is waited for.
                    said = heard(0)
                    var ended = false
                    if let run = closer.who.run {
                        switch system.one(run) {
                        case .there(let process): ended = process.ended
                        case .gone: ended = true
                        case .unknown: break
                        }
                    }
                    let until = system.clock() + 1
                    while ended, said.how == nil, system.clock() < until { said = heard(until - system.clock()) }
                    if said.how == nil { over() }
                    return
                }
                next = min(next, left)
            }
            said = heard(next)
            if said.how == nil, said.gone || system.clock() - looked >= 2 {
                looked = system.clock()
                closer.look()
            }
        }
    }

    /// The guard's own run. Words: the run's folder, the limit or "", the --running file or "", the runner's
    /// parent, the mark's descriptor, then each text to spare. It reads the runner at 212 and says it is up
    /// at 211.
    static func watch(_ words: [String], system: System = .real) -> Int32 {
        for number in [SIGINT, SIGTERM, SIGHUP, SIGPIPE] { signal(number, SIG_IGN) }
        guard words.count >= 5, let origin = pid_t(words[3]), let fd = Int32(words[4]), let file = Processes.file(fd) else { return 2 }
        let dir = words[0], limit = Int(words[1]), runner = getppid()
        Descriptors.mine(212)
        Descriptors.mine(211)
        _ = fcntl(212, F_SETFL, O_NONBLOCK)
        let closer = Closer(who: .init(run: nil, runner: runner, me: getpid(), origin: origin), mark: (fd, file), spare: Array(words.dropFirst(5)), system: system)
        closer.running = words[2].isEmpty ? nil : words[2]
        closer.save = { saved in
            guard let data = try? JSONEncoder().encode(saved) else { return }
            try? data.write(to: URL(fileURLWithPath: "\(dir)/saved"), options: .atomic)
        }
        let events = Events()
        events.watch(input: 212)
        events.watch(process: runner)
        guard put("ready\n", to: 211) else { return 2 }
        close(211)

        var read = "", how: Closer.How?, gone = false
        /// What the runner has said since the last time.
        func hear() {
            var piece = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = Darwin.read(212, &piece, piece.count)
                if count > 0 { read += String(decoding: piece[0..<count], as: UTF8.self); continue }
                if count == 0 { gone = true }
                break
            }
            while let end = read.firstIndex(of: "\n") {
                let said = read[..<end].split(separator: " ")
                read = String(read[read.index(after: end)...])
                switch said.first {
                case "run" where said.count > 1:
                    closer.who.run = pid_t(said[1])
                    closer.look()
                case "ended": if how == nil { how = .ended }
                case "stop": if how == nil { how = .stop }
                default: break
                }
            }
        }
        keep(closer, limit: limit, system: system) { seconds in
            let seen = events.wait(seconds)
            hear()
            if seen.ended.keys.contains(runner) { gone = true }
            return (how, gone)
        } over: {
            FileManager.default.createFile(atPath: "\(dir)/over", contents: nil)
            say("the run went over its limit of \(limit ?? 0) s, so it is stopped")
        }
        if how == nil, closer.state == .alone { say("what started the run has gone, so it is stopped") }
        let clean = closer.close(how ?? .stop)
        if getppid() != runner { try? FileManager.default.removeItem(atPath: dir) }
        return clean ? 0 : 1
    }
}
