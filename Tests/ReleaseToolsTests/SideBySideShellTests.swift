import XCTest
@testable import ReleaseTools

/// scripts/side-by-side.sh, whose jobs a shell forks, and bin/side-by-side, each run for real on the
/// program the tests built.
final class SideBySideShellTests: KitTestCase {
    private static let bash = Programs.find("bash", path: Repo.path)!

    /// Each job is the file job-NAME, and `note` records the shell it is in.
    /// What the test's process happens to hold as fd 9 is no part of a case.
    private static let head = """
    exec 9>&-
    set -euo pipefail
    . "$KIT/scripts/side-by-side.sh"
    note() { echo "$(exec /bin/dash -c 'echo $PPID')" >>"$R/pids"; }
    until_lines() { while [ "$(cat "$R/$1" 2>/dev/null | wc -l)" -lt "$2" ]; do sleep 0.05; done; }
    rk_job() { . "$R/job-$1"; }
    result() { echo "status=$1 failed=${RK_FAILED[*]-} stopped=${RK_STOPPED[*]-}" >"$R/result"; trap -p INT >>"$R/result"; }

    """
    /// A job that stays, with a child of its own: both recorded.
    private let stays = "sleep 900 &\necho $! >>\"$R/pids\"\nnote\nwait"

    private func job(_ name: String, _ body: String) throws { try write("\(folder)/job-\(name)", body) }

    private func drive(_ body: String, name: String = "run", _ more: [String: String] = [:]) throws -> pid_t {
        try FileManager.default.createDirectory(atPath: "\(folder)/logs", withIntermediateDirectories: true)
        try write("\(folder)/driver", Self.head + body)
        return try start([Self.bash, "\(folder)/driver"], name: name, more)
    }

    /// A whole run of JOBS: the script's own status.
    @discardableResult
    private func run(_ jobs: String, before: String = "", after: String = "", _ more: [String: String] = [:]) throws -> Int32 {
        wait(try drive("\(before)\nset +e\nrk_side_by_side \(jobs)\nstatus=$?\nset -e\nresult $status\n\(after)", more))
    }
    private var out: String { read("run.out") }
    private var err: String { read("run.err") }
    private var result: String { read("result") }

    func testAHooksJobsSeeItsShellAndTheCallerGetsItBack() throws {
        for name in ["a", "b"] { try job(name, "echo \"$mine in \(name)\"\nif { true >&9; } 2>/dev/null; then echo 'fd 9 open'; else echo 'fd 9 closed'; fi\necho 'own stderr' >&2\nif read -r l; then echo \"read $l\"; else echo 'no input'; fi") }
        XCTAssertEqual(try run("logs a b", before: "mine=seen\ntrap 'echo mine' INT"), 0, err)
        XCTAssertEqual(result, "status=0 failed= stopped=\ntrap -- 'echo mine' SIGINT\n")
        XCTAssertEqual(read("logs/a.log"), "seen in a\nfd 9 closed\nown stderr\nno input\n")
        XCTAssertTrue(out.contains("2 jobs passed side by side in "), out)
        XCTAssertNotNil(read("logs/a.status").range(of: "^0 [0-9]+\n$", options: .regularExpression))
        XCTAssertEqual(err, "")

        // The caller's own fd 9 stays its jobs', and a grace that is no number is said.
        try job("a", "echo 'to fd 9' >&9")
        XCTAssertEqual(try run("logs a", before: "exec 9>\"$R/nine\"", ["RK_SIDE_BY_SIDE_GRACE": "soon"]), 0, err)
        XCTAssertEqual(read("nine"), "to fd 9\n")
        XCTAssertTrue(out.contains("The stop grace \"soon\" isn't a whole number of seconds"), out)
        XCTAssertTrue(out.contains("1 job passed side by side in "), out)
        XCTAssertEqual(err, "")
    }

