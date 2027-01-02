import XCTest
@testable import ReleaseTools

/// The runner: what it reads and decides over made-up processes, then real jobs, started by this process.
final class SideBySideTests: ToolsTestCase {
    private var folder = ""
    private var said = ""
    private var warned: [String] = []
    /// Each process a case's job noted as its own, ended after it should any be left.
    private var noted: [Proc] = []

    override func setUpWithError() throws {
        folder = try scratch()
        try FileManager.default.createDirectory(atPath: "\(folder)/logs", withIntermediateDirectories: true)
        (said, warned, noted) = ("", [], [])
    }
    override func tearDown() {
        noted.forEach { Signals.send(SIGKILL, to: $0, .real) }
        super.tearDown()
    }

    private func runner(grace: Int = 2, stop: Bool = false, _ system: System = .real, asked: @escaping () -> Int32? = { nil }) -> SideBySide {
        var run = SideBySide(logs: "logs")
        (run.folder, run.grace, run.stopOnFailure, run.system, run.asked) = (folder, grace, stop, system, asked)
        (run.signals, run.output, run.caller) = ([], nil, nil)
        run.environment = ["PATH": Repo.path, "R": folder]
        run.say = { self.said += $0; return true }
        run.warn = { self.warned.append($0) }
        return run
    }
    private func job(_ name: String, _ body: String) -> SideBySide.Job { .init(name: name, command: ["/bin/sh", "-c", body]) }
    private func read(_ path: String) -> String { (try? String(contentsOfFile: "\(folder)/\(path)", encoding: .utf8)) ?? "" }
    private func has(_ line: String, file: StaticString = #filePath, at: UInt = #line) {
        XCTAssertNotNil("\n\(said)".range(of: "\n\(line)\n", options: .regularExpression), "\(line) in:\n\(said)", file: file, line: at)
    }
    /// A job's shell line that notes its number as its own.
    private let note = "echo $$ >>$R/pids"
    /// Until the file holds COUNT lines: one the job writes, never a wait on the clock.
    private func until(_ file: String, _ count: Int) -> String { "while [ \"$(cat $R/\(file) 2>/dev/null | wc -l)\" -lt \(count) ]; do sleep 0.05; done" }
    private func pids() -> [pid_t] { read("pids").split(separator: "\n").compactMap { pid_t($0) } }
    private func recall() {
        for pid in pids() { if case .there(let process) = System.real.one(pid), !process.ended { noted.append(process) } }
    }
    private func noneAlive(_ count: Int? = nil, file: StaticString = #filePath, line: UInt = #line) {
        if let count { XCTAssertEqual(pids().count, count, file: file, line: line) }
        // One just sent KILL may take a moment to go.
        for _ in 0..<200 {
            let alive = pids().filter { if case .there(let found) = System.real.one($0) { return !found.ended }; return false }
            if alive.isEmpty { return }
            usleep(10_000)
        }
        recall()
        XCTFail("still running: \(noted.map(\.pid))", file: file, line: line)
    }

    // MARK: - What it reads

