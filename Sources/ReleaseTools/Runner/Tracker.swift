import Darwin

/// Whose each process is. One is a run's, and may be ended, only by one of these, each asked of the system
/// again at every look:
///
///   its session  was begun by COMMAND, which has one of its own, or by one of COMMAND's: a process is put
///                in one by its parent alone, and can leave it only for a new one
///   the mark     it holds a file that only COMMAND was given, open under the same number: kept through a
///                changed environment, a new group or session, and the death of its parents
///   its parent   is COMMAND's, and it started no earlier than that parent and than COMMAND: for a daemon,
///                which closes the mark and begins a session of its own, so that nothing else tells
///   its group    was started by one of COMMAND's, and one is still in it
///   a look       found it so before, and it is the same process: its number and when it started
///
/// So what it can't reach is a process that closed the mark, began a session of its own and lost its parent,
/// all between two looks; what COMMAND asked another program to start; and another user's. What it can't
/// tell it leaves running, and says so.
struct Tracked: Codable, Equatable {
    /// Each of the run's, by number, with when it started.
    var seen: [pid_t: UInt64] = [:]
    /// Groups one of the run's started, one of them in it at the last look.
    var led: Set<pid_t> = []
    /// Sessions begun by the run's, each with when what began it started, 0 where that isn't known.
    var begun: [pid_t: UInt64] = [:]
    /// What started the runner, each with when it did: nil until the first look.
    var above: [pid_t: UInt64]?
    var unsure: [pid_t: UInt64] = [:]
    var since: UInt64 = 0
    /// The run and its session have gone, and their number is never taken for the run's again.
    var over = false
}

enum Tracker {
    enum State: Equatable { case here, alone, gone }

    struct Look: Equatable {
        /// The run's and not ended, in the table's order.
        var found: [Proc]
        /// Those it can't tell, not ended.
        var unsure: [Proc]
        var state: State
        var kept: Tracked
        /// What it couldn't tell of what started the run, to be said.
        var round = false
    }

    struct Who {
        /// The run's first process; nil before there is one.
        var run: pid_t?
        /// Who started the run, and watches it.
        var runner: pid_t
        /// Who is looking.
        var me: pid_t
        /// The runner's parent as the run began.
        var origin: pid_t
        /// The run started the one looking, which finds out for itself when the run is over (Keeper).
        var keeps = false
        /// The run's children from before its number was the run's, each with when it started: none of its own.
        var before: [pid_t: UInt64] = [:]
        /// One of the run's that waits to be told what it left, so is none of that itself.
        var asking: pid_t?
        /// The run where whoever started it, a shell with its pipeline say, may have put others in its group and
        /// its session: neither proves a thing then. The runner of any other run gives it a session of its own.
        var shared: pid_t? { keeps ? run : nil }
    }

    /// One look. HELD is who was seen holding the mark, each with when it started. Nil where the table has no
    /// row for the one looking, or the run's number is no number: what the last look kept then stays.
    static func look(table: [Proc], session: (pid_t) -> pid_t, held: [pid_t: UInt64], who: Who, kept: Tracked) -> Look? {
        if let run = who.run, !Signals.number(Int(run)) { return nil }
        var rows: [pid_t: Proc] = [:]
        for row in table where row.pid >= 0 { rows[row.pid] = row }
        guard rows[who.me] != nil else { return nil }
        let order = table.map(\.pid)
        var sessions: [pid_t: pid_t] = [:]
        for pid in order { sessions[pid] = session(pid) }

        var begun = kept.begun
        if let run = who.run, !kept.over, rows[run] == nil || rows[run]!.parent == who.runner {
            if begun[run] == nil { begun[run] = rows[run]?.started ?? 0 }
        }
        // macOS hands a number out again only once its session and the process that had it have gone.
        for (number, at) in begun where rows[number].map({ $0.started != at }) ?? false { begun[number] = nil }
        var since = kept.since
        // A run over before the first look has no start to go by, but the runner, which began it, does.
        if since == 0 { since = who.run.flatMap { begun[$0] } ?? 0 }
        if since == 0 { since = rows[who.runner]?.started ?? 0 }

        var ours: Set<pid_t> = [], shared: Set<pid_t> = [], led = kept.led, unsure = kept.unsure, more = false
        func take(_ pid: pid_t) {
            let row = rows[pid]!
            ours.insert(pid)
            if row.group == pid, pid != who.shared { led.insert(pid) }
            if led.contains(row.group) { shared.insert(row.group) }
            if sessions[pid] == pid { begun[pid] = row.started }
            more = true
        }
        /// By its parent alone, for the sake of daemons. A table can name a wrong parent, so it is taken only
        /// when it started no earlier than that parent and than the run.
        func byParent(_ row: Proc) -> Bool {
            guard let above = rows[row.parent], since != 0, row.started != 0, above.started != 0 else { return false }
            return row.started >= above.started && row.started >= since
        }
        let others = order.filter { $0 != who.me && $0 != who.runner && $0 > 1 && who.before[$0] != rows[$0]!.started }
        for pid in others {
            let row = rows[pid]!
            let first = pid == who.run && row.parent == who.runner && begun[pid] != nil
            if kept.seen[pid] == row.started || held[pid] == row.started || first { take(pid) }
        }
        repeat {
            more = false
            for pid in others where !ours.contains(pid) {
                let row = rows[pid]!, session = sessions[pid] ?? 0
                if shared.contains(row.group) || (session > 1 && session != who.shared && begun[session] != nil) {
                    take(pid)
                } else if ours.contains(row.parent) {
                    // Older than its parent or the run, as it is too once the clock was set back.
                    if byParent(row) { take(pid) } else { unsure[pid] = row.started }
                }
            }
        } while more

        var next = Tracked(led: shared, since: since)
        var used: Set<pid_t> = [], found: [Proc] = [], doubted: [Proc] = []
        for pid in order where ours.contains(pid) {
            let row = rows[pid]!
            used.insert(sessions[pid] ?? 0)
            next.seen[pid] = row.started
            if !row.ended, pid != who.asking { found.append(row) }
        }
        for pid in others where !ours.contains(pid) && unsure[pid] == rows[pid]!.started {
            next.unsure[pid] = rows[pid]!.started
            if !rows[pid]!.ended { doubted.append(rows[pid]!) }
        }
        // One that nothing is in any more is forgotten: its number can come again.
        next.begun = begun.filter { used.contains($0.key) }
        next.over = kept.over || who.run.map { !ours.contains($0) && !used.contains($0) } ?? false

        var round = false
        var above = kept.above
        if above == nil {
            var path: [pid_t] = [], top = 0, passed: Set<pid_t> = []
            var pid = rows[who.runner]?.parent ?? 0
            while pid > 1, let row = rows[pid], !passed.contains(pid) {
                passed.insert(pid)
                path.append(pid)
                if ["make", "gmake", "gnumake"].contains(row.name) { top = path.count }
                pid = row.parent
            }
            // Parents that go round say nothing of what started it.
            if passed.contains(pid) { path = []; round = true }
            if top == 0, !path.isEmpty { top = 1 }
            above = Dictionary(uniqueKeysWithValues: path.prefix(round ? 0 : top).map { ($0, rows[$0]!.started) })
        }
        next.above = above
        let parent = rows[who.runner]?.parent
        var alone = parent != who.origin && parent != who.runner
        for (pid, at) in above ?? [:] where rows[pid]?.started != at { alone = true }
        let gone = who.me != who.runner && rows[who.me]!.parent != who.runner
        return Look(found: found, unsure: doubted, state: who.keeps ? .here : gone ? .gone : alone ? .alone : .here, kept: next, round: round)
    }

