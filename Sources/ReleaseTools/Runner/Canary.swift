import Darwin
import Foundation

/// `make releasekit-canary`: whether this Swift, at -O, still miscompiles each shape the rules in Lint/rules
/// refuse, asked by building and running the program in Lint/Canary for each. A line for each shape:
///
///     canary: tuple shape: fixed|affected|unknown: …
///
/// Exit 0: both answered, fixed or affected. An affected one only warns, on descriptor 3 too when it is
/// open, as bin/package leaves it for a gate. Exit 1: one didn't: it didn't build, crashed, ran out of time
/// or answered anything else, or `swift` on PATH is another compiler than the one asked, so nothing is
/// known, which is never "fixed".
struct Canary {
    var kit: String
    var environment = ProcessInfo.processInfo.environment
    var system = System.real
    var say: (String) -> Void = { put($0 + "\n", to: 1) }
    var warn: (String) -> Void = { put($0 + "\n", to: 2) }

    /// The seconds a compile and a run get: far past the second or so each takes, so only a hang meets one.
    /// Then the seconds one told to stop has before KILL. The kit's tests alone shorten them, under their marker.
    static func limits(_ environment: [String: String]) -> (build: Int, run: Int, grace: Int) {
        func limit(_ name: String, _ usual: Int = 120) -> Int {
            environment["RK_SANDBOX"] == "1" ? environment[name].flatMap(Int.init) ?? usual : usual
        }
        return (limit("RKT_CANARY_BUILD_LIMIT"), limit("RKT_CANARY_RUN_LIMIT"), limit("RKT_CANARY_KILL_GRACE", 5))
    }

    // MARK: - Running one thing for so long

    /// Each of the command's: itself and all under it, by number with when each started. One seen before
    /// that has ended may have left its number to another process, which started at another time.
    static func family(of pid: pid_t, in table: [Proc], seen: [pid_t: UInt64]) -> [pid_t: UInt64] {
        var rows: [pid_t: Proc] = [:]
        for row in table where Signals.number(Int(row.pid)) { rows[row.pid] = row }
        var found = seen.filter { rows[$0.key]?.started == $0.value }
        if let row = rows[pid] { found[pid] = row.started }
        var todo = Array(found.keys) + [pid]
        while let parent = todo.popLast() {
            for row in rows.values where row.parent == parent && found[row.pid] == nil {
                found[row.pid] = row.started
                todo.append(row.pid)
            }
        }
        return found
    }

    enum Ran: Equatable {
        case ended(Int32)
        case outOfTime
        case stopped(Int32)
    }

    private struct Job { var seen: [pid_t: UInt64] = [:] }

    /// SIGNAL to all of it: by the process table as well as the group, since a Swift program's child has a
    /// group of its own. PID is a child not yet waited for, so its number and its group's are its own.
    private func signal(_ signal: Int32, _ pid: pid_t, _ job: inout Job) {
        if let table = system.table() { job.seen = Self.family(of: pid, in: table, seen: job.seen) }
        if Signals.number(Int(pid)), pid != system.ownGroup() { system.send(-pid, signal) }
        for (process, started) in job.seen { Signals.send(signal, to: Proc(pid: process, parent: 0, group: 0, started: started), system) }
    }