    func testAFailingCommandFailsItsJob() throws {
        try job("good", "echo fine")
        try job("bad", "echo \"the bad one's words\"\nfalse\necho never")
        XCTAssertEqual(try run("logs good bad"), 0, err)
        XCTAssertEqual(result, "status=1 failed=bad stopped=\n")
        XCTAssertTrue(out.contains("    bad FAILED in "), out)
        XCTAssertTrue(out.contains("(exit 1)\n"), out)
        XCTAssertTrue(out.contains("the bad one's words\n"), out)
        XCTAssertFalse(out.contains("never"))
        XCTAssertEqual(err, "")

        // A caller under set -e that calls it bare ends with the run's status, past its whole report.
        try job("bad", "i=0; while [ $i -lt 4000 ]; do echo \"FAIL case $i of a long run, with enough words to fill a pipe\"; i=$((i+1)); done; false")
        XCTAssertEqual(wait(try drive("rk_side_by_side logs bad\necho went on")), 1)
        XCTAssertTrue(out.contains("    ... and 3940 more\n"), String(out.suffix(2000)))
        XCTAssertTrue(out.hasSuffix("s: bad. Logs: logs\n"), String(out.suffix(200)))
    }

    /// Bash's own line from a fork goes nowhere; the job's shell's lines still reach the caller.
    func testTracedBashsLineFromAForkReachesNoOne() throws {
        try job("loud", "echo quiet")
        XCTAssertEqual(try run("logs loud", before: "set -x"), 0)
        XCTAssertFalse(err.contains("rk_sbs_run loud "), err)
        XCTAssertTrue(err.contains("rk_sbs_status=0"), err)
    }

    func testALogThatCantBeWrittenFailsTheJobAndBashSaysWhy() throws {
        try job("loud", "echo never")
        try FileManager.default.createDirectory(atPath: "\(folder)/logs", withIntermediateDirectories: true)
        try write("\(folder)/logs/loud.log", "")
        XCTAssertEqual(chmod("\(folder)/logs/loud.log", 0o444), 0)
        XCTAssertEqual(try run("logs loud"), 0)
        XCTAssertEqual(result, "status=1 failed=loud stopped=\n")
        XCTAssertTrue(err.contains("loud.log: Permission denied"), err)
    }

    func testItRefusesWhereItCantRun() throws {
        try job("a", "echo ran")
        XCTAssertEqual(wait(try drive("if rk_side_by_side logs a; then :; else result $?; fi")), 0)
        XCTAssertTrue(err.contains("side-by-side: can't run jobs here: bash would let a failing command inside one pass unseen\n    call rk_side_by_side bare"), err)
        XCTAssertEqual(result, "status=2 failed= stopped=\n")
        XCTAssertFalse(exists("logs/a.log"))
        for (words, said) in [("logs", "nothing to run: give a folder for the logs, then each job's name"),
                              ("missing a", "the folder for the logs, missing, doesn't exist"), ("logs a a", "a is named twice; each job runs once")] {
            XCTAssertEqual(try run(words), 0)
            XCTAssertTrue(err.contains("side-by-side: \(said)\n"), err)
            XCTAssertTrue(result.hasPrefix("status=2 "), result)
        }
        XCTAssertEqual(try run("logs a", before: "unset -f rk_job"), 0)
        XCTAssertTrue(err.contains("side-by-side: nothing says how to run a job\n    define rk_job NAME"), err)
    }

    func testAJobEndedByKILLIsSaidWithItsStatusWhileTheOtherRuns() throws {
        try job("dies", "kill -KILL 0")
        try job("other", "until_lines run.out 1")
        XCTAssertEqual(try run("logs other dies"), 0, err)
        XCTAssertTrue(out.hasPrefix("    dies FAILED in "), out)
        XCTAssertTrue(out.contains("(exit 137)"), out)
        XCTAssertEqual(result, "status=1 failed=dies stopped=\n")
    }

