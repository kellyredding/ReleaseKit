import Darwin
import Foundation

/// Looks for what is a run's, and ends it: every signal to one it saw, asked about again right before.
final class Closer {
    struct Saved: Codable {
        var tracked = Tracked()
        var found: [Proc] = []
        /// Held still by a STOP, so that whoever takes over lets them go on.
        var held: [Proc] = []
        var run: pid_t?
    }

    enum How { case stop, ended }

    var who: Tracker.Who
    let system: System
    /// The mark: the descriptor it is held under, and the file.
    let mark: (fd: Int32, file: FileID)
    var spare: [String]
    /// Whether other work may share a daemon the run started, which is then spared.
    var sharing = true
    var running: String?
    /// Where what one look hands the next is kept, for whoever takes over.
    var save: (Saved) -> Void = { _ in }
    var say: (String) -> Void = { put("test-limit: \($0)\n", to: 2) }
    var first = 5.0
    var second = 1.0

    static let always = ["fork-server server", "fsmonitor--daemon"]
    static let whenEnded = ["org.gradle.launcher.daemon.bootstrap.GradleDaemon", "org.jetbrains.kotlin.daemon.KotlinCompileDaemon"]

    private(set) var state = Tracker.State.here
    private(set) var found: [Proc] = []
    private var unsure: [Proc] = []
    private var kept = Tracked()
    private var parts = Tracker.Parts()
    private var names: [pid_t: String] = [:]
    private var blind = false
    /// None that held the mark as a sweep began had gone by its end, having started another meanwhile, say.
    private var settled = true
    private var held: [Proc] = []
    private var how = How.stop

    init(who: Tracker.Who, mark: (fd: Int32, file: FileID), spare: [String], system: System) {
        (self.who, self.mark, self.spare, self.system) = (who, mark, spare, system)
    }

    /// The run's number only where it was saved: a guard may be gone before it was told of one.
    func take(over saved: Saved) {
        (kept, found, held, who.run) = (saved.tracked, saved.found, saved.held, saved.run ?? who.run)
    }

    private func keep() { save(Saved(tracked: kept, found: found, held: held, run: who.run)) }

    /// False when the system gave no table: what the last look found stays as it is.
    @discardableResult
    func look(held marked: [pid_t: UInt64] = [:]) -> Bool {
        guard let table = system.table(), let look = Tracker.look(table: table, session: system.session, held: marked, who: who, kept: kept) else { return false }
        if look.round { say("the parents above this run go round, so nothing tells what started it, and the end of that may not stop it") }
        (kept, found, unsure, state) = (look.kept, look.found, look.unsure, look.state)
        keep()
        return true
    }

    private func part() {
        let shared = sharing ? Self.always + (how == .ended ? Self.whenEnded : []) : []
        (parts, names) = Tracker.parts(found, run: who.run, arguments: system.arguments, spare: spare + shared)
        // With none to spare, a command line that can't be read hides none.
        if !sharing { (parts.end, parts.unread) = (parts.end + parts.unread, []) }
    }

    /// A look that asks who holds the mark as well. One that holds it is taken only when it was the same
    /// process before the asking and after.
    func sweep() {
        blind = false
        var marked: [pid_t: UInt64] = [:]
        if let table = system.table() {
            for process in table where process.pid > 1 && !process.ended && system.holds(process.pid, mark.fd, mark.file) {
                if case .there(let now) = system.one(process.pid), now.started == process.started { marked[process.pid] = process.started }
            }
        } else {
            blind = true
        }
        // The one looking holds it too: an answer without it is no answer.
        if marked[who.me] == nil { blind = true }
        if !look(held: marked) { blind = true }
        settled = marked.allSatisfy { pid, started in
            [who.me, who.runner, who.asking].contains(pid) || found.contains { $0.pid == pid && $0.started == started }
        }
        part()
    }

    private var any: Bool { !parts.end.isEmpty || !parts.unread.isEmpty }

    private func signal(_ signal: Int32, _ processes: [Proc]) {
        processes.forEach { Signals.send(signal, to: $0, system) }
    }

    private func untilNone(_ seconds: Double) {
        let end = system.clock() + seconds
        var count = 0
        while true {
            if look() {
                part()
                if !any { return }
            }
            count += 1
            if count >= Int(seconds * 5) || system.clock() > end { return }
            system.sleep(0.2)
        }
    }

