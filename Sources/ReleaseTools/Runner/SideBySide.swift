import Darwin
import Foundation

/// Jobs at once, each in a process group of its own with its output in a log of its own, every failure
/// readable, and one line for the run (README.md, "Running checks side by side").
///
/// A job is a command this starts (`run`), or a shell's own background job that it was handed (`watch`,
/// for scripts/side-by-side.sh, whose jobs are functions only that shell has).
struct SideBySide {
    struct Job {
        var name: String
        var command: [String]
        /// Set over the run's own for this job.
        var environment: [String: String] = [:]
        /// Descriptors of this program's the job is to hold, each under another number.
        var holding: [(from: Int32, to: Int32)] = []
    }

    struct Result: Equatable {
        /// 0 every job passed, 1 one failed, 2 it couldn't run them, 130 interrupted.
        var status: Int32 = 0
        var failed: [String] = []
        /// Those a first failure's stop, or an interrupt's, ended.
        var stopped: [String] = []
        var left: [String] = []
        var passed: [String] = []
        var interrupted: Int32?
    }

    /// The folder of the logs, as it was named.
    var logs: String
    var stopOnFailure = false
    var atOnce = Int.max
    /// Seconds a stopped job's group has after TERM before KILL.
    var grace = 2
    var environment = ProcessInfo.processInfo.environment
    var folder = FileManager.default.currentDirectoryPath
    var system = System.real
    /// To the output: false once it can't be written.
    var say: (String) -> Bool = { put($0, to: 1) }
    var warn: (String) -> Void = { put($0 + "\n", to: 2) }
    /// A stop asked for from elsewhere, by the signal it stands for.
    var asked: () -> Int32? = { nil }
    /// Called once each job handed over is watched, so none ends before how it ended can be heard.
    var watching: () -> Void = {}
    var signals = [SIGINT, SIGTERM, SIGHUP, SIGPIPE]
    var output: Int32? = 1
    /// The process that started this one, whose end ends the run; nil for none.
    var caller: pid_t? = getppid()
    var parent: () -> pid_t = getppid
    /// This program, for the run to start one that stops its jobs should a KILL end this process; nil for
    /// none, as where a limit around the run does.
    var program: String?

    private static let groups = "RK_SIDE_BY_SIDE_GROUPS"

    /// Why these can't be the jobs of a run, or nil.
    static func refusal(logs: String, names: [String], folder: String) -> String? {
        var directory: ObjCBool = false
        let full = logs.hasPrefix("/") ? logs : "\(folder)/\(logs)"
        guard FileManager.default.fileExists(atPath: full, isDirectory: &directory), directory.boolValue else {
            return "side-by-side: the folder for the logs, \(logs), doesn't exist"
        }
        var seen: Set<String> = []
        for name in names {
            if name.isEmpty || name.contains("/") || name == "." || name == ".." { return "side-by-side: \"\(name)\" can't name a job: its log is named after it" }
            if !seen.insert(name).inserted { return "side-by-side: \(name) is named twice; each job runs once" }
        }
        return nil
    }

    /// A grace as it was set: one that is no whole number is said, and 2 holds.
    static func grace(_ set: String?) -> (seconds: Int, said: String?) {
        guard let set else { return (2, nil) }
        if !set.isEmpty, set.count < 10, set.allSatisfy({ $0.isASCII && $0.isNumber }) { return (Int(set)!, nil) }
        return (2, "The stop grace \"\(set)\" isn't a whole number of seconds; giving a stopped job the default 2.")
    }

    /// What an earlier run left beside the logs of these jobs, taken away.
    func clear(_ names: [String]) {
        for name in names { for kind in ["status", "groups"] { unlink(path(name, kind)) } }
    }

    private func path(_ name: String, _ kind: String) -> String {
        let full = logs.hasPrefix("/") ? logs : "\(folder)/\(logs)"
        return "\(full)/\(name).\(kind)"
    }

    // MARK: - Running