    func testAFirstFailureStopsTheRest() throws {
        try job("long1", "trap 'exit 143' TERM\n\(stays)")
        try job("long2", "trap 'exit 143' TERM\n\(stays)")
        try job("bad", "until_lines pids 4\nexit 4")
        XCTAssertEqual(try run("--stop-on-failure logs long1 bad long2", ["RK_SIDE_BY_SIDE_GRACE": "600"]), 0, err)
        XCTAssertEqual(result, "status=1 failed=bad stopped=long1 long2\n")
        XCTAssertTrue(out.contains("1 of 3 jobs failed side by side in "), out)
        XCTAssertEqual(err, "")
        noneAlive(4)
    }

    /// The nested run leaves job control off, so what the job runs after it stays in the job's group.
    func testAJobThatRanARunOfItsOwnIsStoppedWithWhatItRanAfter() throws {
        try job("inner", "true")
        try job("nest", """
        mkdir "$R/inner-logs"
        set +e
        rk_side_by_side "$R/inner-logs" inner >"$R/inner-out"
        echo "nested status $?" >>"$R/inner-out"
        set -e
        case "$-" in *m*) echo "job control on" ;; *) echo "job control off" ;; esac
        /bin/bash -c 'echo $$ >>"$R/pids"; exec sleep 900'
        """)
        try job("bad", "until_lines pids 1\nexit 4")
        XCTAssertEqual(try run("--stop-on-failure logs nest bad", ["RK_SIDE_BY_SIDE_GRACE": "600"]), 0, err)
        XCTAssertEqual(result, "status=1 failed=bad stopped=nest\n")
        XCTAssertTrue(read("inner-out").hasSuffix("nested status 0\n"), read("inner-out"))
        XCTAssertEqual(read("logs/nest.log"), "job control off\n")
        noneAlive(1)
    }

    func testANestedRunStoppedMidwaySaysSoOnceAndEndsAtOnce() throws {
        for name in ["x", "y"] { try job(name, stays) }
        try job("nest", "mkdir \"$R/inner-logs\"\nset +e\nrk_side_by_side \"$R/inner-logs\" x y >>\"$R/inner-out\"")
        try job("bad", "until_lines pids 4\nexit 4")
        XCTAssertEqual(try run("--stop-on-failure logs nest bad", ["RK_SIDE_BY_SIDE_GRACE": "600"]), 0, err)
        XCTAssertEqual(result, "status=1 failed=bad stopped=nest\n")
        XCTAssertEqual(read("inner-out").components(separatedBy: "Interrupted").count, 2, read("inner-out"))
        XCTAssertTrue(read("inner-out").contains("Interrupted: stopped x, y. Logs: \(folder)/inner-logs\n"), read("inner-out"))
        XCTAssertFalse(out.contains("Interrupted"))
        noneAlive(4)
    }

    /// INT to the caller's group, as Ctrl-C sends it; TERM and HUP to the caller alone. Each job is in a
    /// group of its own, so only the caller hears them.
    func testAnInterruptStopsEveryJobAndEndsTheCallerByItsSignal() throws {
        for name in ["a", "b"] { try job(name, stays) }
        for (signal, group, jobs) in [(SIGINT, true, "a b"), (SIGTERM, false, "a b"), (SIGHUP, false, "a")] {
            try? FileManager.default.removeItem(atPath: "\(folder)/pids")
            let caller = try drive("rk_side_by_side logs \(jobs)\necho went on")
            let count = jobs.split(separator: " ").count * 2
            waitFor("pids", count)
            kill(group ? -caller : caller, signal)
            XCTAssertEqual(wait(caller), 128 + signal)
            XCTAssertTrue(out.contains("Interrupted: stopped \(jobs.replacingOccurrences(of: " ", with: ", ")). Logs: logs\n"), out)
            XCTAssertFalse(out.contains("went on"))
            XCTAssertEqual(err, "")
            noneAlive(count)
        }
    }

