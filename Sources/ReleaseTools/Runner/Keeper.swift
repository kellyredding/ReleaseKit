import Darwin
import Foundation
import ReleaseSandbox

/// Ends all that a run of ReleaseKit's own tests leaves, however the run ends: by itself, a Ctrl-C, or a
/// KILL of it or of what started it. There is one for each sandbox of test/lib/guard.sh, started in it
/// before any test. That sandbox is the mark by which a process is known for the run's: macOS hands it on
/// to all a process starts, and none can leave it by a new session, a closed file or the end of its parent.
///
/// `test-keep FOLDER RUN [RUNNER]`: the sandbox's folder, the run's first process, and the one whose end
/// ends the run too, where there is one. It says "ready" in FOLDER/told once it looks. Anything in
/// FOLDER/asked says that the run is at its end and waits to hear whether all it left is gone: "clean", or
/// "left". The folder goes with it.
enum Keeper {
    /// The children of RUN that aren't in its sandbox, asked before any test: a shell that became the run had
    /// started them. Nil where the system gives no table.
    static func before(_ run: pid_t, _ system: System) -> [pid_t: UInt64]? {
        let none = FileID(device: 0, inode: 0)
        return system.table().map { table in
            Dictionary(uniqueKeysWithValues: table.filter { $0.parent == run && !system.holds($0.pid, -1, none) }.map { ($0.pid, $0.started) })
        }
    }

    /// What can be asked for by `test-keep`, in the run's own sandbox.
    static func keep(_ words: [String]) -> Int32 {
        for number in [SIGINT, SIGQUIT, SIGTERM, SIGHUP, SIGPIPE] { signal(number, SIG_IGN) }
        // Out of reach of a signal to the run's group, and holding nothing of the run's but where it says things.
        setsid()
        for fd in Int32(3)..<256 { close(fd) }
        var system = System.real
        guard words.count > 1, let run = pid_t(words[1]), Signals.number(Int(run)), case .there(let first) = system.one(run), !first.ended else { return 2 }
        let folder = words[0], runner = words.count > 2 ? pid_t(words[2]) : nil
        system.holds = { pid, _, _ in releasekit_in_sandbox(pid, "\(folder)/mark", "\(folder)/open") == 1 }
        let asked = open("\(folder)/asked", O_RDWR | O_CLOEXEC), told = open("\(folder)/told", O_RDWR | O_CLOEXEC)
        guard asked >= 0, told >= 0 else { return 2 }
        let none = FileID(device: 0, inode: 0)
        guard system.holds(run, -1, none), system.holds(getpid(), -1, none) else {
            put("unable\n", to: told)
            return 2
        }

        guard let before = before(run, system) else {
            put("unable\n", to: told)
            return 2
        }

        let events = Events()
        events.watch(process: run)
        if let runner { events.watch(process: runner) }
        events.watch(input: asked)
        let closer = Closer(who: .init(run: run, runner: first.parent, me: getpid(), origin: first.parent, keeps: true, before: before), mark: (-1, none), spare: [], system: system)
        closer.say = { put("the tests' keeper: \($0)\n", to: 2) }
        closer.sharing = false
        // Short of the 5 s that test-limit gives a run around this one.
        (closer.first, closer.second) = (1, 0.5)
        closer.look()
        put("ready\n", to: told)

        /// Whether the run's first process is there, and what started it still its parent.
        func state() -> (there: Bool, kept: Bool) {
            switch system.one(run) {
            case .there(let now): (now.started == first.started && !now.ended, runner == nil || now.parent == runner)
            case .gone: (false, false)
            case .unknown: (true, true)
            }
        }
        var how: Closer.How?
        // What no sandbox holds, as one that made its own, is known only by its parent, seen while that is there.
        Limit.keep(closer, limit: nil, system: system) { seconds in
            if events.wait(seconds).readable.contains(asked) { how = .ended }
            let now = state()
            return (how, !now.there || !now.kept)
        } over: {}
        if how == nil, state().there { closer.say("what started the run has gone, so it is stopped") }
        if how != nil { closer.who.asking = run }
        let clean = closer.close(how ?? .stop)
        if how != nil { put(clean ? "clean\n" : "left\n", to: told) }
        try? FileManager.default.removeItem(atPath: folder)
        return clean ? 0 : 1
    }
}
