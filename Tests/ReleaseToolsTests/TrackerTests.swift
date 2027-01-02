import XCTest
@testable import ReleaseTools

/// Whose each process is, and what ends them, over made-up tables: 10 is the runner, 11 its guard, 20 the
/// run. Each number is one macOS never hands out, and no signal leaves the made-up system.
final class TrackerTests: ToolsTestCase {
    private let n = Machine.number
    private var machine = Machine()
    private var said: [String] = []

    override func setUp() {
        machine = Machine()
        said = []
    }

    /// The runner, its guard and the run, each leading a group of its own.
    private func base() {
        machine.processes = [:]
        machine.add(10)
        machine.add(11, parent: 10)
        machine.add(20, parent: 10)
    }
    private func at(_ pid: Int) -> UInt64 { Machine.at(pid) }

    /// One look: the numbers it takes, or nil.
    private func look(_ kept: inout Tracked, held: [Int: Int] = [:], run: Int? = 20, origin: Int = 1) -> [Int]? {
        let system = machine.system
        let who = Tracker.Who(run: run.map(n), runner: n(10), me: n(11), origin: origin == 1 ? 1 : n(origin))
        guard let table = system.table(), let look = Tracker.look(table: table, session: system.session,
              held: Dictionary(uniqueKeysWithValues: held.map { (n($0.key), at($0.value)) }), who: who, kept: kept) else { return nil }
        kept = look.kept
        return numbers(look.found)
    }
    private func once(_ kept: Tracked = Tracked(), held: [Int: Int] = [:]) -> [Int]? {
        var kept = kept
        return look(&kept, held: held)
    }
    private func numbers(_ processes: [Proc]) -> [Int] { processes.map { Int($0.pid) - 7_000_000 } }
    private func seen(_ numbers: Int...) -> Tracked { Tracked(seen: Dictionary(uniqueKeysWithValues: numbers.map { (n($0), at($0)) })) }
    private func sessions(_ pairs: [Int: Int]) { for (pid, session) in pairs { machine.sessions[n(pid)] = n(session) } }

    // MARK: - One look

    func testTheRunItsChildrenAndTheirsAreTakenAndNoOneElse() {
        base()
        machine.add(9, parent: 21, started: 40)
        machine.add(21, parent: 20)
        XCTAssertEqual(once()?.sorted(), [9, 20, 21])
        // Not this look's runner or guard, what the guard starts, or a bystander, in the runner's group or not.
        base()
        machine.add(12, parent: 11, group: 11, started: 30)
        machine.add(30, started: 30)
        machine.add(31, group: 10, started: 31)
        XCTAssertEqual(once(), [20])
    }

    func testOneSeenBeforeIsTakenAndANumberUsedAgainIsNot() {
        base()
        machine.add(25)
        XCTAssertEqual(once(seen(25)), [20, 25])
        machine.add(25, started: 59)
        XCTAssertEqual(once(seen(25)), [20])
        // The run itself, its number another's.
        base()
        machine.add(20, started: 59)
        XCTAssertEqual(once(seen(20)), [])
        base()
        machine.add(25, started: 59)
        machine.add(26)
        XCTAssertEqual(once(held: [25: 25, 26: 26]), [20, 26])
    }

    func testAGroupIsAllOfItOnlyWhereOneOfTheRunsStartedItAndOneIsStillInIt() {
        base()
        machine.add(26, group: 25)
        machine.add(27, group: 25)
        var kept = seen(26)
        kept.led = [n(25)]
        XCTAssertEqual(once(kept), [20, 26, 27])
        XCTAssertEqual(once(seen(26)), [20, 26], "only joined")
        // The group's number used again.
        base()
        machine.add(25, started: 58)
        machine.add(27, group: 25, started: 59)
        XCTAssertEqual(once(kept), [20])
        // One ended and not yet waited for has nothing to end.
        base()
        machine.add(25, ended: true)
        XCTAssertEqual(once(seen(25)), [20])
    }