    func run(_ jobs: [Job]) -> Result {
        if let refusal = Self.refusal(logs: logs, names: jobs.map(\.name), folder: folder) {
            warn(refusal)
            return Result(status: 2)
        }
        clear(jobs.map(\.name))
        let run = Run(self, jobs.map { Member($0.name, job: $0) })
        if let program, !jobs.isEmpty { run.guardian = Guardian(self, program) }
        defer { run.guardian?.end() }
        return run.go()
    }

    /// Jobs that are running already, each the first process of a group of its own.
    func watch(_ jobs: [(name: String, pid: pid_t)]) -> Result { takeOver(jobs, started: [:]) }

    /// The same, where STARTED says when each did.
    func takeOver(_ jobs: [(name: String, pid: pid_t)], started: [pid_t: UInt64]) -> Result {
        let members = jobs.map { job -> Member in
            let member = Member(job.name, job: nil)
            member.pid = job.pid
            // One that has gone started before now, whenever it did.
            if let at = started[job.pid] { member.started = at } else if case .there(let found) = system.one(job.pid) { member.started = found.started } else { member.started = system.now() }
            member.began = system.clock()
            return member
        }
        return Run(self, members).go()
    }

    /// What stops the jobs of a run that a KILL ended: a process in a group of its own, told of each job as it
    /// starts and as it ends by a pipe that closes with the run. One that can't be started is no reason not to run.
    private final class Guardian {
        private var line: [Int32] = [-1, -1], process: Proc?
        private let system: System

        init(_ run: SideBySide, _ program: String) {
            system = run.system
            guard pipe(&line) == 0 else { return }
            line.forEach(Descriptors.mine)
            _ = fcntl(line[1], F_SETNOSIGPIPE, 1)
            let logs = run.logs.hasPrefix("/") ? run.logs : "\(run.folder)/\(run.logs)"
            // It holds only the run's output, and no lock the run does.
            if case .success(let pid) = Spawn.start([program, "side-by-side-guard", logs, "\(run.grace)"], environment: run.environment, in: run.folder, place: .group,
                                                    also: [(line[0], 212), (1, 1), (2, 2)], alone: true),
               case .there(let found) = system.one(pid) { process = found }
            close(line[0])
        }
        func started(_ name: String, _ pid: pid_t, _ at: UInt64) { put("+\(pid) \(at) \(name)\n", to: line[1]) }
        func over(_ pid: pid_t) { put("-\(pid)\n", to: line[1]) }
        /// Its work is over with the run's. A child not yet waited for, so the number is its own.
        func end() {
            if let process, Signals.send(SIGKILL, to: process, system) { _ = Spawn.ended(process.pid, wait: true) }
            close(line[1])
        }
    }

    /// `side-by-side-guard LOGS GRACE`, reading what Guardian tells it at 212: waits until the run has gone,
    /// which this outlives only where it was killed, then stops the jobs that were running, as an interrupt would.
    static func stand(_ words: [String], _ world: World, system: System = .real) -> Int32 {
        for number in [SIGINT, SIGQUIT, SIGTERM, SIGHUP, SIGPIPE] { signal(number, SIG_IGN) }
        guard words.count == 2, let grace = Int(words[1]) else { return 2 }
        Descriptors.mine(212)
        var text = Bytes(), piece = Bytes(repeating: 0, count: 4096)
        while true {
            let count = read(212, &piece, piece.count)
            if count > 0 { text += piece[0..<count] } else if count == 0 || errno != EINTR { break }
        }
        let jobs = running(RawText.decode(text))
        if jobs.isEmpty { return 0 }
        put("side-by-side: this run has gone, so what it was running is stopped\n", to: 2)
        var run = SideBySide(logs: words[0])
        (run.grace, run.environment, run.folder, run.system, run.signals, run.output, run.caller) = (grace, world.environment, world.folder, system, [], nil, nil)
        run.asked = { SIGHUP }
        let result = run.takeOver(jobs.map { ($0.name, $0.pid) }, started: Dictionary(jobs.map { ($0.pid, $0.at) }) { $1 })
        return result.left.isEmpty ? 0 : 1
    }