    func testAStopWhileItsJobsIgnoreTERMIsWhole() throws {
        for name in ["a", "b"] { try job(name, "trap '' TERM\nsleep 900 &\necho $! >>\"$R/pids\"\nnote\nwhile :; do wait || true; done") }
        let caller = try drive("rk_side_by_side logs a b", ["RK_SIDE_BY_SIDE_GRACE": "2"])
        waitFor("pids", 4)
        kill(caller, SIGTERM)
        XCTAssertEqual(wait(caller), 143)
        XCTAssertTrue(out.contains("Interrupted: stopped a, b. Logs: logs\n"), out)
        XCTAssertEqual(err, "")
        noneAlive(4)
    }

    func testTheCallersOwnTrapRunsOnceEveryJobHasStopped() throws {
        try job("a", stays)
        var caller = try drive("trap 'echo trapped >\"$R/caller\"; exit 7' INT\nrk_side_by_side logs a")
        waitFor("pids", 2)
        kill(-caller, SIGINT)
        XCTAssertEqual(wait(caller), 7)
        XCTAssertEqual(read("caller"), "trapped\n")
        noneAlive(2)

        try FileManager.default.removeItem(atPath: "\(folder)/pids")
        caller = try drive("trap 'echo trapped >\"$R/caller\"' INT\nset +e\nrk_side_by_side logs a\nresult $?")
        waitFor("pids", 2)
        kill(-caller, SIGINT)
        XCTAssertEqual(wait(caller), 0)
        XCTAssertTrue(result.hasPrefix("status=130 failed= stopped=a\n"), result)
        noneAlive(2)
    }

    /// The signal lands as the first job is about to be forked: its shell finds the run interrupted.
    func testNoJobRunsAfterAnInterruptThatCameBeforeIt() throws {
        try job("a", "echo ran >\"$R/ran\"")
        let early = "set() { if [ \"$1\" = -m ] && [ ! -f \"$R/sent\" ]; then : >\"$R/sent\"; kill -TERM $$; fi; builtin set \"$@\"; }"
        XCTAssertEqual(wait(try drive("\(early)\nrk_side_by_side logs a")), 143, err)
        XCTAssertFalse(exists("ran"))
        try FileManager.default.removeItem(atPath: "\(folder)/sent")
        XCTAssertEqual(try run("logs a", before: "\(early)\ntrap 'echo went on >\"$R/caller\"' TERM"), 0, err)
        XCTAssertTrue(result.hasPrefix("status=130 "), result)
        XCTAssertFalse(exists("ran"))
        XCTAssertEqual(read("caller"), "went on\n")
    }