    func testASessionTheRunBeganIsItsOwn() {
        base()
        machine.add(25, group: 99)
        sessions([20: 20, 25: 20])
        XCTAssertEqual(once(), [20, 25], "its parent and group gone")
        // The run itself gone: what is still in its session.
        machine.processes[n(20)] = nil
        XCTAssertEqual(once(), [25])
        // One begun by what the run started, and kept.
        base()
        machine.add(22, parent: 20)
        machine.add(26, group: 99)
        sessions([22: 22, 26: 22])
        var kept = Tracked()
        XCTAssertEqual(look(&kept)?.sorted(), [20, 22, 26])
        XCTAssertEqual(kept.begun[n(22)], at(22))
        // One kept from an earlier look, its first one gone.
        base()
        machine.add(25, group: 99)
        sessions([25: 30])
        XCTAssertEqual(once(Tracked(begun: [n(30): at(30)])), [20, 25])
        // Its number used again.
        base()
        machine.add(30, started: 59)
        machine.add(31, group: 30, started: 59)
        sessions([30: 30, 31: 30])
        XCTAssertEqual(once(Tracked(begun: [n(30): at(30)])), [20])
        // Before the run has a session of its own, nothing else in the one it is in.
        base()
        machine.add(40, group: 10)
        sessions([10: 10, 20: 10, 40: 10])
        XCTAssertEqual(once(), [20])
        // One with nothing in it is forgotten.
        base()
        kept = Tracked(begun: [n(30): at(30)])
        XCTAssertEqual(look(&kept), [20])
        XCTAssertNil(kept.begun[n(30)])
    }

    func testTheRunsNumberOnceEmptyIsNeverTakenForItsAgain() {
        base()
        machine.processes[n(20)] = nil
        var kept = Tracked()
        XCTAssertEqual(look(&kept), [])
        machine.add(25, group: 99)
        sessions([25: 20])
        XCTAssertEqual(look(&kept), [])
    }

    func testNoTableOrNoNumberIsNoAnswerAndWhatWasKnownStays() {
        base()
        machine.table = false
        XCTAssertNil(once())
        machine.table = true
        for run in [pid_t(0), 1, -7_000_020, 1_000_000_000] {
            let who = Tracker.Who(run: run, runner: n(10), me: n(11), origin: 1)
            XCTAssertNil(Tracker.look(table: machine.system.table()!, session: { _ in 0 }, held: [:], who: who, kept: Tracked()))
        }
        // A table without the one looking is a part of one.
        machine.processes[n(11)] = nil
        XCTAssertNil(once())
    }

    func testProcessesZeroAndOneAndStrangersWithOddParentsAreNeverTaken() {
        base()
        machine.add(21, parent: 20)
        let odd = [(pid_t(0), pid_t(0), pid_t(0)), (1, 1, 1), (n(30), 0, 0), (n(31), 1, 1), (n(32), n(32), n(32)), (n(33), n(34), n(34)), (n(34), n(33), n(33))]
        for (pid, parent, group) in odd { machine.processes[pid] = Proc(pid: pid, parent: parent, group: group, started: at(31)) }
        var kept = Tracked(seen: [0: at(31), 1: at(31)])
        let system = machine.system
        let who = Tracker.Who(run: n(20), runner: n(10), me: n(11), origin: 1)
        for sessions in [system.session, { _ in 0 }] {
            let look = Tracker.look(table: system.table()!, session: sessions, held: [0: at(31), 1: at(31)], who: who, kept: kept)
            XCTAssertEqual(numbers(look?.found ?? []), [20, 21])
        }
        kept = Tracked()
        XCTAssertEqual(once(kept), [20, 21])
    }

    // MARK: - By its parent alone

    /// Gradle's shape: a daemon with a session and a group of its own, which the run's child started, a
    /// worker of its, and Kotlin's daemon in that session, its parent gone.
    private func daemon(parent: Int = 21) {
        base()
        if parent != 1 { machine.add(21, parent: 20) }
        machine.add(50, parent: parent, started: 30)
        machine.add(51, parent: 50, group: 50, started: 31)
        machine.add(52, group: 50, started: 32)
        sessions([50: 50, 51: 50, 52: 50])
    }

    func testADaemonIsTakenByItsParentAndItsSession() {
        daemon()
        var kept = Tracked()
        XCTAssertEqual(look(&kept), [20, 21, 50, 51, 52])
        // And once what started it has ended.
        machine.processes[n(21)] = nil
        machine.processes[n(50)]!.parent = 1
        XCTAssertEqual(look(&kept), [20, 50, 51, 52])
        // One that started at the same instant as its parent.
        base()
        machine.add(21, parent: 20)
        machine.add(50, parent: 21, started: 21)
        XCTAssertEqual(once(), [20, 21, 50])
    }