    // MARK: - What is ended, and what is asked about again

    struct Parts: Equatable {
        var end: [Proc] = []
        /// To be spared.
        var left: [Proc] = []
        /// One whose command line the system doesn't give may be a daemon to spare, and so may what it
        /// started: neither is ended, but asked about again at the next look.
        var unread: [Proc] = []
    }

    /// Parts FOUND by each one's command line. Of a line, which may hold a secret, only a name is ever kept.
    /// RUN, the command itself, is never one to spare, whatever its words name: all it started would be too, and
    /// nothing would hold it to its limit.
    static func parts(_ found: [Proc], run: pid_t? = nil, arguments: (pid_t) -> [String]?, spare: [String]) -> (parts: Parts, names: [pid_t: String]) {
        var spared: Set<pid_t> = [], unsure: Set<pid_t> = [], names: [pid_t: String] = [:]
        for process in found {
            guard let words = arguments(process.pid), !words.isEmpty, !words[0].isEmpty else { continue }
            let line = words.joined(separator: " ")
            if process.pid != run, spare.contains(where: { !$0.isEmpty && line.contains($0) }) { spared.insert(process.pid) }
            names[process.pid] = name(words)
        }
        /// Each with a parent in the set is in it too.
        func spread(_ set: inout Set<pid_t>, apart: Set<pid_t>) {
            var more = true
            while more {
                more = false
                for process in found where !set.contains(process.pid) && !apart.contains(process.pid) && set.contains(process.parent) {
                    set.insert(process.pid)
                    more = true
                }
            }
        }
        spread(&spared, apart: [])
        for process in found where names[process.pid] == nil && !spared.contains(process.pid) { unsure.insert(process.pid) }
        spread(&unsure, apart: spared)
        var parts = Parts()
        for process in found {
            if spared.contains(process.pid) { parts.left.append(process) }
            else if unsure.contains(process.pid) { parts.unread.append(process) }
            else { parts.end.append(process) }
        }
        return (parts, names)
    }

    /// A program by its name, and for one that runs a script or a target, which.
    static func name(_ words: [String]) -> String {
        let name = String(words[0].split(separator: "/").last ?? "")
        let runs = ["sh", "bash", "zsh", "dash", "make", "gnumake", "node", "perl", "ruby"].contains(name)
            || (name.lowercased().hasPrefix("python") && name.dropFirst(6).allSatisfy { $0.isNumber || $0 == "." })
        guard runs, words.count > 1, !words[1].isEmpty, !words[1].hasPrefix("-"), !words[1].contains("=") else { return clean(name) }
        return clean("\(name) \(words[1])")
    }

    /// A line break or a tab in a name would break the line it is listed on.
    private static func clean(_ name: String) -> String { String(name.map { $0.isNewline || $0 == "\t" ? " " : $0 }) }

    /// For how long, as ps says it: [[days-]hours:]minutes:seconds.
    static func elapsed(_ seconds: Int) -> String {
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        let days = seconds / 86400, hours = seconds / 3600 % 24
        let rest = "\(two(seconds / 60 % 60)):\(two(seconds % 60))"
        if days > 0 { return "\(two(days))-\(two(hours)):\(rest)" }
        return hours > 0 ? "\(two(hours)):\(rest)" : rest
    }
}