    /// Runs WORDS in a group of its own, its output in OUT, and stops it with all it started after SECONDS,
    /// or when told to stop. SIGINT first, on which swiftc ends its frontends, where TERM leaves them
    /// running; KILL 5 s later (`limits`).
    func within(_ seconds: Int, _ words: [String], out: String, events: Events) -> Ran {
        let file = open(out, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        // A stop heard between two of these runs nothing more.
        if let number = events.wait(0).signals.first { return .stopped(number) }
        guard file >= 0 else { return .ended(126) }
        defer { close(file) }
        guard case .success(let pid) = Spawn.start(words, environment: environment, place: .group, out: file) else { return .ended(127) }
        // A process of that number that began since is another's, once this one is waited for.
        let by = system.now()
        events.watch(process: pid)
        var job = Job(), told: Int32?, late = false, killAt: Double?
        let deadline = system.clock() + Double(seconds)
        var status: Int32?
        while status == nil {
            if let ended = Spawn.ended(pid) { status = ended; break }
            if told == nil, system.clock() >= deadline { late = true }
            if (told != nil || late) && killAt == nil {
                // One more look before it is reaped, while what it started is still found under it.
                signal(SIGINT, pid, &job)
                killAt = system.clock() + Double(Self.limits(environment).grace)
            } else if let at = killAt, system.clock() >= at {
                signal(SIGKILL, pid, &job)
                status = Spawn.ended(pid, wait: true)
                break
            }
            if let heard = events.wait(0.05).signals.first, told == nil { told = heard }
        }
        if told != nil || late {
            // What is left of it: its group, and what was seen under it.
            if let table = system.table() { job.seen = Self.family(of: pid, in: table, seen: job.seen) }
            _ = Signals.send(SIGKILL, toGroup: pid, startedBy: by, system)
            for (process, started) in job.seen { Signals.send(SIGKILL, to: Proc(pid: process, parent: 0, group: 0, started: started), system) }
        }
        if let told { return .stopped(told) }
        return late ? .outOfTime : .ended(status ?? 1)
    }

    // MARK: - The two shapes

    private static func version(_ said: String) -> String {
        guard let found = said.range(of: "Swift version [0-9][^\n]*", options: .regularExpression) else { return "" }
        return String(said[found])
    }

    func run() -> Int32 {
        let events = Events()
        events.listen([SIGINT, SIGTERM, SIGHUP])
        var template = Array("\(environment["TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp")/releasekit-canary.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else {
            warn("canary: a temporary folder couldn't be made: \(String(cString: strerror(errno)))")
            return 1
        }
        let folder = String(cString: made)
        func leave() { try? FileManager.default.removeItem(atPath: folder) }
        defer { leave() }
        /// A signal ends the run by it, its folder gone first.
        func stopped(_ number: Int32) -> Int32 {
            leave()
            return end(by: number)
        }
        func text(_ path: String) -> String { (try? Data(contentsOf: URL(fileURLWithPath: path))).map { RawText.decode(Bytes($0)) } ?? "" }
        let limits = Self.limits(environment)
        var answers: [String] = []
        for words in [["xcrun", "swiftc"], ["swift"]] {
            if words == ["swift"], Programs.find("swift", path: environment["PATH"] ?? "/usr/bin:/bin") == nil { break }
            if case .stopped(let number) = within(limits.build, words + ["--version"], out: "\(folder)/said", events: events) { return stopped(number) }
            answers.append(Self.version(text("\(folder)/said")))
        }
        let compiler = answers[0]
        say("canary: \(compiler.isEmpty ? "this Swift" : compiler)")
        // The update helper and an app's own programs build with `swift` from PATH, and a gate's record holds
        // its version: a pass can't speak for one never asked.
        var other = ""
        if answers.count > 1, compiler.isEmpty || answers[1] != compiler {
            other = "the `swift` on PATH is \(answers[1].isEmpty ? "one that says no version" : answers[1]), not the compiler asked"
        }
        var known = true
        func unknown(_ shape: String, _ why: String, _ file: String? = nil) {
            known = false
            say("canary: \(shape) shape: unknown: \(why)")
            if let file { text(file).split(separator: "\n", omittingEmptySubsequences: false).dropLast().forEach { say("    \($0)") } }
        }
        // Each by name, so a program that has gone is never one answer fewer.
        for shape in ["tuple", "var"] {
            let name = "task-\(shape)", source = "\(kit)/Lint/Canary/\(name).swift"
            if !other.isEmpty { unknown(shape, other); continue }
            if !FileManager.default.fileExists(atPath: source) { unknown(shape, "\(source) is missing"); continue }
            let built = "\(folder)/\(name).built", program = "\(folder)/\(name)"
            switch within(limits.build, ["xcrun", "swiftc", "-swift-version", "5", "-O", "-wmo", "-o", program, source], out: built, events: events) {
            case .stopped(let number): return stopped(number)
            case .outOfTime: unknown(shape, "it did not compile within \(limits.build) s", built); continue
            case .ended(let status) where status != 0 || access(program, X_OK) != 0: unknown(shape, "it did not compile", built); continue
            case .ended: break
            }
            let ran = "\(folder)/\(name).ran"
            let status: Int32
            switch within(limits.run, [program], out: ran, events: events) {
            case .stopped(let number): return stopped(number)
            case .outOfTime: unknown(shape, "it did not finish within \(limits.run) s", ran); continue
            case .ended(let ended): status = ended
            }
            // The status and the words must agree: an emptied program exits 0 too.
            guard status == 0 || status == 3 else { unknown(shape, "it exited \(status)", ran); continue }
            let verdict = status == 0 ? "fixed" : "affected"
            guard let answer = text(ran).split(separator: "\n").first(where: { $0.hasPrefix("canary: \(verdict): ") }) else {
                unknown(shape, "it exited \(status) without saying it is \(verdict)", ran)
                continue
            }
            let line = "canary: \(shape) shape: \(answer.dropFirst(8))"
            say(line)
            if verdict == "affected" { put("    \(line)\n", to: 3) }
        }
        guard known else {
            warn("canary: whether this Swift is affected isn't known for every shape, so this is no pass.")
            return 1
        }
        return 0
    }
}