    func testOneOlderThanItsParentOrTheRunIsNamedAndNeverTaken() {
        func doubted(_ setUp: () -> Void, held: [Int: Int] = [:]) -> (taken: [Int], named: [Int]) {
            base()
            setUp()
            let system = machine.system
            let look = Tracker.look(table: system.table()!, session: system.session, held: Dictionary(uniqueKeysWithValues: held.map { (n($0.key), at($0.value)) }),
                                    who: .init(run: n(20), runner: n(10), me: n(11), origin: 1), kept: Tracked())!
            return (numbers(look.found), numbers(look.unsure))
        }
        // From before the run, its parent said to be the run, and another in its session.
        var result = doubted { machine.add(60, parent: 20, started: 19); machine.add(63, parent: 60, started: 40) }
        XCTAssertEqual(result.taken, [20])
        XCTAssertEqual(result.named, [60])
        // Older than the parent it is shown under.
        result = doubted { machine.add(21, parent: 20); machine.add(61, parent: 21, started: 20) }
        XCTAssertEqual(result.named, [61])
        // Older than the run alone, under one that holds the mark and is older still.
        result = doubted({ machine.add(55, started: 10); machine.add(56, parent: 55, started: 12) }, held: [55: 10])
        XCTAssertEqual(result.taken, [20, 55])
        XCTAssertEqual(result.named, [56])
        // One whose start isn't known.
        result = doubted { machine.add(62, parent: 20); machine.processes[n(62)]!.started = 0 }
        XCTAssertEqual(result.named, [62])
    }

    func testTheRunsNumberUsedAgainAndARunOverBeforeTheFirstLook() {
        base()
        machine.add(20, parent: 10, started: 59)
        XCTAssertEqual(once(Tracked(begun: [n(20): at(20)])), [])
        // What it left in its session, and a daemon of that one's, are younger than the runner.
        base()
        machine.processes[n(20)] = nil
        machine.add(21, group: 20)
        machine.add(50, parent: 21, started: 30)
        sessions([21: 20, 50: 50])
        XCTAssertEqual(once(), [21, 50])
    }

    func testOneItCouldntTellIsNamedUntilItsNumberIsAnothers() {
        base()
        machine.add(60, started: 5)
        var kept = Tracked(unsure: [n(60): at(5)])
        XCTAssertEqual(look(&kept), [20])
        XCTAssertEqual(kept.unsure, [n(60): at(5)])
        machine.add(60, started: 45)
        XCTAssertEqual(look(&kept), [20])
        XCTAssertEqual(kept.unsure, [:])
    }

    // MARK: - What started the run

    func testItIsAloneOnlyWhenWhatStartedItHasGone() {
        base()
        var kept = Tracked()
        func state(parent: pid_t) -> Tracker.State {
            machine.processes[n(10)]!.parent = parent
            let system = machine.system
            let look = Tracker.look(table: system.table()!, session: system.session, held: [:], who: .init(run: n(20), runner: n(10), me: n(11), origin: 1), kept: kept)!
            kept = look.kept
            return look.state
        }
        XCTAssertEqual(state(parent: 1), .here)
        XCTAssertEqual(state(parent: n(99)), .alone)
        XCTAssertEqual(state(parent: n(10)), .here)
        machine.processes[n(11)]!.parent = 1
        XCTAssertEqual(state(parent: 1), .gone)
    }

    func testEveryParentUpToTheFirstMakeIsWatched() {
        base()
        machine.add(12, parent: 13, name: "bash")
        machine.add(13, parent: 14, name: "gnumake")
        machine.add(14, parent: 15, name: "make")
        machine.add(15)
        machine.add(10, parent: 12)
        var kept = Tracked()
        _ = look(&kept, origin: 12)
        XCTAssertEqual(Set(kept.above!.keys), [n(12), n(13), n(14)])
        machine.processes[n(14)] = nil
        let system = machine.system
        XCTAssertEqual(Tracker.look(table: system.table()!, session: system.session, held: [:], who: .init(run: n(20), runner: n(10), me: n(11), origin: n(12)), kept: kept)?.state, .alone)
    }

    /// A table whose parents go round once kept a walk going until it had taken 10 GB.
    func testParentsThatGoRoundEndTheWalkAndAreSaid() {
        for parents in [[10], [12, 13, 12], [12, 13, 14, 12]] {
            base()
            let first = parents[0]
            machine.add(10, parent: first)
            for (index, pid) in parents.dropLast().enumerated() where parents.count > 1 { machine.add(pid, parent: parents[index + 1]) }
            let system = machine.system
            let look = Tracker.look(table: system.table()!, session: system.session, held: [:], who: .init(run: n(20), runner: n(10), me: n(11), origin: n(first)), kept: Tracked())!
            XCTAssertTrue(look.round, "\(parents)")
            XCTAssertEqual(numbers(look.found), [20])
        }
        // The run its own parent, its child and the next each other's: taken by the mark.
        base()
        machine.add(20, parent: 20)
        machine.add(21, parent: 22)
        machine.add(22, parent: 21)
        XCTAssertEqual(once(held: [20: 20, 21: 21, 22: 22])?.sorted(), [20, 21, 22])
    }