    /// KILL to all that is left, each held still first, so none starts another unseen as its parent goes; then
    /// again, until a sweep finds none. One held that a later look no longer says to end goes on.
    private func killAll() -> Bool {
        defer { release() }
        for _ in 0..<10 {
            sweep()
            if !any, settled { return true }
            var last: Set<pid_t> = [], count = 0
            while Set(parts.end.map(\.pid)) != last, count < 20 {
                last = Set(parts.end.map(\.pid))
                held += parts.end.filter { process in !held.contains { $0.pid == process.pid && $0.started == process.started } }
                keep()
                signal(SIGSTOP, parts.end)
                if look() { part() }
                count += 1
            }
            release()
            signal(SIGKILL, parts.end)
            system.sleep(0.1)
        }
        sweep()
        return !any
    }

    /// Nothing stays suspended: each held that isn't to be ended goes on.
    private func release() {
        let ending = Set(parts.end.map(\.pid))
        signal(SIGCONT, held.filter { !ending.contains($0.pid) })
        held.removeAll { !ending.contains($0.pid) }
        keep()
    }

    /// Ends all that is the run's: on a stop, a TERM to the command's own group, as a Ctrl-C would reach it,
    /// and time to stop the rest in its own way; then a TERM to each one left outside that group; then KILL.
    /// Ended by itself, what is still ending gets a moment, and what stays is named. False when something is
    /// left that it couldn't end, or couldn't tell whether to.
    @discardableResult
    func close(_ how: How) -> Bool {
        var clean = true, told: pid_t?
        self.how = how
        sweep()
        if how == .stop, let running { try? listed(parts.end).write(toFile: running, atomically: false, encoding: .utf8) }
        if how == .stop, let run = who.run, found.contains(where: { $0.group == run }) {
            // One that ended since the look has no command line either, and the next look drops it.
            for _ in 0..<3 where !parts.unread.isEmpty { if look() { part() } }
            let ending = Set(parts.end.map(\.pid))
            let group = found.filter { $0.group == run }
            // One that others may be in is never signalled whole.
            if who.shared == nil, group.allSatisfy({ ending.contains($0.pid) }) {
                Signals.send(SIGTERM, toGroup: run, holding: group, system)
            } else {
                signal(SIGTERM, group.filter { ending.contains($0.pid) })
            }
            told = run
            untilNone(first)
        } else if any {
            untilNone(1)
        }
        sweep()
        if any || !settled {
            if how == .ended, !parts.end.isEmpty { say("the run ended and left these running, so they are ended now: \(named(parts.end))") }
            signal(SIGTERM, parts.end.filter { $0.group != told })
            untilNone(second)
            if !killAll() { clean = false }
        }
        release()
        if !parts.end.isEmpty { say("couldn't end: \(named(parts.end))") }
        if !parts.unread.isEmpty {
            say("left running, as the system didn't say whether other work may share it: \(briefly(parts.unread))")
            clean = false
        }
        if !unsure.isEmpty {
            say("left running, as it couldn't tell whether it is the run's: \(briefly(unsure))")
            clean = false
        }
        if !parts.left.isEmpty { say("left running, as other work may share it: \(named(parts.left))") }
        if blind {
            say("couldn't ask the system which processes are the run's, so some may be left running")
            clean = false
        }
        return clean
    }

    // MARK: - What is said of them

    private func seconds(_ process: Proc) -> Int {
        let now = system.now()
        return now > process.started ? Int((now - process.started) / 1_000_000) : 0
    }

    /// The longest running first.
    private func ordered(_ processes: [Proc]) -> [Proc] {
        processes.sorted { let (a, b) = (seconds($0), seconds($1)); return a == b ? $0.pid < $1.pid : a > b }
    }

    /// A line each: its number, its parent's, for how long and its name, tabs between.
    private func listed(_ processes: [Proc]) -> String {
        ordered(processes).map { "\($0.pid)\t\($0.parent)\t\(Tracker.elapsed(seconds($0)))\t\(names[$0.pid] ?? $0.name)\n" }.joined()
    }

    private func named(_ processes: [Proc]) -> String {
        ordered(processes).map { "\(names[$0.pid] ?? $0.name) (pid \($0.pid))" }.joined(separator: ", ")
    }

    /// Those with no command line to name them by.
    private func briefly(_ processes: [Proc]) -> String {
        processes.map { $0.name.isEmpty ? "(pid \($0.pid))" : "\($0.name) (pid \($0.pid))" }.joined(separator: ", ")
    }
}