    func testItRefusesJobsItCantRun() {
        XCTAssertEqual(SideBySide.refusal(logs: "missing", names: ["a"], folder: folder), "side-by-side: the folder for the logs, missing, doesn't exist")
        XCTAssertEqual(SideBySide.refusal(logs: "logs", names: ["a", "sub/a"], folder: folder), "side-by-side: \"sub/a\" can't name a job: its log is named after it")
        for name in ["", ".", ".."] { XCTAssertNotNil(SideBySide.refusal(logs: "logs", names: [name], folder: folder)) }
        XCTAssertEqual(SideBySide.refusal(logs: "logs", names: ["a", "a"], folder: folder), "side-by-side: a is named twice; each job runs once")
        XCTAssertNil(SideBySide.refusal(logs: "logs", names: ["a", "b c"], folder: folder))
        XCTAssertEqual(runner().run([job("a", "true"), job("a", "true")]).status, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(folder)/logs/a.log"))
    }

    func testAGraceThatIsNoWholeNumberIsSaidAndTheDefaultHolds() {
        XCTAssertEqual(SideBySide.grace(nil).seconds, 2)
        XCTAssertEqual(SideBySide.grace("08").seconds, 8)
        XCTAssertEqual(SideBySide.grace("0").seconds, 0)
        for bad in ["soon", "", "-1", "1.5", "9999999999"] {
            XCTAssertEqual(SideBySide.grace(bad).seconds, 2)
            XCTAssertEqual(SideBySide.grace(bad).said, "The stop grace \"\(bad)\" isn't a whole number of seconds; giving a stopped job the default 2.")
        }
    }

    func testOnlyASoundNoteOfAGroupIsRead() {
        let notes = ["+0", "+1 5", "+00 5", "+01 5", "+", "+ 5", "+-1 5", "+7000030", "+7000031 ", "+4294967296 5", "+001 5", "+07000036 5",
                     "++7000037 5", "+-7000038 5", "+7000039x 5", "+7.5 5", "7000032 5", "+7000033 5 1", "+ 7000034 5", "+7000035 later", "*", "",
                     "+7000050 5", "+7000050 5", "-7000050", "+7000051 5", "+7000051 6", "+7000040 5"].joined(separator: "\n")
        let read = SideBySide.noted(notes)
        // One with no time is noted, and gets no signal; one ended is cleared whole, however often noted.
        XCTAssertEqual(read.map(\.group), [1, 7_000_030, 7_000_051, 7_000_040])
        XCTAssertEqual(read.map(\.at), [5, nil, 6, 5])
        // Cut off as it was written: in its time, then in its number.
        XCTAssertEqual(SideBySide.noted("+7000040 5\n+7000041 ").map(\.group), [7_000_040])
    }

    func testAFailedLogIsShownWholeOrByItsFailuresAndItsEnd() {
        func shown(_ lines: [String]) -> String { SideBySide.shown("long", "logs/long.log", Bytes(lines.map { $0 + "\n" }.joined().utf8)) }
        var lines = (1...300).map { "ok \(10000 + $0)" }
        lines[150] = "FAIL the early case"
        lines.append("error: the last word")
        let long = shown(lines)
        XCTAssertTrue(long.hasPrefix("\n--- long failed; its log has 301 lines, logs/long.log. Its FAIL and error: lines:\n151:FAIL the early case\n301:error: the last word\n--- the last 60 lines of long's log:\nok 10242\n"), long)
        XCTAssertFalse(long.contains("ok 10100"))
        XCTAssertFalse(long.contains("ok 10241\n"))
        XCTAssertTrue(shown((1...200).map(String.init)).hasPrefix("\n--- long failed; its log, 200 lines, logs/long.log:\n1\n2\n"))
        XCTAssertTrue(shown((1...201).map(String.init)).contains("has 201 lines, logs/long.log. Its FAIL and error: lines:\n    (none)\n"))
        XCTAssertEqual(shown(["one"]), "\n--- long failed; its log, 1 line, logs/long.log:\none\n")
        let many = shown((1...4000).map { "FAIL case \($0)" })
        XCTAssertTrue(many.contains("\n60:FAIL case 60\n    ... and 3940 more\n"), String(many.prefix(3000)))
        XCTAssertFalse(many.contains("61:FAIL case 61\n"))
    }

    func testMetalToolsThatMovedNameThisCheckoutsSavedPlansAlone() throws {
        let tool = "/private/var/run/example/MetalToolchain-v1/Metal.xctoolchain/usr/bin/metal"
        let moved = Bytes("error: unable to spawn process '\(tool)' (No such file or directory)\n".utf8)
        let repo = try Repo("\(folder)/a checkout", home: "\(folder)/home")
        let checkout = repo.root, plan = "Build/Intermediates.noindex/XCBuildData", manager = FileManager.default
        func said(_ log: Bytes = [], from: String? = nil) -> String? { MetalMoved.said(log.isEmpty ? moved : log, folder: from ?? "\(checkout)/app", environment: repo.environment) }
        func says(_ these: String, _ paths: String...) -> String {
            "\n--- Xcode's Metal tools have moved since the last build. Delete \(these), and nothing else, then run it again:\n" + paths.map { "    \($0)\n" }.joined()
        }
        // Never to be named: a worktree's own, another checkout's through a link, a link itself, another's XCBuildData.
        for made in ["trees/other/build/\(plan)", "linked/Build/Intermediates.noindex", "app/XCBuildData"] {
            try manager.createDirectory(atPath: "\(checkout)/\(made)", withIntermediateDirectories: true)
        }
        try manager.createDirectory(atPath: "\(folder)/elsewhere/\(plan)", withIntermediateDirectories: true)
        try write("\(checkout)/trees/other/.git", "gitdir: elsewhere")
        try manager.createSymbolicLink(atPath: "\(checkout)/app/elsewhere", withDestinationPath: "\(folder)/elsewhere")
        try manager.createSymbolicLink(atPath: "\(checkout)/linked/\(plan)", withDestinationPath: "\(folder)/elsewhere/\(plan)")
        XCTAssertEqual(said(), says("this folder", "\(plan) in the app's build folder"))
        XCTAssertEqual(said(from: folder), says("this folder", "\(plan) in the app's build folder"))
        try manager.createDirectory(atPath: "\(checkout)/app/build/\(plan)", withIntermediateDirectories: true)
        XCTAssertEqual(said(), says("this folder", "\(checkout)/app/build/\(plan)"))
        XCTAssertTrue(manager.fileExists(atPath: "\(checkout)/app/build/\(plan)"))
        // In a long log's unshown middle it is said all the same; in its end, shown already, not again.
        let around = Bytes(String(repeating: "ok\n", count: 150).utf8)
        XCTAssertNotNil(said(around + moved + around))
        XCTAssertNil(said(moved + Bytes((says("this folder", "x")).utf8)))
        XCTAssertNil(said(Bytes("error: unable to spawn process '/usr/bin/example'\nthe MetalToolchain is installed\n".utf8)))
        try manager.createDirectory(atPath: "\(checkout)/tool/build/\(plan)", withIntermediateDirectories: true)
        XCTAssertEqual(said(), says("these folders", "\(checkout)/app/build/\(plan)", "\(checkout)/tool/build/\(plan)"))
    }

    // MARK: - Over made-up processes

    private func notes(_ lines: String...) throws { try write("\(folder)/logs/nest.groups", lines.joined(separator: "\n")) }

    /// A job that ignores TERM, watched, and a stop asked for at once.
    private func stopNest(_ machine: Machine, grace: Int = 2) -> SideBySide.Result {
        runner(grace: grace, machine.system, asked: { SIGTERM }).watch([("nest", Machine.number(20))])
    }

    func testAStopKillsItsOwnJobsThenTheGroupsNestedRunsNotedAndNoOneElses() throws {
        let machine = Machine()
        machine.does = { machine, to, signal in if signal == SIGKILL { machine.processes = machine.processes.filter { $0.value.group != -to } } }
        machine.add(20)
        // Noted twice then ended; still going; its number another's since; one the system won't tell of; one
        // with no time; one whose first process has gone, its group still there.
        for n in [30, 31, 32, 33, 34] { machine.add(n) }
        machine.add(36, group: 35, started: 35)
        machine.refused = [Machine.number(33)]
        let now = Machine.at(40) / 1_000_000
        let at = { (n: Int) in "+\(Machine.number(n)) \(now)" }
        try notes(at(30), at(30), at(31), at(31), "-\(Machine.number(30))", "+\(Machine.number(32)) \(Machine.at(31) / 1_000_000)", "+\(Machine.number(34))", at(33), at(35))
        XCTAssertEqual(stopNest(machine).stopped, ["nest"])
        let n = Machine.number
        XCTAssertEqual(machine.sent, ["TERM \(-n(20))", "KILL \(-n(20))", "KILL \(-n(31))", "KILL \(-n(35))"])
        XCTAssertEqual(warned, ["side-by-side: couldn't ask the system about the jobs of runs nested in nest, so KILL was sent to none of those it couldn't"])
        // The grace, by the clock alone, and no longer.
        XCTAssertEqual(machine.slept, 2, accuracy: 1.1)
    }

    /// One that ignores TERM can start a run of its own up to its KILL, so the notes are read only after it.
    func testAJobThatStartsANestedRunAsItIsKilledLeavesNothing() throws {
        let machine = Machine(), n = Machine.number
        machine.does = { machine, to, signal in
            guard signal == SIGKILL else { return }
            if to == -n(20) {
                machine.add(31)
                try? self.notes("+\(n(31)) \(Machine.at(40) / 1_000_000)")
            }
            machine.processes = machine.processes.filter { $0.value.group != -to }
        }
        machine.add(20)
        try notes("")
        XCTAssertEqual(stopNest(machine, grace: 0).stopped, ["nest"])
        XCTAssertEqual(machine.sent, ["TERM \(-n(20))", "KILL \(-n(20))", "KILL \(-n(31))"])
    }

    func testAStopSignalsNoNumberThatIsNotStillItsJob() throws {
        let machine = Machine()
        // Nothing, 0, 1 and what is too large are no job's, and the caller's own group is never one.
        for bad in [pid_t(0), 1, -7_000_050, machine.ownGroup] {
            XCTAssertEqual(Signals.send(SIGTERM, toGroup: bad, startedBy: .max, machine.system), .unknown)
            XCTAssertFalse(Signals.send(SIGTERM, to: Proc(pid: bad, parent: 1, group: bad, started: 0), machine.system))
        }
        XCTAssertFalse(Signals.number(1_000_000_000))
        XCTAssertFalse(Signals.number(4_294_967_297))
        machine.add(20)
        machine.add(21)
        machine.add(22, group: 23)
        let seen = machine.processes[Machine.number(20)]!
        machine.add(20, started: 59)
        machine.refused = [Machine.number(21)]
        XCTAssertFalse(Signals.send(SIGTERM, to: seen, machine.system))
        XCTAssertEqual(Signals.send(SIGTERM, toGroup: seen.pid, startedBy: seen.started, machine.system), .stranger)
        XCTAssertEqual(Signals.send(SIGKILL, toGroup: Machine.number(21), startedBy: .max, machine.system), .unknown)
        // One whose first process has gone is a job's leftovers, and gets it.
        XCTAssertEqual(Signals.send(SIGKILL, toGroup: Machine.number(23), startedBy: .max, machine.system), .sent)
        XCTAssertEqual(machine.sent, ["KILL \(-Machine.number(23))"])
    }

    func testAGroupFoundGoneIsNeverSignalledAgain() throws {
        let machine = Machine()
        machine.does = { machine, to, signal in if to == -Machine.number(20) || signal == SIGKILL { machine.processes = machine.processes.filter { $0.value.group != -to } } }
        machine.add(20)
        machine.add(21)
        _ = runner(machine.system, asked: { SIGTERM }).watch([("quick", Machine.number(20)), ("stubborn", Machine.number(21))])
        XCTAssertEqual(machine.sent, ["TERM \(-Machine.number(20))", "TERM \(-Machine.number(21))", "KILL \(-Machine.number(21))"])
        XCTAssertTrue(said.contains("Interrupted: stopped quick, stubborn. Logs: logs\n"), said)
    }

    func testAJobThatCantBeKilledIsLeftRunningAndNamed() throws {
        let machine = Machine()
        machine.does = { _, _, _ in }
        machine.add(20)
        machine.add(21)
        machine.refused = [Machine.number(21)]
        let result = runner(grace: 0, machine.system, asked: { SIGINT }).watch([("a", Machine.number(20)), ("kept", Machine.number(21))])
        XCTAssertEqual(result.left, ["a", "kept"])
        XCTAssertEqual(result.stopped, [])
        XCTAssertTrue(said.contains("Interrupted; left running: a, kept. Logs: logs\n"), said)
        XCTAssertEqual(warned, ["side-by-side: left running, as it couldn't safely send them KILL: a, kept"])
    }

    func testAJobsOwnStatusCountsOnlyWrittenBeforeTheStop() throws {
        for (written, late, line, failed, stopped) in [("0", false, "held passed in 3 s", [], []), ("3", false, "held FAILED in 3 s \\(exit 3\\)", ["held"], []),
                                                       ("0", true, "held stopped after 0 s", [], ["held"])] as [(String, Bool, String, [String], [String])] {
            said = ""
            let machine = Machine()
            machine.add(20)
            machine.add(21)
            try? FileManager.default.removeItem(atPath: "\(folder)/logs/held.status")
            // The other job fails, which stops this one; its status is there before the stop, or only at its TERM.
            try write("\(folder)/logs/bad.status", "4 1")
            if !late { try write("\(folder)/logs/held.status", "\(written) 3") }
            machine.does = { machine, to, _ in
                if late { try? "\(written) 3\n".write(toFile: "\(self.folder)/logs/held.status", atomically: false, encoding: .utf8) }
                machine.processes[-to] = nil
            }
            // Held is still there as the other is seen to fail.
            let result = runner(stop: true, machine.system).watch([("bad", Machine.number(20)), ("held", Machine.number(21))])
            XCTAssertEqual(result.failed, ["bad"] + failed)
            XCTAssertEqual(result.stopped, stopped)
            if late || stopped.isEmpty { has("    \(line)") }
        }
    }

    func testAJobsEndIsSeenThoughItsNumberIsAnothersByNow() throws {
        let machine = Machine()
        machine.add(20, started: 900, name: "stranger")
        try write("\(folder)/logs/quick.status", "0 1")
        XCTAssertEqual(runner(machine.system).watch([("quick", Machine.number(20))]).passed, ["quick"])
        XCTAssertEqual(machine.sent, [])
    }

    func testTERMDuringAFailuresStopStillEndsByIt() throws {
        let machine = Machine()
        machine.add(20)
        machine.add(21)
        try write("\(folder)/logs/bad.status", "4 1")
        let result = runner(grace: 1, stop: true, machine.system, asked: { machine.sent.isEmpty ? nil : SIGTERM })
            .watch([("bad", Machine.number(20)), ("deep", Machine.number(21))])
        XCTAssertEqual(result.interrupted, SIGTERM)
        has("    bad FAILED in 1 s \\(exit 4\\)")
        XCTAssertNil(machine.processes[Machine.number(21)])
    }

    func testAFailuresStopThatLeavesAJobRunningSaysSoAndNotStopped() throws {
        let machine = Machine()
        machine.does = { _, _, _ in }
        machine.add(20)
        machine.add(21)
        machine.refused = [Machine.number(21)]
        try write("\(folder)/logs/bad.status", "1 1")
        let result = runner(grace: 0, stop: true, machine.system).watch([("bad", Machine.number(20)), ("kept", Machine.number(21))])
        XCTAssertEqual(result, .init(status: 1, failed: ["bad"], left: ["kept"]))
        has("    kept left running after [0-9]+ s")
        has("1 of 2 jobs failed side by side in [0-9]+ s: bad; left running: kept. Logs: logs")
    }

    func testAnInterruptSaysWhichItStoppedByWhatEachWroteBefore() throws {
        for (late, line) in [(false, "Interrupted. Logs: logs"), (true, "Interrupted: stopped held. Logs: logs")] {
            said = ""
            try? FileManager.default.removeItem(atPath: "\(folder)/logs/held.status")
            if !late { try write("\(folder)/logs/held.status", "3 1") }
            let machine = Machine()
            machine.add(20)
            machine.does = { machine, to, _ in
                if late { try? "0 1\n".write(toFile: "\(self.folder)/logs/held.status", atomically: false, encoding: .utf8) }
                machine.processes[-to] = nil
            }
            _ = runner(machine.system, asked: { SIGTERM }).watch([("held", Machine.number(20))])
            XCTAssertEqual(said, "\n\(line)\n")
        }
    }

    // MARK: - Real jobs

    func testWhatToDeleteComesAfterTheJobsLogAndBeforeTheRunsLine() {
        XCTAssertEqual(runner().run([job("metal", "echo \"error: unable to spawn process '/x/MetalToolchain/metal'\"; false")]).status, 1)
        let places = ["--- metal failed", "--- Xcode's Metal tools have moved", "1 of 1 job failed"].map { said.range(of: $0)?.lowerBound }
        XCTAssertEqual(places.compactMap { $0 }.sorted(), places.compactMap { $0 }, said)
        XCTAssertEqual(places.compactMap { $0 }.count, 3, said)
    }

    func testJobsRunAtOnceEachWithItsOwnLogAndStatus() throws {
        // Each waits until all three have started, so they pass only at once.
        let jobs = ["a", "b", "c"].map { job($0, "echo . >>$R/started; \(until("started", 3)); echo \"\($0)'s own words\"; if read -r l; then echo \"read: $l\"; else echo no input; fi") }
        // What an earlier run left, a link to nothing among it, is gone first.
        try write("\(folder)/logs/a.status", "9 9")
        try write("\(folder)/logs/b.groups", "+999999")
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/logs/c.status", withDestinationPath: "\(folder)/nowhere")
        let result = runner().run(jobs)
        XCTAssertEqual(result, .init(status: 0, passed: ["a", "b", "c"]))
        for name in ["a", "b", "c"] { has("    \(name) passed in [0-9]+ s") }
        has("3 jobs passed side by side in [0-9]+ s")
        XCTAssertTrue(said.hasSuffix("s\n"))
        XCTAssertEqual(read("logs/b.log"), "b's own words\nno input\n")
        XCTAssertNotNil(read("logs/c.status").range(of: "^0 [0-9]+\n$", options: .regularExpression))
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(folder)/logs/b.groups"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(folder)/nowhere"))
        XCTAssertEqual(warned, [])
    }

    func testALineComesAsEachJobEndsAndTheRestRunOnAfterAFailure() {
        var run = runner()
        run.say = { line in
            self.said += line
            // The slow one ends only once the quick one's line is out.
            if line.contains("bad FAILED") { FileManager.default.createFile(atPath: "\(self.folder)/seen", contents: Data("x\n".utf8)) }
            return true
        }
        let result = run.run([job("slow", "\(until("seen", 1)); echo slow ran to its end"), job("bad", "echo 'the bad one'; exit 143")])
        XCTAssertEqual(result, .init(status: 1, failed: ["bad"], passed: ["slow"]))
        XCTAssertLessThan(said.range(of: "bad FAILED")!.lowerBound, said.range(of: "slow passed")!.lowerBound)
        has("    bad FAILED in [0-9]+ s \\(exit 143\\)")
        XCTAssertTrue(said.contains("\n--- bad failed; its log, 1 line, logs/bad.log:\nthe bad one\n\n1 of 2 jobs failed side by side in "), said)
        has("1 of 2 jobs failed side by side in [0-9]+ s: bad. Logs: logs")
    }

    func testAFirstFailureStopsTheRestByTERMAtOnce() {
        let long = { (name: String) in self.job(name, "trap 'echo \(name) got TERM >>$R/signals; exit 143' TERM; sleep 900 & echo $! >>$R/pids; \(self.note); wait") }
        let start = System.real.clock()
        let result = runner(grace: 600, stop: true).run([long("long1"), job("bad", "\(until("pids", 4)); echo broke; exit 4"), long("long2")])
        XCTAssertLessThan(System.real.clock() - start, 60)
        XCTAssertEqual(result, .init(status: 1, failed: ["bad"], stopped: ["long1", "long2"]))
        has("    bad FAILED in [0-9]+ s \\(exit 4\\)")
        has("    long1 stopped after [0-9]+ s")
        has("1 of 3 jobs failed side by side in [0-9]+ s: bad; stopped: long1, long2. Logs: logs")
        XCTAssertFalse(said.contains("--- long1"))
        XCTAssertEqual(read("signals").split(separator: "\n").sorted(), ["long1 got TERM", "long2 got TERM"])
        noneAlive(4)
    }

    func testOneThatIgnoresTERMIsKilledOnceItsGraceIsUp() {
        // Its own shell notes the TERM and ignores it; what it started ignores it from the start.
        let stubborn = job("stubborn", "trap '' TERM; sleep 900 & echo $! >>$R/pids; trap 'echo got TERM >>$R/signals' TERM; \(note); while :; do wait; done")
        let start = System.real.clock()
        let result = runner(grace: 2, stop: true).run([stubborn, job("bad", "\(until("pids", 2)); false")])
        let took = System.real.clock() - start
        XCTAssertGreaterThanOrEqual(took, 2)
        XCTAssertLessThan(took, 60)
        XCTAssertEqual(result.stopped, ["stubborn"])
        XCTAssertEqual(read("signals"), "got TERM\n")
        noneAlive(2)
    }

    func testAProgramThatAnswersTERMByEndingWellWasStopped() {
        let well = "trap '' TERM; perl -e '$SIG{TERM} = sub { exit 0 }; open my $f, \">>\", \"$ENV{R}/pids\"; print $f \"$$\\n\"; close $f; sleep 900'"
        let result = runner(grace: 600, stop: true).run([job("well", well), job("bad", "\(until("pids", 1)); exit 4")])
        XCTAssertEqual(result, .init(status: 1, failed: ["bad"], stopped: ["well"]))
        has("    well stopped after [0-9]+ s")
        noneAlive(1)
    }

    /// A test tool keeps such a one to put right what a KILL of it leaves.
    func testACleanUpProcessInAGroupOfItsOwnOutlivesTheKill() throws {
        try FileManager.default.createDirectory(atPath: "\(folder)/made-by-the-job", withIntermediateDirectories: true)
        let tool = "perl -e 'setpgrp(0, 0); open my $f, \">\", \"$ENV{R}/cleanup\"; print $f \"$$\\n\"; close $f; select(undef, undef, undef, 0.05) while kill 0, $ARGV[0]; rmdir \"$ENV{R}/made-by-the-job\"' $$ & "
        let result = runner(stop: true).run([job("stubborn", "\(tool)\(note); sleep 900"), job("bad", "\(until("pids", 1)); \(until("cleanup", 1)); cat $R/cleanup >>$R/pids; false")])
        XCTAssertEqual(result.stopped, ["stubborn"])
        noneAlive()
        for _ in 0..<500 where FileManager.default.fileExists(atPath: "\(folder)/made-by-the-job") { usleep(10_000) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(folder)/made-by-the-job"))
    }

    func testAnInterruptStopsEveryJobAndSaysWhich() {
        for signal in [SIGINT, SIGTERM, SIGHUP] {
            said = ""
            try? FileManager.default.removeItem(atPath: "\(folder)/pids")
            let jobs = ["a", "b"].map { job($0, "trap '' TERM; sleep 900 & echo $! >>$R/pids; \(note); wait") }
            let result = runner(grace: 1, asked: { self.pids().count == 4 ? signal : nil }).run(jobs)
            XCTAssertEqual(result, .init(status: 130, stopped: ["a", "b"], interrupted: signal))
            XCTAssertEqual(said, "\nInterrupted: stopped a, b. Logs: logs\n")
            noneAlive(4)
        }
    }

    /// No event comes of one that had gone before it was watched.
    func testACallerThatHadGoneAsItBeganEndsTheRun() throws {
        guard case .success(let gone) = Spawn.start(["/usr/bin/true"], environment: [:], place: .group) else { return XCTFail() }
        XCTAssertEqual(Spawn.ended(gone, wait: true), 0)
        var run = runner()
        run.caller = gone
        let result = run.run([job("long", "\(note); sleep 30")])
        XCTAssertEqual(result.interrupted, SIGHUP)
        XCTAssertEqual(result.stopped, ["long"])
        noneAlive()
    }

    func testAnOutputThatClosesEndsTheRun() {
        var run = runner()
        run.say = { _ in false }
        let result = run.run([job("quick", "true"), job("long", "\(note); sleep 900")])
        XCTAssertEqual(result.interrupted, SIGPIPE)
        noneAlive()
    }

    func testAJobThatCantBeStartedStopsTheRest() {
        let result = runner().run([job("long", "sleep 900"), .init(name: "none", command: ["/no/such/program"])])
        XCTAssertEqual(result.status, 2)
        XCTAssertEqual(warned, ["side-by-side: none couldn't be started (/no/such/program: No such file or directory), so every job was stopped"])
        XCTAssertFalse(said.contains("passed"))
    }

    func testALogThatCantBeWrittenEndsTheRun() throws {
        XCTAssertEqual(chmod("\(folder)/logs", 0o555), 0)
        defer { chmod("\(folder)/logs", 0o755) }
        XCTAssertEqual(runner().run([job("loud", "echo never")]).status, 2)
        XCTAssertTrue(warned.first?.contains("loud's log can't be written: Permission denied") == true, "\(warned)")
    }

    func testOnlySoManyRunAtOnceAndOneNeverStartedIsStopped() {
        var run = runner()
        run.atOnce = 1
        let turn = "test ! -e $R/busy && : >$R/busy && sleep 0.1 && rm \"${R:?}/busy\""
        XCTAssertEqual(run.run(["a", "b", "c"].map { job($0, turn) }).passed, ["a", "b", "c"])
        run.stopOnFailure = true
        let result = run.run([job("bad", "false"), job("never", "echo ran")])
        XCTAssertEqual(result, .init(status: 1, failed: ["bad"], stopped: ["never"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(folder)/logs/never.log"))
    }

    func testARunInsideAJobIsToldOfToEachRunAroundIt() throws {
        var run = runner()
        let outer = "\(folder)/outer.groups", middle = "\(folder)/middle.groups"
        run.environment["RK_SIDE_BY_SIDE_GROUPS"] = "\(outer)\n\(middle)"
        let before = Int(Date().timeIntervalSince1970)
        XCTAssertEqual(run.run([job("inner", "printf '%s\\n' \"$RK_SIDE_BY_SIDE_GROUPS\" >$R/given")]).status, 0)
        XCTAssertEqual(read("given"), "\(outer)\n\(middle)\n\(folder)/logs/inner.groups\n")
        let lines = read("outer.groups").split(separator: "\n")
        XCTAssertEqual(lines, read("middle.groups").split(separator: "\n"))
        let started = lines[0].split(separator: " ")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[1], "-" + started[0].dropFirst())
        XCTAssertTrue((before...before + 2).contains(Int(started[1])!), "\(lines)")
    }
}