    // MARK: - What is ended, and what is asked about again

    func testADaemonToSpareOrOneWithNoCommandLineIsNotEnded() {
        base()
        let daemon = machine.add(50, parent: 20), child = machine.add(51, parent: 50)
        let found = [machine.processes[n(20)]!, daemon, child]
        func parts(_ words: [String]?) -> [[Int]] {
            machine.arguments[n(50)] = words
            let parts = Tracker.parts(found, arguments: machine.system.arguments, spare: Closer.always).parts
            return [numbers(parts.end), numbers(parts.left), numbers(parts.unread)]
        }
        XCTAssertEqual(parts(["/example/adb", "-L", "tcp:5037", "fork-server", "server"]), [[20], [50, 51], []])
        for none in [nil, [], [""]] as [[String]?] { XCTAssertEqual(parts(none), [[20], [], [50, 51]]) }
        machine.arguments = [:]
        XCTAssertEqual(parts(nil), [[], [], [20, 50, 51]])
    }

    /// What is to be spared may be named in the command's own words, and all it started would then be too.
    func testTheCommandItselfIsNeverOneToSpare() {
        aRun()
        machine.add(50, parent: 20, words: ["/example/daemon-x"])
        machine.add(51, parent: 50, words: ["/example/helper"])
        machine.arguments[n(20)] = ["bash", "run", "daemon-x"]
        let closer = closer()
        closer.spare = ["daemon-x"]
        XCTAssertTrue(closer.close(.stop))
        XCTAssertEqual(Set(machine.processes.keys), Set([10, 11, 30, 33, 34, 50, 51].map(n)), "\(machine.sent)")
        XCTAssertEqual(said, ["left running, as other work may share it: daemon-x (pid \(n(50))), helper (pid \(n(51)))"])
    }

    /// A guard that was killed before it was told of the run: what takes over was told.
    func testWhoTakesOverKeepsTheRunItWasToldOf() {
        aRun()
        machine.holders = []
        let closer = closer(mark: [])
        closer.take(over: Closer.Saved())
        XCTAssertEqual(closer.who.run, n(20))
        closer.close(.stop)
        XCTAssertEqual(Set(machine.processes.keys), Set([10, 11, 30, 33, 34].map(n)), "\(machine.sent)")
        closer.take(over: Closer.Saved(run: n(21)))
        XCTAssertEqual(closer.who.run, n(21))
    }

    /// The table can't be had as the mark's holders are asked about, and can a moment later.
    func testASweepWhoseFirstTableFailsSaysItCouldntAsk() {
        base()
        machine.processes[n(20)] = nil
        machine.holders = [n(11)]
        var system = machine.system, asked = 0
        let table = system.table
        system.table = { asked += 1; return asked == 3 ? nil : table() }
        let closer = Closer(who: .init(run: n(20), runner: n(10), me: n(11), origin: 1), mark: (200, FileID(device: 1, inode: 2)), spare: [], system: system)
        closer.say = { self.said.append($0) }
        XCTAssertFalse(closer.close(.ended))
        XCTAssertEqual(asked, 4, "each of two sweeps asks for it twice")
        XCTAssertEqual(said, ["couldn't ask the system which processes are the run's, so some may be left running"])
    }

    func testAProgramIsNamedByItselfAndWhatItRuns() {
        for (words, name) in [(["/bin/bash", "/tmp/run", "-x"], "bash /tmp/run"), (["make", "check"], "make check"), (["python3.12", "a.py"], "python3.12 a.py"),
                              (["/usr/bin/perl", "-e", "secret"], "perl"), (["make", "KEY=secret"], "make"), (["/example/tool", "secret"], "tool"),
                              (["a\nb"], "a b")] {
            XCTAssertEqual(Tracker.name(words), name)
        }
        for (seconds, said) in [(5, "00:05"), (65, "01:05"), (3605, "01:00:05"), (90061, "01-01:01:01")] { XCTAssertEqual(Tracker.elapsed(seconds), said) }
        XCTAssertEqual(Processes.parse([2, 0, 0, 0] + Array("/bin/x\u{0}\u{0}\u{0}x\u{0}a\u{0}KEY=secret\u{0}".utf8)), ["x", "a"])
        XCTAssertNil(Processes.parse([3, 0, 0, 0] + Array("/bin/x\u{0}x\u{0}".utf8)))
    }

