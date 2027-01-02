import XCTest
@testable import ReleaseTools

/// A made-up system for the runner and the limit: its processes are numbers macOS never hands out, and a
/// signal to one is only written down, so that no case here can reach a real process.
final class Machine {
    var processes: [pid_t: Proc] = [:]
    var sessions: [pid_t: pid_t] = [:]
    var holders: Set<pid_t> = []
    var arguments: [pid_t: [String]] = [:]
    /// Those the system won't tell of.
    var refused: Set<pid_t> = []
    /// Whether the table can be had.
    var table = true
    var sent: [String] = []
    var ownGroup: pid_t = 7_000_001
    var time = 0.0
    var slept = 0.0
    /// What a signal does there, after it is written down.
    var does: (Machine, pid_t, Int32) -> Void = { machine, to, signal in
        guard signal == SIGKILL || signal == SIGTERM else { return }
        for (pid, process) in machine.processes where to > 0 ? pid == to : process.group == -to { machine.processes[pid] = nil }
    }

    static func number(_ n: Int) -> pid_t { pid_t(7_000_000 + n) }
    /// Microseconds, N seconds into the run.
    static func at(_ n: Int) -> UInt64 { 1_800_000_000_000_000 + UInt64(n) * 1_000_000 }

    @discardableResult
    func add(_ n: Int, parent: Int = 1, group: Int? = nil, session: Int = 0, started: Int? = nil, ended: Bool = false,
             name: String = "x", words: [String]? = ["/example/job"]) -> Proc {
        let pid = Self.number(n)
        let process = Proc(pid: pid, parent: parent == 1 ? 1 : Self.number(parent), group: Self.number(group ?? n),
                           started: Self.at(started ?? n), ended: ended, name: name)
        processes[pid] = process
        sessions[pid] = session == 0 ? 0 : Self.number(session)
        arguments[pid] = words
        return process
    }

    static let names = [SIGTERM: "TERM", SIGKILL: "KILL", SIGSTOP: "STOP", SIGCONT: "CONT", SIGINT: "INT"]

    var system: System {
        System(
            table: { self.table ? self.processes.values.sorted { $0.pid < $1.pid } : nil },
            one: { self.refused.contains($0) ? .unknown : self.processes[$0].map { .there($0) } ?? .gone },
            session: { self.sessions[$0] ?? 0 },
            holds: { pid, _, _ in self.holders.contains(pid) },
            arguments: { self.arguments[$0] },
            send: { to, signal in
                self.sent.append("\(Self.names[signal] ?? "\(signal)") \(to)")
                self.does(self, to, signal)
            },
            ownGroup: { self.ownGroup },
            clock: { self.time },
            sleep: { self.time += $0; self.slept += $0 },
            now: { Self.at(1000) })
    }
}