    /// The jobs it was told had started and not that they had ended. A line cut short is none.
    static func running(_ text: String) -> [(name: String, pid: pid_t, at: UInt64)] {
        var jobs: [(name: String, pid: pid_t, at: UInt64)] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).dropLast() {
            let words = line.dropFirst().split(separator: " ", maxSplits: 2)
            guard let first = words.first, let pid = pid_t(first), Signals.number(Int(pid)) else { continue }
            if line.first == "-" { jobs.removeAll { $0.pid == pid } }
            if line.first == "+", words.count == 3, let at = UInt64(words[1]) { jobs.append((String(words[2]), pid, at)) }
        }
        return jobs
    }

    private final class Member {
        enum How { case passed, failed, stopped, left }
        let name: String
        let job: Job?
        var pid: pid_t = 0
        var started: UInt64 = 0
        var began = 0.0
        /// How it ended, once it is known.
        var status: Int32?
        var took: String?
        var over = false
        var how: How?
        /// Its group has been found empty, and is never signalled again.
        var empty = false
        var unknown = false

        init(_ name: String, job: Job?) { (self.name, self.job) = (name, job) }
        var running: Bool { pid != 0 && !over }
    }

    private final class Run {
        let run: SideBySide
        let members: [Member]
        let events = Events()
        var began = 0.0
        var closed = false
        var interrupted: Int32?
        var guardian: Guardian?
        let inherited: [String]

        init(_ run: SideBySide, _ members: [Member]) {
            (self.run, self.members) = (run, members)
            inherited = (run.environment[SideBySide.groups] ?? "").split(separator: "\n").map(String.init)
        }

        private var system: System { run.system }

        private func say(_ line: String) {
            if !run.say(line + "\n") { closed = true }
        }

        private func note(_ sign: String, _ pid: pid_t) {
            if sign == "-" { guardian?.over(pid) }
            let line = sign == "+" ? "+\(pid) \(system.now() / 1_000_000)\n" : "-\(pid)\n"
            for file in inherited {
                // Its folder may be gone, with the run that made it.
                let to = open(file, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644)
                guard to >= 0 else { continue }
                put(line, to: to)
                close(to)
            }
        }

        func go() -> Result {
            began = system.clock()
            events.listen(run.signals)
            if let output = run.output { events.watch(output: output) }
            if let caller = run.caller, caller > 1 { events.watch(process: caller) }
            for member in members where member.pid != 0 {
                note("+", member.pid)
                events.watch(process: member.pid)
            }
            run.watching()
            var stopping = false
            while true {
                if let failure = startMore(stopping) {
                    run.warn("side-by-side: \(failure), so every job was stopped")
                    stop()
                    members.filter { $0.over }.forEach { note("-", $0.pid) }
                    return Result(status: 2)
                }
                // A stop asked for is heard before an end is read: what a job wrote by then is still believed.
                heard(Events.Seen())
                if interrupted != nil { return interrupt() }
                for member in members where member.running && !stopping {
                    guard finished(member) else { continue }
                    note("-", member.pid)
                    report(member)
                    if member.how == .failed, run.stopOnFailure, members.contains(where: { !$0.over }) {
                        stopping = true
                        let cut = members.filter { !$0.over }
                        stop()
                        for member in cut.filter({ $0.pid != 0 }) {
                            note("-", member.pid)
                            report(member)
                        }
                        // One never started was stopped with the rest.
                        for member in cut where member.pid == 0 { (member.how, member.over) = (.stopped, true) }
                    }
                }
                if closed, interrupted == nil { interrupted = SIGPIPE }
                if interrupted != nil { return interrupt() }
                if members.allSatisfy(\.over) { break }
                // A job handed over says it is done by a file, which nothing tells of.
                let seen = events.wait(members.contains { $0.running && $0.job == nil } ? 0.1 : 0.25)
                heard(seen)
                if interrupted != nil { return interrupt() }
            }
            // One that came during a first failure's stop, or as the last job ended.
            heard(events.wait(0))
            if interrupted != nil { return interrupt() }
            return summary()
        }

        private func heard(_ seen: Events.Seen) {
            if interrupted == nil {
                if let signal = seen.signals.first ?? run.asked() { interrupted = signal }
                else if seen.closedOutput { interrupted = SIGPIPE }
                // Asked as well, since no event comes for one that had gone before it was watched.
                else if let caller = run.caller, caller > 1, seen.ended.keys.contains(caller) || run.parent() != caller { interrupted = SIGHUP }
            }
            for (pid, status) in seen.ended {
                for member in members where member.pid == pid && member.job == nil && member.status == nil { member.status = status }
            }
        }

        private func startMore(_ stopping: Bool) -> String? {
            var running = members.filter(\.running).count
            for member in members where !stopping && interrupted == nil && member.pid == 0 && !member.over && running < max(run.atOnce, 1) {
                guard let job = member.job else { continue }
                let log = open(run.path(job.name, "log"), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o644)
                guard log >= 0 else { return "\(job.name)'s log can't be written: \(String(cString: strerror(errno)))" }
                defer { close(log) }
                var environment = run.environment.merging(job.environment) { $1 }
                environment[SideBySide.groups] = (inherited + [run.path(job.name, "groups")]).joined(separator: "\n")
                switch Spawn.start(job.command, environment: environment, in: run.folder, place: .group, out: log, also: job.holding) {
                case .failure(let failure): return "\(job.name) couldn't be started (\(failure.words))"
                case .success(let pid):
                    member.pid = pid
                    member.began = system.clock()
                    if case .there(let found) = system.one(pid) { member.started = found.started } else { member.started = system.now() }
                    guardian?.started(job.name, pid, member.started)
                    note("+", pid)
                    events.watch(process: pid)
                    running += 1
                }
            }
            return nil
        }

        /// What the job wrote beside its log: its status, and its seconds.
        private func written(_ member: Member) -> (Int32, String?)? {
            guard let text = try? String(contentsOfFile: run.path(member.name, "status"), encoding: .utf8) else { return nil }
            let words = text.split { $0 == " " || $0 == "\n" }.map(String.init)
            guard let first = words.first, let status = Int32(first) else { return nil }
            return (status, words.count > 1 ? words[1] : nil)
        }

        /// Whether the job has ended, noting how: what it wrote counts before what ended its shell.
        private func finished(_ member: Member) -> Bool {
            if member.job != nil {
                guard let status = Spawn.ended(member.pid) else { return false }
                member.status = status
                member.took = "\(Int(system.clock() - member.began))"
                try? "\(status) \(member.took!)\n".write(toFile: run.path(member.name, "status"), atomically: false, encoding: .utf8)
            } else if let (status, took) = written(member) {
                (member.status, member.took) = (status, took)
            } else {
                if member.status == nil {
                    switch system.one(member.pid) {
                    case .there(let found) where found.started == member.started && !found.ended: return false
                    case .unknown: return false
                    default: break
                    }
                }
                // It may have written as it ended.
                if let (status, took) = written(member) { (member.status, member.took) = (status, took) }
            }
            member.over = true
            member.how = member.status == 0 ? .passed : .failed
            return true
        }

        private func report(_ member: Member) {
            let took = member.took ?? "\(Int(system.clock() - began))"
            switch member.how {
            case .passed: say("    \(member.name) passed in \(took) s")
            case .failed: say("    \(member.name) FAILED in \(took) s (exit \(member.status.map(String.init) ?? "?"))")
            case .left: say("    \(member.name) left running after \(Int(system.clock() - began)) s")
            default: say("    \(member.name) stopped after \(Int(system.clock() - began)) s")
            }
        }

        // MARK: Stopping

        private func members(of group: pid_t) -> Bool {
            guard let table = system.table() else { return true }
            return table.contains { $0.group == group && !$0.ended }
        }

        private func signal(_ signal: Int32, _ member: Member) {
            guard !member.empty else { return }
            switch Signals.send(signal, toGroup: member.pid, startedBy: member.started, system) {
            case .sent: break
            case .stranger: member.empty = true
            case .unknown: member.unknown = true
            }
        }

        /// TERM to the group of each job still running, KILL to any still there once the grace is up, and then
        /// to those of the runs nested in them. A job that had ended before is called by its own status.
        private func stop() {
            let cut = members.filter { $0.running }
            // Asked before any is told to stop: a later 0 is the stop's doing.
            for member in cut { _ = finished(member) }
            let until = system.clock() + Double(run.grace)
            cut.forEach { signal(SIGTERM, $0) }
            while system.clock() < until {
                for member in cut where !member.empty && !members(of: member.pid) { member.empty = true }
                if cut.allSatisfy({ $0.empty }) { break }
                // The caller's own may be heard again here, and starts nothing over.
                heard(events.wait(0))
                system.sleep(0.05)
            }
            // The jobs first: one that ignores TERM could start another once the notes were read.
            cut.forEach { signal(SIGKILL, $0) }
            killNested(cut)
            let reaped = system.clock() + 1
            for member in cut where !member.over {
                while !gone(member), system.clock() < reaped { system.sleep(0.01) }
                member.over = true
                member.how = !gone(member) || (member.unknown && members(of: member.pid)) ? .left : .stopped
            }
            let left = cut.filter { $0.how == .left }.map(\.name)
            if !left.isEmpty { run.warn("side-by-side: left running, as it couldn't safely send them KILL: \(left.joined(separator: ", "))") }
        }

        private func gone(_ member: Member) -> Bool {
            if member.job != nil {
                if member.status == nil { member.status = Spawn.ended(member.pid) }
                return member.status != nil
            }
            switch system.one(member.pid) {
            case .there(let found): return found.started != member.started || found.ended
            case .gone: return true
            case .unknown: return false
            }
        }

        private func killNested(_ cut: [Member]) {
            var unknown: [String] = []
            for member in cut {
                guard let text = try? String(contentsOfFile: run.path(member.name, "groups"), encoding: .utf8) else { continue }
                for noted in SideBySide.noted(text) {
                    guard let at = noted.at else { continue }
                    if Signals.send(SIGKILL, toGroup: noted.group, startedBy: at * 1_000_000 + 999_999, system) == .unknown { unknown.append(member.name) }
                }
            }
            if !unknown.isEmpty {
                run.warn("side-by-side: couldn't ask the system about the jobs of runs nested in \(Array(Set(unknown)).sorted().joined(separator: ", ")), so KILL was sent to none of those it couldn't")
            }
        }

        // MARK: Ending

        private func interrupt() -> Result {
            let signal = interrupted!
            let cut = members.filter { !$0.over && $0.pid != 0 }
            stop()
            cut.forEach { note("-", $0.pid) }
            var result = Result(status: 130, interrupted: signal)
            result.stopped = cut.filter { $0.how == .stopped }.map(\.name)
            result.left = cut.filter { $0.how == .left }.map(\.name)
            var line = "Interrupted"
            if !result.stopped.isEmpty { line += ": stopped \(result.stopped.joined(separator: ", "))" }
            if !result.left.isEmpty { line += "; left running: \(result.left.joined(separator: ", "))" }
            say("")
            say("\(line). Logs: \(run.logs)")
            return result
        }

        private func summary() -> Result {
            var result = Result()
            result.failed = members.filter { $0.how == .failed }.map(\.name)
            result.stopped = members.filter { $0.how == .stopped }.map(\.name)
            result.left = members.filter { $0.how == .left }.map(\.name)
            result.passed = members.filter { $0.how == .passed }.map(\.name)
            let took = Int(system.clock() - began)
            let jobs = members.count == 1 ? "1 job" : "\(members.count) jobs"
            if result.failed.isEmpty {
                say("\(jobs) passed side by side in \(took) s")
            } else {
                result.status = 1
                for name in result.failed {
                    let log = run.path(name, "log"), bytes = Bytes((try? Data(contentsOf: URL(fileURLWithPath: log))) ?? Data())
                    if !run.say(SideBySide.shown(name, "\(run.logs)/\(name).log", bytes)) { closed = true }
                    if let said = MetalMoved.said(bytes, folder: run.folder, environment: run.environment) { _ = run.say(said) }
                }
                say("")
                var line = "\(result.failed.count) of \(jobs) failed side by side in \(took) s: \(result.failed.joined(separator: ", "))"
                if !result.stopped.isEmpty { line += "; stopped: \(result.stopped.joined(separator: ", "))" }
                if !result.left.isEmpty { line += "; left running: \(result.left.joined(separator: ", "))" }
                say("\(line). Logs: \(run.logs)")
            }
            if closed { result.interrupted = SIGPIPE }
            return result
        }
    }

    // MARK: - What it reads

    /// The groups a run nested in a job noted as started and not as ended, each with the second it was
    /// noted at, in the order first noted. A line of any other shape is none.
    static func noted(_ text: String) -> [(group: pid_t, at: UInt64?)] {
        var order: [pid_t] = [], noted: [pid_t: UInt64?] = [:]
        for line in text.split(separator: "\n") {
            guard let sign = line.first, sign == "+" || sign == "-" else { continue }
            let words = line.dropFirst().split(separator: " ", omittingEmptySubsequences: false)
            func digits(_ word: Substring) -> Bool { !word.isEmpty && word.allSatisfy { $0.isASCII && $0.isNumber } }
            guard words.count <= 2, let first = words.first, digits(first), first.first != "0", first.count <= 9, words.count == 1 || digits(words[1]) else { continue }
            let group = pid_t(first)!
            if sign == "-" { noted[group] = nil; continue }
            if noted[group] == nil { order.append(group) }
            noted[group] = .some(words.count == 2 ? UInt64(words[1]) : nil)
        }
        return order.compactMap { group in noted.removeValue(forKey: group).map { (group, $0) } }
    }

    /// A failed job's log: all of it at 200 lines or fewer; otherwise its FAIL and error: lines, up to 60,
    /// its last 60 lines and where the rest is, since a tail alone can hide an early failure.
    static func shown(_ name: String, _ log: String, _ bytes: Bytes) -> String {
        var lines: [ArraySlice<UInt8>] = []
        bytes[...].eachLine { lines.append($0) }
        let count = lines.count == 1 ? "1 line" : "\(lines.count) lines"
        if lines.count <= 200 { return "\n--- \(name) failed; its log, \(count), \(log):\n" + RawText.decode(bytes) }
        var said = "\n--- \(name) failed; its log has \(count), \(log). Its FAIL and error: lines:\n"
        let fail = Array("FAIL".utf8), error = Array("error:".utf8)
        func holds(_ line: ArraySlice<UInt8>, _ word: [UInt8]) -> Bool {
            line.count >= word.count && line.indices.dropLast(word.count - 1).contains { line[$0..<$0 + word.count].elementsEqual(word) }
        }
        let found = lines.enumerated().filter { holds($0.element, fail) || holds($0.element, error) }
        if found.isEmpty { said += "    (none)\n" }
        for (index, line) in found.prefix(60) { said += "\(index + 1):\(RawText.decode(Array(line)))\n" }
        if found.count > 60 { said += "    ... and \(found.count - 60) more\n" }
        said += "--- the last 60 lines of \(name)'s log:\n"
        for line in lines.suffix(60) { said += RawText.decode(Array(line)) + "\n" }
        return said
    }
}