    // MARK: - A whole stop

    private func closer(mark held: [Int] = [20, 21, 22]) -> Closer {
        machine.holders = Set((held + [11]).map(n))
        let closer = Closer(who: .init(run: n(20), runner: n(10), me: n(11), origin: 1), mark: (200, FileID(device: 1, inode: 2)), spare: [], system: machine.system)
        closer.say = { self.said.append($0) }
        return closer
    }
    /// The run, its two children, and strangers whose parent and group are nothing, 0, 1 or each other's.
    private func aRun() {
        base()
        machine.add(21, parent: 20, group: 20)
        machine.add(22, parent: 20)
        machine.add(30, started: 30)
        machine.add(33, parent: 34, group: 34)
        machine.add(34, parent: 33, group: 33)
    }
    private func sentTo() -> Set<Int> { Set(machine.sent.map { abs(Int($0.split(separator: " ")[1])!) - 7_000_000 }) }
    private func sent(_ signal: String) -> Set<Int> { Set(machine.sent.filter { $0.hasPrefix(signal + " ") }.map { Int($0.split(separator: " ")[1])! - 7_000_000 }) }
    /// What a KILL alone ends.
    private func deaf() { machine.does = { machine, to, signal in if signal == SIGKILL { machine.processes[to] = nil } } }

    func testEverySignalOfAStopIsForTheRunsOwn() {
        for how in [Closer.How.stop, .ended] {
            for answers in [true, false] {
                setUp()
                aRun()
                deaf()
                let closer = closer()
                closer.sweep()
                machine.table = answers
                closer.close(how)
                XCTAssertFalse(machine.sent.isEmpty)
                XCTAssertTrue(sentTo().isSubset(of: [20, 21, 22]), "\(machine.sent)")
                XCTAssertTrue(sent("KILL").isSuperset(of: [20, 21, 22]), "\(how) \(answers) \(machine.sent)")
            }
        }
    }

    func testAStopWithNoAnswerAtAllSignalsNoOneAndSaysItCouldntAsk() {
        aRun()
        machine.table = false
        XCTAssertFalse(closer().close(.stop))
        XCTAssertEqual(machine.sent, [])
        XCTAssertEqual(said, ["couldn't ask the system which processes are the run's, so some may be left running"])
    }

    func testANumberUsedAgainSinceTheLookGetsNoSignalAndAGroupGetsOneTERM() {
        aRun()
        let closer = closer()
        closer.sweep()
        // Every look fails from here, and the numbers are other processes' by now.
        machine.table = false
        for pid in [20, 21, 22] { machine.add(pid, started: 500) }
        XCTAssertFalse(closer.close(.stop))
        XCTAssertEqual(machine.sent, [])
        // The same processes still: the run's own group gets the TERM, all at once.
        setUp()
        aRun()
        self.closer().close(.stop)
        XCTAssertEqual(machine.sent.first, "TERM \(-n(20))")
    }

    func testAStrangerTheTableShowsAsTheRunsChildIsLeftAndNamed() {
        aRun()
        machine.add(60, parent: 20, started: 5, name: "x")
        let closer = closer()
        XCTAssertFalse(closer.close(.stop))
        XCTAssertFalse(sentTo().contains(60), "\(machine.sent)")
        XCTAssertEqual(said, ["left running, as it couldn't tell whether it is the run's: x (pid \(n(60)))"])
    }

    func testDaemonsWithNoCommandLineGetNoSignalNorDoesAGroupOneIsIn() {
        aRun()
        machine.add(50, parent: 21, started: 30, name: "Gradle Daemon", words: nil)
        machine.add(53, parent: 20, group: 20, started: 33, words: nil)
        sessions([50: 50])
        XCTAssertFalse(closer().close(.stop))
        XCTAssertTrue(sentTo().isSubset(of: [20, 21, 22]), "\(machine.sent)")
        XCTAssertEqual(sent("TERM"), [20, 21, 22])
        XCTAssertEqual(said, ["left running, as the system didn't say whether other work may share it: Gradle Daemon (pid \(n(50))), x (pid \(n(53)))"])
    }