    func testACallerThatDiesLeavesNoJobRunning() throws {
        for name in ["a", "b"] { try job(name, stays) }
        let caller = try drive("rk_side_by_side logs a b")
        waitFor("pids", 4)
        let watchers = try XCTUnwrap(Processes.table()).filter { $0.parent == caller && $0.name == "releasekit" }
        XCTAssertEqual(watchers.count, 1)
        kill(caller, SIGKILL)
        XCTAssertEqual(wait(caller), 137)
        noneAlive(4)
        let until = System.real.clock() + 30
        func there() -> Bool { if case .there(let now) = System.real.one(watchers[0].pid) { return now.started == watchers[0].started && !now.ended }; return false }
        while there(), System.real.clock() < until { usleep(10_000) }
        XCTAssertFalse(there(), "its watcher goes with it")
        XCTAssertEqual(jobFolders, [], "and takes the run's folder")
    }
    private var jobFolders: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasPrefix("releasekit-jobs.") } }

    /// Killed right after a fork, before it has said which process its job is, and before its watcher looks.
    func testACallerKilledAsItStartsAJobLeavesNoneWaiting() throws {
        for name in ["a", "b"] { try job(name, "echo ran >>\"$R/ran\"\nsleep 900") }
        for (count, at) in ["job\\ *\\ a", "job\\ *\\ b", "end"].enumerated() {
            let killed = "echo() { case \"$*\" in \(at)) builtin echo \"$!\" >>\"$R/pids\"; kill -KILL $$ ;; esac; builtin echo \"$@\"; }"
            XCTAssertEqual(wait(try drive("\(killed)\nrk_side_by_side logs a b")), 137, at)
            let until = System.real.clock() + 30
            while !jobFolders.isEmpty, System.real.clock() < until { usleep(10_000) }
            XCTAssertEqual(jobFolders, [], at)
            noneAlive(count + 1)
            XCTAssertFalse(exists("ran"), at)
        }
    }

    /// A TERM right after a fork, its job's number not yet kept.
    func testAnInterruptJustAfterAForkStopsThatJob() throws {
        try job("a", "echo ran >\"$R/ran\"\nsleep 900")
        let late = "set() { builtin set \"$@\"; if [ \"$1\" = +m ] && [ ! -f \"$R/sent\" ] && [ \"$(exec /bin/dash -c 'echo $PPID')\" = $$ ]; then : >\"$R/sent\"; echo \"$!\" >\"$R/pids\"; kill -TERM $$; fi; }"
        XCTAssertEqual(wait(try drive("\(late)\nrk_side_by_side logs a")), 143, err)
        XCTAssertTrue(out.contains("Interrupted: stopped a. Logs: logs\n"), out)
        XCTAssertFalse(exists("ran"))
        noneAlive(1)
    }

    /// Each run around a job is told of its group, though the job leaves the folder the logs were named from.
    func testRunsNestedInRunsTellEachOfTheirGroups() throws {
        try job("inner", "true")
        try job("middle", "mkdir \"$R/inner-logs\"\ncd /\nrk_side_by_side \"$R/inner-logs\" inner")
        try job("outer", "mkdir \"$R/middle-logs\"\nrk_side_by_side middle-logs middle")
        XCTAssertEqual(try run("logs outer"), 0, err)
        let outer = read("logs/outer.groups").split(separator: "\n").map { $0.split(separator: " ")[0] }
        XCTAssertEqual(outer.count, 4, "\(outer)")
        XCTAssertEqual(outer.suffix(2), ["-\(outer[1].dropFirst())", "-\(outer[0].dropFirst())"], "the middle's, the inner's, then each ended")
        XCTAssertNotEqual(outer[0], outer[1])
        XCTAssertEqual(read("middle-logs/middle.groups").split(separator: "\n").map { $0.split(separator: " ")[0] }, [outer[1], outer[2]])
    }

    /// A run two runs deep, its job ignoring TERM: the outermost kills what the nested ones noted.
    func testAStopReachesRunsNestedThreeDeep() throws {
        try write("\(folder)/job-level", """
        depth=$((depth + 1))
        if [ "$depth" = 3 ]; then trap '' TERM; note; exec sleep 900; fi
        note
        mkdir -p "$R/deep$depth"
        rk_side_by_side "$R/deep$depth" level
        """)
        let caller = try drive("depth=0\nrk_side_by_side logs level", ["RK_SIDE_BY_SIDE_GRACE": "1"])
        waitFor("pids", 3)
        kill(caller, SIGTERM)
        XCTAssertEqual(wait(caller), 143, out + err)
        noneAlive(3)
    }

    func testAWatcherThatDiesHasTheShellStopItsJobs() throws {
        // Stands for the program: it passes the check, and its watch ends without a result.
        try write("\(folder)/dies", "#!/bin/sh\ncase $1 in side-by-side-check) exit 0 ;; *) while [ \"$(grep -c . \"$2/jobs\")\" -lt 3 ]; do sleep 0.05; done; exit 9 ;; esac")
        XCTAssertEqual(chmod("\(folder)/dies", 0o755), 0)
        for name in ["a", "b"] { try job(name, stays) }
        let environment = ["RK_PROGRAM_STORE": try store("\(folder)/dies")]
        try FileManager.default.createDirectory(atPath: "\(folder)/logs", withIntermediateDirectories: true)
        try write("\(folder)/driver", Self.head + "kill_limit=7\nset +e\nrk_side_by_side logs a b\nresult $?\necho \"limit=$kill_limit\" >>\"$R/result\"")
        XCTAssertEqual(wait(try start([Self.bash, "\(folder)/driver"], environment)), 0, err)
        XCTAssertEqual(result, "status=2 failed= stopped=\nlimit=9\n")
        XCTAssertTrue(err.contains("side-by-side: what watched the jobs ended before the run did, so every job was stopped\n"), err)
        noneAlive()
    }

    /// The watcher had ended a job's own shell, and gone before the KILL: what outlived that shell is stopped
    /// too, and what a job that had ended by itself left running is not.
    func testAWatcherThatDiesPartwayThroughAStopLeavesNothingOfThoseItStopped() throws {
        try write("\(folder)/dies", """
        #!/bin/bash
        [ "$1" != side-by-side-check ] || exit 0
        [ ! -f "$2/stop" ] || exit 9
        while [ "$(grep -c . "$2/jobs")" -lt 3 ]; do sleep 0.05; done
        exec 8<>"$2/go"; printf '\\n\\n' >&8
        while [ "$(cat "$R/pids" "$R/kept" 2>/dev/null | wc -l)" -lt 2 ] || [ ! -f "$R/logs/done.status" ]; do sleep 0.05; done
        while read -r _ pid name; do [ "$name" != stopped ] || kill -KILL "$pid"; done <"$2/jobs"
        exit 9
        """)
        XCTAssertEqual(chmod("\(folder)/dies", 0o755), 0)
        try job("stopped", "echo $BASHPID >>\"$R/pids\"\nexec sleep 900")
        try job("done", "sleep 30 &\necho $! >\"$R/kept\"")
        let more = ["RK_PROGRAM_STORE": try store("\(folder)/dies")]
        func goesOn(_ file: String) {
            guard let pid = pids(file).first, case .there(let left) = System.real.one(pid), !left.ended else { return XCTFail("the one in \(file) was ended") }
            Signals.send(SIGKILL, to: left, .real)
        }
        XCTAssertEqual(try run("logs stopped done", more), 0, err)
        XCTAssertEqual(result, "status=2 failed= stopped=\n")
        noneAlive(1)
        goesOn("kept")
        // A process with the job's number by now can only be a stranger, and so may the group be.
        for file in ["pids", "kept"] { try FileManager.default.removeItem(atPath: "\(folder)/\(file)") }
        XCTAssertEqual(try run("logs stopped done", before: "/bin/ps() { return 0; }", more), 0, err)
        goesOn("pids")
        goesOn("kept")
    }

    /// A KILL of a job that holds a run of its own would end what watches that run's jobs, so another watcher
    /// stops them all, by the notes of them.
    func testAWatcherThatDiesLeavesNoJobOfARunNestedInOneOfItsOwn() throws {
        try write("\(folder)/dies", """
        #!/bin/bash
        if [ "$1" != side-by-side-watch ] || [ -f "$2/stop" ] || ! mkdir "$R/first" 2>/dev/null; then exec '\(Self.built)' "$@"; fi
        while [ "$(grep -c . "$2/jobs")" -lt 2 ]; do sleep 0.05; done
        exec 8<>"$2/go"; echo >&8
        while [ "$(cat "$R/pids" 2>/dev/null | wc -l)" -lt 2 ]; do sleep 0.05; done
        exit 9
        """)
        XCTAssertEqual(chmod("\(folder)/dies", 0o755), 0)
        try job("deep", "trap '' TERM\n\(stays)")
        try job("nest", "mkdir \"$R/inner-logs\"\nrk_side_by_side \"$R/inner-logs\" deep")
        XCTAssertEqual(try run("logs nest", ["RK_PROGRAM_STORE": try store("\(folder)/dies"), "RK_SIDE_BY_SIDE_GRACE": "1"]), 0, err)
        XCTAssertEqual(result, "status=2 failed= stopped=\n")
        XCTAssertTrue(err.contains("side-by-side: what watched the jobs ended before the run did, so every job was stopped\n"), err)
        noneAlive(2)
    }

    func testTheShellsKillLimitGrowsByTheJobsItStarted() throws {
        try write("\(folder)/driver", Self.head + """
        unset kill_limit
        rk_sbs_raise_kill_limit 3; echo "unset $kill_limit"
        for had in 7 100 1 999999999 45 "" 0 012 -1 1.5 a 1234567890 " 5" "5 "; do kill_limit=$had; rk_sbs_raise_kill_limit 3; echo "<$had> $kill_limit"; done
        """)
        XCTAssertEqual(wait(try start([Self.bash, "\(folder)/driver"])), 0, err)
        XCTAssertEqual(out, "unset 23\n<7> 10\n<100> 103\n<1> 4\n<999999999> 1000000002\n<45> 48\n"
            + ["", "0", "012", "-1", "1.5", "a", "1234567890", " 5", "5 "].map { "<\($0)> 23\n" }.joined())
    }

    func testTheWatcherHoldsNothingOfTheCallers() throws {
        let held = try write("\(folder)/lock", ""), fd = open(held, O_RDONLY | O_CLOEXEC)
        defer { close(fd) }
        try FileManager.default.createDirectory(atPath: "\(folder)/dir", withIntermediateDirectories: true)
        let words = [Self.built, "side-by-side-watch", "\(folder)/dir", "--grace", "2", folder]
        guard case .success(let pid) = Spawn.start(words, environment: try environment(), place: .session, also: [(fd, 190)]) else { return XCTFail() }
        let file = try XCTUnwrap(Processes.file(fd))
        let until = System.real.clock() + 30
        while System.real.holds(pid, 190, file), System.real.clock() < until { usleep(10_000) }
        XCTAssertFalse(System.real.holds(pid, 190, file))
        try write("\(folder)/dir/jobs", "end")
        XCTAssertEqual(wait(pid), 0)
    }

    func testOnlyAPlainNumberAboveOneIsEverSignalledByTheShell() throws {
        let bad = ["", "0", "1", "00", "01", "012", "+5000000", "-5000000", " 5000000", "5000000 ", "x", "7.5", "*", "4294967296", "4294967297"]
        try write("\(folder)/driver", Self.head + "for n in \"$@\"; do ! rk_sbs_number \"$n\" || echo \"took <$n>\"; done")
        XCTAssertEqual(wait(try start([Self.bash, "\(folder)/driver"] + bad + ["7000020"])), 0, err)
        XCTAssertEqual(out, "took <7000020>\n")
    }

    // MARK: - bin/side-by-side

    func testMakeTargetsRunSideBySide() throws {
        try write("\(folder)/Makefile", """
        pass-a: ; @echo "pass-a ran in $$(pwd -P)"
        pass-b: ; @echo "pass-b ran"
        broken: ; @echo "broken's own words"; exit 3
        slow: ; @echo $$$$ >>"$$R/pids"; exec sleep 900
        given: ; @test "$(GIVEN)" = one
        check: ; @"$$KIT/bin/side-by-side" pass-a pass-b
        from-make: ; @"$$KIT/bin/side-by-side" given
        """)
        func side(_ words: [String], _ more: [String: String] = [:]) throws -> Int32 {
            wait(try start([Self.bash, "\(Self.root)/bin/side-by-side"] + words, more))
        }
        func left() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasPrefix("releasekit-side-by-side.") } }
        XCTAssertEqual(try side(["pass-a", "pass-b"]), 0, err)
        XCTAssertTrue(out.hasPrefix("==> make pass-a pass-b side by side\n"), out)
        XCTAssertTrue(out.contains("2 jobs passed side by side in "), out)
        XCTAssertEqual(try left(), [])

        XCTAssertEqual(try side(["pass-a", "broken"]), 1)
        XCTAssertTrue(out.contains("(exit 2)\n"), out)
        XCTAssertTrue(out.contains("broken's own words\n"), out)
        let logs = try XCTUnwrap(out.components(separatedBy: "Logs: ").last?.trimmingCharacters(in: .newlines))
        XCTAssertTrue(logs.hasPrefix("\(folder)/releasekit-side-by-side."), logs)
        XCTAssertEqual(try String(contentsOfFile: "\(logs)/pass-a.log", encoding: .utf8), "pass-a ran in \(folder)\n")

        // Run by a script, a shell's own MAKEFLAGS doesn't have the failure pass.
        for option in ["n", "t", "i"] { XCTAssertEqual(try side(["pass-a", "broken"], ["MAKEFLAGS": option]), 1, option + out) }
        XCTAssertEqual(wait(try start(["make", "--no-print-directory", "from-make", "GIVEN=one"])), 0, out + err)
        XCTAssertEqual(wait(try start(["make", "--no-print-directory", "check"])), 0, out + err)
        XCTAssertEqual(try side(["--stop-on-failure", "slow", "broken"], ["RK_SIDE_BY_SIDE_GRACE": "1"]), 1)
        XCTAssertTrue(out.contains("    slow stopped after "), out)
        noneAlive()
        XCTAssertEqual(try side([]), 2)
        XCTAssertEqual(err, "usage: side-by-side [--stop-on-failure] TARGET...\n")
    }

    /// A KILL of the runner itself: the jobs still running are stopped all the same, one that ignores TERM too.
    func testARunnerThatIsKilledLeavesNoJobRunning() throws {
        try write("\(folder)/Makefile", """
        held: ; @trap '' TERM; sleep 600 & echo $$! >>"$$R/pids"; echo $$$$ >>"$$R/pids"; wait
        plain: ; @echo $$$$ >>"$$R/pids"; exec sleep 600
        quick: ; @echo quick
        """)
        for words in [["side-by-side", "held", "plain", "quick"], ["two-stage", "--builds", "held plain quick", "--tests", "never"]] {
            try? FileManager.default.removeItem(atPath: "\(folder)/pids")
            let runner = try start([Self.bash, "\(Self.root)/bin/\(words[0])"] + words.dropFirst(), ["RK_SIDE_BY_SIDE_GRACE": "1"])
            waitFor("pids", 3)
            func until(_ what: String, _ so: () -> Bool) {
                for _ in 0..<1500 { if so() { return }; usleep(20_000) }
                XCTFail("never: \(what)\n\(out)\(err)")
            }
            until("quick over") { out.contains("quick passed") }
            kill(runner, SIGKILL)
            XCTAssertEqual(wait(runner), 137)
            // The one that had ended is none of those it stops.
            until("it says so") { out.contains("Interrupted: stopped held, plain. Logs: ") }
            XCTAssertTrue(err.contains("side-by-side: this run has gone, so what it was running is stopped\n"), err)
            noneAlive(3)
        }
    }

    /// Its jobs are known by what the guard was told of each, and one whose number is another's by now gets nothing.
    func testWhatOutlivesTheRunnerStopsOnlyWhatItWasToldOf() throws {
        let n = Machine.number, machine = Machine()
        XCTAssertEqual(SideBySide.running("+30 5 a b\n+31 6 c\n-30\n+1 5 x\n+0 5 x\n+32\n+33 x y\n-34\n*\n\n+35 7 cut").map(\.name), ["c"])
        for number in [30, 31, 32] { machine.add(number) }
        try FileManager.default.createDirectory(atPath: "\(folder)/logs", withIntermediateDirectories: true)
        var run = SideBySide(logs: "\(folder)/logs")
        (run.system, run.signals, run.output, run.caller, run.grace, run.environment) = (machine.system, [], nil, nil, 0, [:])
        (run.say, run.asked) = ({ _ in true }, { SIGHUP })
        _ = run.takeOver([("a", n(30)), ("b", n(31))], started: [n(30): Machine.at(30), n(31): Machine.at(3)])
        XCTAssertEqual(Set(machine.processes.keys), Set([31, 32].map(n)), "\(machine.sent)")
    }
}
