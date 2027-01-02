import TestGuard
import XCTest
@testable import ReleaseTools

/// That a run of ReleaseKit's tests leaves nothing running, however it is cut off: real runs of a spec and of
/// the native tests, each in a sandbox and with a keeper of its own (test/lib/guard.sh, Keeper), and of the
/// whole check over a stand-in swift. Each run starts the same three, which no signal but KILL ends: one that
/// ignores it, one waiting on a pipe, and one that has no parent, a session of its own and no file open.
final class KeeperTests: KitTestCase {
    private static let bash = Programs.find("bash", path: Repo.path)!
    private static let shapes = ["deaf": 2, "pipe": 1, "detached": 2]
    private var runs: String { "\(Self.root)/test/fixtures/test-limit/runs.pl" }

    /// A case that failed leaves its shapes, which noted themselves, for this to end.
    override func tearDown() {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
            for pid in noted(name) { if case .there(let process) = System.real.one(pid) { Signals.send(SIGKILL, to: process, .real) } }
        }
        super.tearDown()
    }

    // MARK: - A run

    private enum Ends: String { case passes, fails, hangs }

    private func noted(_ name: String, _ shape: String? = nil) -> [pid_t] {
        let shapes = shape.map { [$0] } ?? (try? FileManager.default.contentsOfDirectory(atPath: "\(folder)/\(name)/pids")) ?? []
        return shapes.flatMap { pids("\(name)/pids/\($0)") }
    }
    private func alive(_ pids: [pid_t]) -> [pid_t] {
        pids.filter { if case .there(let found) = System.real.one($0) { return !found.ended }; return false }
    }
    private func until(_ what: String, seconds: Double = 60, line: UInt = #line, _ so: () -> Bool) {
        let end = System.real.clock() + seconds
        while !so() {
            if System.real.clock() > end { return XCTFail("never: \(what)", line: line) }
            usleep(20_000)
        }
    }
    private func words(of name: String) -> String { read("\(name).out") + read("\(name).err") }

    /// What a run NAME is started with: a folder of its own, and the sandbox it is made inside.
    private func given(_ name: String, _ ends: Ends, keeper: String = KitTestCase.built) throws -> [String: String] {
        let files = FileManager.default
        for made in ["pids", "tmp"] { try files.createDirectory(atPath: "\(folder)/\(name)/\(made)", withIntermediateDirectories: true) }
        return ["RKT_CASE": "\(folder)/\(name)", "TMPDIR": "\(folder)/\(name)/tmp", "RKT_ENDS": ends.rawValue,
                "RKT_GUARD_AROUND": TestGuard.folder, "RKT_GUARD_KEEPER": keeper]
    }

    /// A spec as one run by hand is, which ends as RKT_ENDS says once all three are there.
    private func spec() throws -> String {
        let path = try write("\(folder)/made-spec", """
        #!/usr/bin/env bash
        set -euo pipefail
        rkt_tmp="$(mktemp -d "${TMPDIR:-/tmp}/releasekit-made-spec.XXXXXX")"
        . '\(Self.root)/test/lib/helpers.sh'
        trap 'rm -rf "${rkt_tmp:?}"; rkt_exit_guard' EXIT
        for shape in deaf pipe detached; do /usr/bin/perl '\(runs)' "$shape" "$shape" & done
        lines() { [ "$(cat "$RKT_CASE"/pids/* 2>/dev/null | wc -l)" -ge 5 ]; }
        rkt_await lines
        # Said by a program it waits for: MEASURED (bash 5.3), a Ctrl-C that comes just before a wait is lost.
        [ "$RKT_ENDS" != hangs ] || /bin/sh -c 'echo "$PPID" >"$RKT_CASE/up"; exec sleep 300'
        echo "$$" >"$RKT_CASE/up"
        [ "$RKT_ENDS" = passes ]
        """)
        chmod(path, 0o755)
        return path
    }

    /// The native tests' process, started in a sandbox made for it: the one test of this class that starts
    /// the three.
    private func native() throws -> String {
        try write("\(folder)/native", """
        . '\(Self.root)/test/lib/guard.sh'
        rkt_guard_become '\(CommandLine.arguments[0])' -XCTest ReleaseToolsTests.KeeperTests/testWhatANativeRunStarts '\(Bundle(for: Self.self).bundlePath)'
        """)
    }

    /// Nothing but in a run that a case here starts.
    func testWhatANativeRunStarts() throws {
        let given = ProcessInfo.processInfo.environment
        guard let around = given["RKT_CASE"], let ends = given["RKT_ENDS"].flatMap(Ends.init) else { return }
        for shape in Self.shapes.keys {
            guard case .success = Spawn.start(["/usr/bin/perl", runs, shape, shape], environment: ["RKT_CASE": around], place: .here) else { return XCTFail(shape) }
        }
        func all() -> Bool { Self.shapes.allSatisfy { shape, count in ((try? String(contentsOfFile: "\(around)/pids/\(shape)", encoding: .utf8)) ?? "").split(separator: "\n").count >= count } }
        until("all three there", all)
        try write("\(around)/up", "\(getpid())")
        if ends == .hangs { sleep(300) }
        XCTAssertEqual(ends, .passes, "a test that fails")
    }

    /// Waits until the run has all three, and that each is as its name says.
    private func ready(_ name: String, line: UInt = #line) -> pid_t {
        until("\(name) up\n\(words(of: name))", line: line) { exists("\(name)/up") }
        for (shape, count) in Self.shapes { XCTAssertEqual(noted(name, shape).count, count, "\(name) \(shape)", line: line) }
        for pid in noted(name, "detached") { XCTAssertNotEqual(getsid(pid), getsid(pids("\(name)/up").first ?? 0), line: line) }
        return pids("\(name)/up").first ?? 0
    }
    /// None of them is left, nor the sandbox's folder.
    private func none(_ name: String, line: UInt = #line) {
        until("\(name)'s all ended: \(alive(noted(name)))\n\(words(of: name))", seconds: 15, line: line) { alive(noted(name)).isEmpty }
        XCTAssertEqual(alive(noted(name)), [], name, line: line)
        until("\(name)'s folder gone", seconds: 10, line: line) { guards(name).isEmpty }
    }
    private func guards(_ name: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: "\(folder)/\(name)/tmp")) ?? []).filter { $0.hasPrefix("releasekit-guard.") } }

    // MARK: - Each way a run ends

    /// Each at once, in a folder of its own: how it ends by itself, what is done to it once all three are
    /// there, given the process that was started and the one the run is, and its status.
    private typealias Cut = (name: String, ends: Ends, cut: (_ started: pid_t, _ run: pid_t) -> Void, status: Int32)

    private func cuts(_ cuts: [Cut], _ words: [String], line: UInt = #line) throws {
        // Beside them and none of theirs, by the same program and the same words.
        let beside = try start(["/usr/bin/perl", runs, "deaf", "deaf"], name: "beside", ["RKT_CASE": "\(folder)/beside"].merging(try given("beside", .hangs)) { $1 })
        var started: [String: pid_t] = [:]
        for cut in cuts { started[cut.name] = try start(words, name: cut.name, try given(cut.name, cut.ends)) }
        for cut in cuts {
            let run = ready(cut.name, line: line)
            cut.cut(started[cut.name]!, run)
        }
        for cut in cuts {
            XCTAssertEqual(wait(started[cut.name]!, line: line), cut.status, "\(cut.name)\n\(self.words(of: cut.name))", line: line)
            none(cut.name, line: line)
        }
        XCTAssertEqual(alive(noted("beside")).count, 2, "no one else's", line: line)
        Signals.send(SIGKILL, to: Proc(pid: beside, parent: 0, group: 0, started: { if case .there(let now) = System.real.one(beside) { return now.started }; return 0 }()), .real)
        _ = Spawn.ended(beside, wait: true)
    }

    func testASpecRunByHandLeavesNothing() throws {
        try cuts([
            ("ctrl-c", .hangs, { started, _ in kill(-started, SIGINT) }, 130),
            ("term", .hangs, { _, run in kill(run, SIGTERM) }, 143),
            ("killed", .hangs, { _, run in kill(run, SIGKILL) }, 137),
            ("failed", .fails, { _, _ in }, 1),
            ("passed", .passes, { _, _ in }, 0),
        ], [Self.bash, try spec()])
        // At its own end, what it left is named.
        for name in ["failed", "passed"] { XCTAssertTrue(read("\(name).err").contains("the tests' keeper: the run ended and left these running, so they are ended now: "), read("\(name).err")) }
    }

    func testTheNativeTestsLeaveNothing() throws {
        try cuts([
            ("ctrl-c", .hangs, { started, _ in kill(-started, SIGINT) }, 130),
            ("term", .hangs, { _, run in kill(run, SIGTERM) }, 143),
            ("killed", .hangs, { _, run in kill(run, SIGKILL) }, 137),
            ("failed", .fails, { _, _ in }, 1),
            ("passed", .passes, { _, _ in }, 0),
        ], [Self.bash, try native()])
    }

    /// As `swift test`, which starts the tests' process in a group of its own: a KILL of it is passed on to no one.
    func testWhatRunsTheNativeTestsKilledEndsThemAndAllTheyStarted() throws {
        try write("\(folder)/runner", "set -m\n'\(Self.bash)' '\(try native())' &\nwait")
        let started = try start([Self.bash, "\(folder)/runner"], name: "runner-killed", try given("runner-killed", .hangs))
        let run = ready("runner-killed")
        XCTAssertNotEqual(run, started)
        kill(started, SIGKILL)
        XCTAssertEqual(wait(started), 137)
        until("the tests' process ended") { alive([run]).isEmpty }
        none("runner-killed")
        XCTAssertTrue(read("runner-killed.err").contains("the tests' keeper: what started the run has gone, so it is stopped\n"), words(of: "runner-killed"))
    }

    /// bin/kit-check whole, but for its swift, whose tests are a spec or the native ones.
    func testTheWholeCheckCutOffLeavesNothing() throws {
        let files = FileManager.default, kit = "\(folder)/kit"
        for name in ["bin/kit-check", "bin/test-limit", "bin/clean-env", "scripts/program.sh"] {
            try write("\(kit)/\(name)", bytes: try Files.read("\(Self.root)/\(name)"))
            chmod("\(kit)/\(name)", 0o755)
        }
        let store = try store(root: kit)
        var started: [(name: String, signal: Int32, process: pid_t)] = []
        for (tests, words) in [("spec", try spec()), ("native", try native())] {
            for (how, signal) in [("ctrl-c", SIGINT), ("term", SIGTERM), ("killed", SIGKILL)] {
                let name = "\(tests)-\(how)", given = try given(name, .hangs)
                // clean-env drops what a case sets, so its swift says it.
                try write("\(folder)/\(name)/bin/swift", "#!/bin/bash\n[ \"$1\" = test ] || exit 0\n" + given.map { "export \($0.key)='\($0.value)'\n" }.joined() + "exec '\(Self.bash)' '\(words)'")
                chmod("\(folder)/\(name)/bin/swift", 0o755)
                let more = ["PATH": "\(folder)/\(name)/bin:\(Repo.path)", "RK_PROGRAM_STORE": store, "TMPDIR": given["TMPDIR"]!]
                started.append((name, signal, try start([Self.bash, "\(kit)/bin/kit-check"], name: name, more)))
            }
        }
        for run in started {
            _ = ready(run.name)
            kill(run.process, run.signal)
        }
        for run in started {
            XCTAssertEqual(wait(run.process), 128 + run.signal, "\(run.name)\n\(words(of: run.name))")
            none(run.name)
        }
        XCTAssertTrue(files.fileExists(atPath: kit))
    }

    /// Hung, and ended by the limit it is run under, which sees none of what has left it.
    func testAHungTestOverItsLimitLeavesNothing() throws {
        let limited = try start([Self.built, "test-limit", "--limit", "10", "--", Self.bash, try spec()], name: "hung", try given("hung", .hangs))
        _ = ready("hung")
        XCTAssertEqual(wait(limited), 124, words(of: "hung"))
        none("hung")
    }

    /// What reads a run's output is there to its end: in the run's own group, as an interactive shell's
    /// pipeline is, and as a child of its number, started before that became the run.
    func testWhatReadsARunsOutputIsNeverEndedWithIt() throws {
        let spec = try spec(), reads = "{ /bin/cat >/dev/null; echo read >\"$RKT_CASE/read\"; }"
        let piped = try write("\(folder)/piped-run", "set -m\n'\(Self.bash)' '\(spec)' 2>&1 | \(reads)\necho \"${PIPESTATUS[*]}\"")
        let handed = try write("\(folder)/handed-run", "exec '\(Self.bash)' '\(spec)' > >(\(reads))")
        let runs: [(name: String, script: String, ends: Ends, status: Int32, said: String)] = [
            ("piped", piped, .passes, 0, "0 0\n"), ("piped-killed", piped, .hangs, 0, "137 0\n"),
            ("handed", handed, .passes, 0, ""), ("handed-killed", handed, .hangs, 137, ""),
        ]
        var started: [String: pid_t] = [:]
        for run in runs { started[run.name] = try start([Self.bash, run.script], name: run.name, try given(run.name, run.ends)) }
        for run in runs {
            let pid = ready(run.name)
            if run.ends == .hangs { kill(pid, SIGKILL) }
        }
        for run in runs {
            XCTAssertEqual(wait(started[run.name]!), run.status, "\(run.name)\n\(words(of: run.name))")
            XCTAssertEqual(read("\(run.name).out"), run.said, run.name)
            none(run.name)
            until("\(run.name) read to its end", seconds: 10) { exists("\(run.name)/read") }
        }
    }

    /// The same over a made-up system, where what the reader starts later is left alone too, and one of the
    /// run's that is in no sandbox is still known by its parent.
    func testTheRunsGroupAndSessionProveNothing() {
        let n = Machine.number
        for (how, there) in [(Closer.How.ended, true), (.stop, true), (.stop, false)] {
            let machine = Machine()
            var said: [String] = []
            machine.add(10)
            machine.add(20, parent: 10)
            machine.add(11, parent: 20)
            machine.add(21, parent: 20, group: 20)
            machine.add(22, parent: 21, group: 20)
            machine.add(30, parent: 10, group: 20)
            machine.add(31, parent: 30, group: 20, started: 40)
            machine.add(32, parent: 20, group: 20)
            machine.add(33, parent: 32, group: 20, started: 41)
            for pid in machine.processes.keys where pid != n(10) { machine.sessions[pid] = n(20) }
            machine.holders = [n(20), n(11), n(21)]
            let who = Tracker.Who(run: n(20), runner: n(10), me: n(11), origin: n(10), keeps: true, before: Keeper.before(n(20), machine.system) ?? [:], asking: how == .ended ? n(20) : nil)
            XCTAssertEqual(who.before, [n(32): Machine.at(32)])
            if !there { machine.processes[n(20)] = nil }
            let closer = Closer(who: who, mark: (-1, FileID(device: 0, inode: 0)), spare: [], system: machine.system)
            closer.sharing = false
            closer.say = { said.append($0) }
            XCTAssertTrue(closer.close(how), "\(said)")
            XCTAssertEqual(Set(machine.processes.keys), Set(([10, 11, 30, 31, 32, 33] + (how == .ended ? [20] : [])).map(n)), "\(how) \(there) \(machine.sent)")
            XCTAssertFalse(machine.sent.contains { $0.contains("-") }, "\(machine.sent)")
        }
    }

    // MARK: - What it can't tell

    /// A process said to be under one of the run's and older than it may be anyone's: it is named, left alone,
    /// and the answer is no clean one.
    func testOneItCantTellIsLeftRunningAndNamed() {
        let n = Machine.number, machine = Machine()
        var said: [String] = []
        machine.add(10)
        machine.add(20, parent: 10)
        machine.add(11, parent: 20)
        machine.add(21, parent: 20)
        machine.add(5, parent: 20, started: 5, name: "older")
        machine.add(6, started: 6, name: "stranger")
        machine.holders = [n(20), n(11), n(21)]
        func closer(asking: Bool) -> Closer {
            let closer = Closer(who: .init(run: n(20), runner: n(10), me: n(11), origin: n(10), keeps: true, asking: asking ? n(20) : nil), mark: (-1, FileID(device: 0, inode: 0)), spare: [], system: machine.system)
            closer.sharing = false
            closer.say = { said.append($0) }
            return closer
        }
        // At the run's own end it waits for the answer, and is none of what it left.
        XCTAssertFalse(closer(asking: true).close(.ended))
        XCTAssertEqual(Set(machine.processes.keys), Set([5, 6, 10, 11, 20].map(n)), "\(machine.sent)")
        XCTAssertEqual(said.last, "left running, as it couldn't tell whether it is the run's: older (pid \(n(5)))")
        // Cut off, it goes too, where it is still there.
        XCTAssertFalse(closer(asking: false).close(.stop))
        XCTAssertEqual(Set(machine.processes.keys), Set([5, 6, 10, 11].map(n)), "\(machine.sent)")
        // With nothing it can't tell.
        machine.processes[n(5)] = nil
        said = []
        XCTAssertTrue(closer(asking: false).close(.stop))
        XCTAssertEqual(said, [])
    }

    /// One that starts another and ends as a sweep looks is no reason to think that nothing is left.
    func testASweepThatSawOneGoLooksAgain() {
        let n = Machine.number, machine = Machine()
        machine.add(10)
        machine.add(11, parent: 10)
        machine.holders = [n(11)]
        var system = machine.system, asked = 0
        let table = system.table
        system.table = {
            asked += 1
            // There as the last sweep asks who holds the mark, and gone as it asks for the table again.
            if asked == 3 {
                machine.add(25)
                machine.holders = [n(11), n(25)]
            }
            if asked == 4 {
                machine.processes[n(25)] = nil
                machine.add(26, started: 40)
                machine.holders = [n(11), n(26)]
            }
            return table()
        }
        let closer = Closer(who: .init(run: n(20), runner: n(10), me: n(11), origin: n(10), keeps: true), mark: (-1, FileID(device: 0, inode: 0)), spare: [], system: system)
        closer.sharing = false
        XCTAssertTrue(closer.close(.stop))
        XCTAssertEqual(Set(machine.processes.keys), Set([10, 11].map(n)), "\(machine.sent)")
    }

    /// A daemon that other work may share is one of a limit's to spare, and none of a test run's.
    func testADaemonOfTheTestsIsEndedWithThem() {
        for sharing in [true, false] {
            let n = Machine.number, machine = Machine()
            machine.add(10)
            machine.add(11, parent: 10)
            machine.add(25, words: ["/example/git", "fsmonitor--daemon"])
            machine.add(26, words: nil)
            machine.holders = [n(11), n(25), n(26)]
            let closer = Closer(who: .init(run: n(20), runner: n(10), me: n(11), origin: n(10), keeps: true), mark: (-1, FileID(device: 0, inode: 0)), spare: [], system: machine.system)
            closer.sharing = sharing
            closer.say = { _ in }
            XCTAssertEqual(closer.close(.stop), !sharing)
            XCTAssertEqual(Set(machine.processes.keys), Set((sharing ? [10, 11, 25, 26] : [10, 11]).map(n)))
        }
    }

    /// What a run is told by its keeper decides how it ends: a stand-in, which answers as it is set to.
    func testARunWhoseKeeperCantSayAllIsGoneFails() throws {
        let keeper = try write("\(folder)/keeper", """
        #!/bin/bash
        exec 8<>"$2/asked" 9<>"$2/told"
        echo ready >&9
        # It has gone by the time it is asked.
        [ -s "${0%/*}/says" ] && [ -n "$(cat "${0%/*}/says")" ] || { sleep 0.2; exit 1; }
        read -r -t 60 _ <&8
        echo "$(cat "${0%/*}/says")" >&9
        sleep 2
        """)
        chmod(keeper, 0o755)
        let quiet = try write("\(folder)/quiet-spec", """
        #!/usr/bin/env bash
        set -euo pipefail
        . '\(Self.root)/test/lib/helpers.sh'
        echo "its words"
        """)
        for (says, status) in [("clean", Int32(0)), ("left", 1)] {
            try write("\(folder)/says", says)
            XCTAssertEqual(wait(try start([Self.bash, quiet], name: "spec-\(says)", try given("spec-\(says)", .passes, keeper: keeper))), status, words(of: "spec-\(says)"))
            XCTAssertEqual(read("spec-\(says).out"), "its words\n")
            var given = try given("native-\(says)", .passes, keeper: keeper)
            given["RKT_ENDS"] = nil
            XCTAssertEqual(wait(try start([Self.bash, try native()], name: "native-\(says)", given)), status, words(of: "native-\(says)"))
        }
        // None at all: nothing is run, and it says so at once.
        for (name, words) in [("no-spec", quiet), ("no-native", try native())] {
            let given = try given(name, .passes, keeper: "/usr/bin/false")
            XCTAssertEqual(wait(try start([Self.bash, words], name: name, given), seconds: 30), 1)
            XCTAssertEqual(read("\(name).out"), "")
            XCTAssertTrue(read("\(name).err").contains(" couldn't be started, so no"), read("\(name).err"))
            XCTAssertEqual(guards(name), [])
        }
        // One that is killed as the run goes on: what was left isn't known, so that fails too.
        try write("\(folder)/says", "")
        for (name, words) in [("lost-spec", quiet), ("lost-native", try native())] {
            var given = try given(name, .passes, keeper: keeper)
            given["RKT_ENDS"] = nil
            XCTAssertEqual(wait(try start([Self.bash, words], name: name, given), seconds: 30), 1)
            XCTAssertTrue(read("\(name).err").contains(" has gone, so some of it may be running"), read("\(name).err"))
        }
    }
}