    /// Nothing stays suspended: one whose command line isn't told once it is held goes on.
    func testOneNoLongerToBeEndedOnceHeldGoesOn() {
        aRun()
        machine.does = { machine, to, signal in
            if signal == SIGSTOP, to == self.n(21) { machine.arguments[to] = nil }
            if signal == SIGKILL { machine.processes[to] = nil }
        }
        XCTAssertFalse(closer().close(.stop))
        XCTAssertTrue(machine.sent.contains("STOP \(n(21))"))
        XCTAssertTrue(machine.sent.contains("CONT \(n(21))"))
        XCTAssertFalse(sent("KILL").contains(21))
        XCTAssertNotNil(machine.processes[n(21)])
    }

    func testEachIsHeldStillBeforeItsKILLAndLeftBehindHeldOnesGoOn() {
        aRun()
        // Even KILL does nothing: each that was held goes on all the same.
        machine.does = { _, _, _ in }
        let closer = closer()
        var saved: [Closer.Saved] = []
        closer.save = { saved.append($0) }
        XCTAssertFalse(closer.close(.stop))
        XCTAssertTrue(saved.contains { $0.held.count == 3 })
        XCTAssertTrue(said.contains { $0.hasPrefix("couldn't end: ") }, "\(said)")
        let last = machine.sent.last { $0.hasSuffix(" \(n(22))") }
        XCTAssertEqual(last, "KILL \(n(22))", "a KILL ends a held one whenever it lands")
    }

    func testWhatWasRunningIsListedAndNoCommandLineIsWritten() throws {
        aRun()
        machine.arguments[n(22)] = ["perl", "-e", "made-up-secret"]
        machine.arguments[n(21)] = ["/example/tool", "--password", "made-up-secret"]
        let closer = closer()
        closer.running = "\(try scratch())/running"
        var saved = Data()
        closer.save = { saved.append(try! JSONEncoder().encode($0)) }
        closer.close(.stop)
        let list = try String(contentsOfFile: closer.running!, encoding: .utf8)
        // The longest running first: its number, its parent's, for how long and its name.
        XCTAssertEqual(list, "\(n(20))\t\(n(10))\t16:20\tjob\n\(n(21))\t\(n(20))\t16:19\ttool\n\(n(22))\t\(n(20))\t16:18\tperl\n")
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("made-up-secret"))
        XCTAssertFalse(said.joined().contains("made-up-secret"))
    }

    func testARunThatEndedSaysWhatItLeftAndSparesADaemonOfGradles() {
        base()
        machine.processes[n(20)] = nil
        machine.add(21, group: 20)
        machine.add(50, group: 99, words: ["java", Closer.whenEnded[0]])
        machine.holders = [n(11), n(21), n(50)]
        let closer = closer(mark: [21, 50])
        XCTAssertTrue(closer.close(.ended))
        XCTAssertEqual(sentTo(), [21])
        XCTAssertEqual(said, ["the run ended and left these running, so they are ended now: job (pid \(n(21)))", "left running, as other work may share it: java (pid \(n(50)))"])
        // Stopped, one the run started may be running its tests, so it goes too.
        setUp()
        aRun()
        machine.add(50, parent: 20, words: ["java", Closer.whenEnded[0]])
        self.closer().close(.stop)
        XCTAssertTrue(sentTo().contains(50))
    }

    // MARK: - The limit's clock

    private func keep(limit: Int?, heard: @escaping (Double) -> (how: Closer.How?, gone: Bool)) -> Bool {
        var over = false
        let closer = closer()
        closer.look()
        Limit.keep(closer, limit: limit, system: machine.system, heard: heard) { over = true }
        return over
    }

    func testTheLimitsClockGoesOnWhenAskingForTheProcessesFails() {
        aRun()
        machine.table = false
        XCTAssertTrue(keep(limit: 5) { self.machine.time += max($0, 0.1); return (nil, false) })
        XCTAssertEqual(machine.time, 5, accuracy: 0.5)
    }

    func testACommandThatEndedJustBeforeItsLimitIsWaitedForToBeSaidSo() {
        aRun()
        machine.processes[n(20)] = nil
        var calls = 0
        XCTAssertFalse(keep(limit: 1) { _ in
            calls += 1
            self.machine.time += 0.6
            return (calls > 3 ? .ended : nil, false)
        })
    }

    func testARunThatEndedInALookThatRanPastItsLimitIsNotOverIt() {
        aRun()
        var calls = 0
        XCTAssertFalse(keep(limit: 50) { _ in
            calls += 1
            self.machine.time += 100
            return (calls > 1 ? .ended : nil, false)
        })
    }
}
