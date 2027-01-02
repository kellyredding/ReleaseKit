import XCTest
@testable import ReleaseTools

/// `releasekit test-limit` over real processes: every shape a run's take, and what is beside it that no
/// stop may touch. `bystanders` are never the run's.
final class LimitTests: KitTestCase {
    private static let bash = Programs.find("bash", path: Repo.path)!
    private static let gradle = "org.gradle.launcher.daemon.bootstrap.GradleDaemon"
    private var limited: pid_t = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        try FileManager.default.createDirectory(atPath: "\(folder)/pids", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: "\(folder)/tmp", withIntermediateDirectories: true)
    }
    /// A case that failed leaves its shapes, which noted themselves, for this to end.
    override func tearDown() {
        for pid in noted() { if case .there(let process) = System.real.one(pid) { Signals.send(SIGKILL, to: process, .real) } }
        super.tearDown()
    }

    private func noted(_ names: String...) -> [pid_t] {
        let names = names.isEmpty ? (try? FileManager.default.contentsOfDirectory(atPath: "\(folder)/pids")) ?? [] : names
        return names.flatMap { pids("pids/\($0)") }
    }
    private func alive(_ pids: [pid_t]) -> [pid_t] {
        pids.filter { if case .there(let found) = System.real.one($0) { return !found.ended }; return false }
    }
    private func none(_ names: String..., file: StaticString = #filePath, line: UInt = #line) {
        for name in names {
            XCTAssertFalse(noted(name).isEmpty, "\(name) never started", file: file, line: line)
            var left = alive(noted(name))
            for _ in 0..<300 where !left.isEmpty { usleep(10_000); left = alive(left) }
            XCTAssertEqual(left, [], "\(name)\n\(read("run.err"))", file: file, line: line)
        }
    }
    /// COUNT of those NAME noted still run: each shape notes two, a daemon three, the bystanders six. One held
    /// suspended doesn't.
    private func lives(_ name: String, _ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let states = alive(noted(name)).map { pid in RawText.decode(Programs.run("/bin/ps", ["-o", "stat=", "-p", "\(pid)"])?.out ?? []) }
        XCTAssertEqual(states.filter { !$0.isEmpty && !$0.hasPrefix("T") }.count, count, "\(name) \(states)", file: file, line: line)
    }
    private func process(_ pid: pid_t) -> Proc? { if case .there(let found) = System.real.one(pid) { return found }; return nil }
    private var noFolder: Bool { (try? FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp"))?.isEmpty == true }
    private var err: String { read("run.err") }
    private var out: String { read("run.out") }
    private var runs: String { "\(Self.root)/test/fixtures/test-limit/runs.pl" }

    /// The head of a run's script, and of what starts beside it.
    private var head: String { "r() { exec /usr/bin/perl '\(runs)' \"$@\"; }\n" }

    /// test-limit running a script of BODY, beside three that are none of its run's: one in its own group,
    /// one in a group of its own, and one that holds the run's mark open under another number. Before it,
    /// BEFORE, in the shell that becomes test-limit.
    private func limit(_ body: String, _ options: [String] = [], before: String = "", bystanders: Bool = true, _ more: [String: String] = [:]) throws {
        try write("\(folder)/body", head + body)
        var start = head + before + "\n"
        if bystanders {
            start += """
            r rest bystanders &
            set -m; r rest bystanders & set +m
            set -m
            { until ls "$R"/tmp/test-limit.*/mark >/dev/null 2>&1 || [ ! -d "$R/pids" ]; do sleep 0.05; done
              exec 9<"$(ls "$R"/tmp/test-limit.*/mark)"; : >"$R/held"; r rest bystanders; } &
            set +m

            """
        }
        start += "exec '\(Self.built)' test-limit \(options.map { "'\($0)'" }.joined(separator: " ")) -- '\(Self.bash)' \"$R/body\""
        try write("\(folder)/start", start)
        limited = try self.start([Self.bash, "\(folder)/start"], ["RKT_CASE": folder, "TMPDIR": "\(folder)/tmp"].merging(more) { $1 })
    }
    private func until(_ what: String, _ so: () -> Bool, line: UInt = #line) {
        let end = System.real.clock() + 60
        while !so() {
            if System.real.clock() > end { return XCTFail("never: \(what)\n\(err)", line: line) }
            usleep(20_000)
        }
    }
    private func ready(_ counts: [String: Int], line: UInt = #line) {
        until("\(counts)", { counts.allSatisfy { noted($0.key).count >= $0.value } }, line: line)
    }
    private var saved: Closer.Saved? {
        guard let folders = try? FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp"), let first = folders.first,
              let data = try? Data(contentsOf: URL(fileURLWithPath: "\(folder)/tmp/\(first)/saved")) else { return nil }
        return try? JSONDecoder().decode(Closer.Saved.self, from: data)
    }
    /// A look of the run's has seen each of these.
    private func looked(_ names: String..., line: UInt = #line) {
        until("a look saw \(names)", { let seen = saved?.tracked.seen ?? [:]; return names.flatMap { noted($0) }.allSatisfy { seen[$0] != nil } }, line: line)
    }

    // MARK: - A run that is stopped

    func testAStopLeavesNoneOfTheRunsShapesAndNoBystanderIsTouched() throws {
        let shapes = ["plain": "rest", "deaf": "deaf", "orphan": "orphan", "leaves-group": "leaves-group", "closes-files": "closes-files",
                      "closes-leaves": "closes-leaves", "starter-gone": "starter-gone"]
        try limit(shapes.map { "r \($0.value) \($0.key) &" }.joined(separator: "\n") + "\nwait")
        var counts = shapes.mapValues { _ in 2 }
        counts["bystanders"] = 6
        ready(counts)
        until("the mark held", { exists("held") })
        looked("closes-leaves")
        try write("\(folder)/looked", "")
        until("its parent gone", { exists("orphaned") })
        let mark = try XCTUnwrap(Processes.file(open("\(folder)/tmp/\(try FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp")[0])/mark", O_RDONLY | O_CLOEXEC)))
        // The shapes are as their names say.
        // Under a run of its own, as the kit's check has these, the mark takes the next number.
        func holds(_ pid: pid_t) -> Bool { (200..<210).contains { Processes.holds(pid, $0, mark) } }
        XCTAssertTrue(noted("plain").allSatisfy(holds))
        XCTAssertFalse(noted("closes-files", "starter-gone").contains(where: holds))
        XCTAssertTrue(noted("leaves-group").compactMap(process).contains { $0.parent == 1 && $0.group == $0.pid }, "it leads a group of its own, its parent gone")
        kill(limited, SIGTERM)
        XCTAssertEqual(wait(limited), 143)
        for name in shapes.keys { none(name) }
        lives("bystanders", 6)
        XCTAssertEqual(err, "")
        XCTAssertTrue(noFolder)
    }

    func testAStopReachesRunsInsideItAndADaemonsAndLeavesAnEarlierDaemon() throws {
        // Gradle's shape, by a stand-in, there before the run.
        let earlier = try start(["/usr/bin/perl", runs, "daemon", "before", "before-\(Self.gradle)"], name: "before", ["RKT_CASE": folder])
        ready(["before": 3])
        // The run inside's parent outlives the TERM: gone first, it would have that run say so.
        try write("\(folder)/nest", head + "trap : TERM\n'\(Self.built)' test-limit -- /usr/bin/perl '\(runs)' deaf nested &\nwhile kill -0 \"$!\" 2>/dev/null; do wait; done")
        // Behind clean-env a run of its own notes nothing around it, and its job ignores the stop.
        try write("\(folder)/behind", head + ". \"$KIT/scripts/side-by-side.sh\"\nrk_job() { /usr/bin/perl '\(runs)' deaf clean-env; }\nmkdir -p \"$R/logs-behind\"\nrk_side_by_side \"$R/logs-behind\" behind")
        try write("\(folder)/spawns.tcl", "log_user 0\nset timeout -1\nset out [open \"$env(RKT_CASE)/pids/expect\" a]\nputs $out [pid]\nclose $out\nspawn /usr/bin/perl \(runs) deaf spawned\nexpect eof")
        try limit("""
        r daemon gradle \(Self.gradle) &
        "$BASH" "$R/nest" &
        "$KIT/bin/clean-env" RKT_CASE="$R" R="$R" KIT="$KIT" RK_SANDBOX=1 RK_PROGRAM_STORE="$RK_PROGRAM_STORE" "$BASH" "$R/behind" &
        /usr/bin/expect "$R/spawns.tcl" &
        wait
        """, bystanders: false)
        ready(["gradle": 3, "nested": 2, "clean-env": 2, "expect": 1, "spawned": 2])
        let spawned = noted("spawned").compactMap(process)
        XCTAssertTrue(spawned.contains { $0.parent == noted("expect")[0] && getsid($0.pid) == $0.pid }, "expect's child, in a session of its own: \(spawned)")
        kill(limited, SIGTERM)
        XCTAssertEqual(wait(limited), 143)
        none("gradle", "nested", "clean-env", "expect", "spawned")
        lives("before", 3)
        XCTAssertTrue(noFolder, err)
        for pid in noted("before") { if case .there(let process) = System.real.one(pid) { Signals.send(SIGKILL, to: process, .real) } }
        _ = Spawn.ended(earlier)
    }

    func testAStopReachesRunsThreeDeep() throws {
        try write("\(folder)/deep", head + """
        . "$KIT/scripts/side-by-side.sh"
        depth=0
        rk_job() {
          depth=$((depth + 1))
          [ "$depth" != 3 ] || exec /usr/bin/perl '\(runs)' deaf deep
          /usr/bin/perl '\(runs)' rest deep &
          mkdir -p "$R/deep$depth"
          rk_side_by_side "$R/deep$depth" "level$depth"
        }
        mkdir -p "$R/deep0"
        rk_side_by_side "$R/deep0" level0
        """)
        try limit("\"$BASH\" \"$R/deep\"", bystanders: false)
        ready(["deep": 6])
        kill(limited, SIGTERM)
        XCTAssertEqual(wait(limited), 143, err)
        none("deep")
    }

    func testAnINTSaysWhatWasRunningAndEndsByIt() throws {
        try limit("echo $$ >>\"$R/pids/script\"\nr rest plain &\nwait", ["--running", "\(folder)/running"])
        ready(["script": 1, "plain": 2, "bystanders": 6])
        looked("script", "plain")
        let parents = Dictionary(uniqueKeysWithValues: noted("script", "plain").compactMap(process).map { ("\($0.pid)", "\($0.parent)") })
        kill(limited, SIGINT)
        XCTAssertEqual(wait(limited), 130, err)
        none("script", "plain")
        lives("bystanders", 6)
        let lines = read("running").split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }
        XCTAssertEqual(Set(lines.map { $0[0] }), Set(noted("script", "plain").map(String.init)), read("running"))
        XCTAssertEqual(lines.map { $0[3] }.sorted(), ["bash \(folder)/body", "perl \(runs)", "perl \(runs)"])
        XCTAssertEqual(lines.first { $0[3].hasPrefix("bash") }?[1], "\(limited)")
        XCTAssertEqual(Dictionary(lines.map { ($0[0], $0[1]) }) { $1 }, parents, "each with its parent's number")
        XCTAssertNotNil(lines[0][2].range(of: "^[0-9]{2}:[0-9]{2}$", options: .regularExpression))
    }

    func testAHUPStopsTheRunAndEndsByIt() throws {
        try limit("echo $$ >>\"$R/pids/script\"\nr deaf deaf &\nwait", bystanders: false)
        ready(["script": 1, "deaf": 2])
        kill(limited, SIGHUP)
        XCTAssertEqual(wait(limited), 129, err)
        none("script", "deaf")
        XCTAssertTrue(noFolder)
    }

    /// The command is never started without what keeps its limit.
    func testWhereItCantBeWatchedTheCommandNeverRuns() {
        for program in ["/no/such/program", "/usr/bin/false"] {
            var limit = Limit(limit: 5, command: ["/usr/bin/touch", "\(folder)/ran"])
            (limit.program, limit.signals) = (program, [])
            limit.environment = ["TMPDIR": "\(folder)/tmp", "PATH": "/usr/bin:/bin"]
            XCTAssertEqual(limit.run().status, 2, program)
            XCTAssertFalse(exists("ran"), program)
            XCTAssertTrue(noFolder)
        }
        signal(SIGPIPE, SIG_DFL)
    }

    /// Another user's, by sudo, say: its guard has closed the run, and nothing holds the command any more.
    func testACommandThatCantBeEndedHoldsNoOneUp() throws {
        let guardian = try write("\(folder)/guard", "#!/bin/bash\necho ready >&211\nexec 211>&-\nwhile [ ! -s \"$RKT_CASE/pids/kept\" ]; do sleep 0.05; done\n: >\"$2/over\"\nexit 1")
        XCTAssertEqual(chmod(guardian, 0o755), 0)
        var limit = Limit(limit: 1, command: [Self.bash, "-c", "echo $$ >\"$RKT_CASE/pids/kept\"; exec sleep 60"])
        (limit.program, limit.signals) = (guardian, [])
        limit.environment = ["TMPDIR": "\(folder)/tmp", "PATH": Repo.path, "RKT_CASE": folder]
        let began = System.real.clock()
        XCTAssertEqual(limit.run().status, 124)
        XCTAssertLessThan(System.real.clock() - began, 40)
        lives("kept", 1)
        signal(SIGPIPE, SIG_DFL)
    }

    /// Its own words name what it spares, and it is held to its limit all the same.
    func testACommandNamedForWhatItSparesIsStillStopped() throws {
        try limit("r rest plain &\nr daemon spared \"$R/body-daemon\" &\nwait", ["--limit", "3", "--spare", "body"], bystanders: false)
        ready(["plain": 2, "spared": 3])
        XCTAssertEqual(wait(limited), 124, err)
        none("plain")
        lives("spared", 3)
    }

    func testNothingInTheCallersEnvironmentSwitchesTheLimitOff() throws {
        // No perl in the command, which the caller's settings for perl would stop.
        try write("\(folder)/body", "trap '' TERM\nsleep 900 &\necho $! >>\"$R/pids/over\"\nwait")
        let words = [Self.bash, "\(Self.root)/bin/test-limit", "--limit", "1", "--", Self.bash, "\(folder)/body"]
        let caller = try start(words, ["RKT_CASE": folder, "TMPDIR": "\(folder)/tmp", "PERL5OPT": "-Mrk::nothing", "PERL_UNICODE": "SAD",
                                       "RKL_WITHIN": "/no/such/folder", "SECONDS": "-500", "RK_TEST_LIMIT": "900", "RK_SIDE_BY_SIDE_GRACE": "900"])
        XCTAssertEqual(wait(caller), 124, err)
        none("over")
    }

    func testOverItsLimitExits124AndLeavesNone() throws {
        try limit("r deaf over &\nwait", ["--limit", "1", "--running", "\(folder)/running"])
        XCTAssertEqual(wait(limited), 124)
        none("over")
        lives("bystanders", 6)
        XCTAssertTrue(err.contains("test-limit: the run went over its limit of 1 s, so it is stopped\n"), err)
        XCTAssertFalse(read("running").isEmpty)
        XCTAssertTrue(noFolder)
    }

    func testTestLimitKilledItsGuardEndsTheRun() throws {
        try limit("echo $$ >>\"$R/pids/script\"\nr deaf deaf &\nr rest plain &\nwait")
        ready(["script": 1, "deaf": 2, "plain": 2, "bystanders": 6])
        kill(limited, SIGKILL)
        XCTAssertEqual(wait(limited), 137)
        until("its folder gone", { noFolder })
        none("script", "deaf", "plain")
        lives("bystanders", 6)
    }

    func testAGuardThatIsKilledHasTestLimitEndTheRunItself() throws {
        try limit("echo $$ >>\"$R/pids/script\"\nr deaf deaf &\nwait", bystanders: false)
        ready(["script": 1, "deaf": 2])
        looked("script", "deaf")
        // The one it started that runs the same program: this case's own.
        let guards = try XCTUnwrap(Processes.table()).filter { $0.parent == limited && $0.name == "releasekit" }
        XCTAssertEqual(guards.count, 1)
        guards.forEach { Signals.send(SIGKILL, to: $0, .real) }
        XCTAssertNotEqual(wait(limited), 0)
        none("script", "deaf")
        XCTAssertTrue(noFolder, err)
    }

    /// A make that is killed passes no signal on.
    func testTheMakeAboveItKilledStopsTheRun() throws {
        try write("\(folder)/Makefile", "outer:\n\t@$(MAKE) inner\ninner:\n\t@$(SHELL_USED) $(R)/wrap\n")
        try write("\(folder)/wrap", "'\(Self.built)' test-limit -- '\(Self.bash)' \"$R/body\"\ntrue")
        try write("\(folder)/body", head + "echo $$ >>\"$R/pids/script\"\nr rest plain &\nwait")
        let made = try start(["make", "-s", "outer"], ["RKT_CASE": folder, "TMPDIR": "\(folder)/tmp", "SHELL_USED": Self.bash])
        ready(["script": 1, "plain": 2])
        looked("script", "plain")
        kill(made, SIGKILL)
        XCTAssertEqual(wait(made), 137)
        until("it says why", { err.contains("test-limit: what started the run has gone, so it is stopped\n") })
        until("its folder gone", { noFolder })
        none("script", "plain")
    }

    /// What started the run dies, and the reader of its errors with it.
    func testAClosedOutputAndAGoneCallerStillEndTheRun() throws {
        var pipes: [Int32] = [-1, -1]
        XCTAssertEqual(pipe(&pipes), 0)
        pipes.forEach(Descriptors.mine)
        close(pipes[0])
        defer { close(pipes[1]) }
        try write("\(folder)/body", head + "echo $$ >>\"$R/pids/script\"\nr rest plain &\nwait")
        try write("\(folder)/wrap", "'\(Self.built)' test-limit --limit 300 -- '\(Self.bash)' \"$R/body\"\ntrue")
        let words = [Self.bash, "\(folder)/wrap"]
        guard case .success(let caller) = Spawn.start(words, environment: try environment(["RKT_CASE": folder, "TMPDIR": "\(folder)/tmp"]), place: .session,
                                                      also: [(pipes[1], 1), (pipes[1], 2)]) else { return XCTFail() }
        ready(["script": 1, "plain": 2])
        kill(caller, SIGKILL)
        XCTAssertEqual(wait(caller), 137)
        until("its folder gone", { noFolder })
        none("script", "plain")
    }

    // MARK: - A run that ends by itself

    func testAPassHasItsOwnOutputNoInputAndItsStatus() throws {
        try limit("if read -r line; then echo \"read: $line\"; else echo 'no input'; fi")
        XCTAssertEqual(wait(limited), 0)
        XCTAssertEqual(out, "no input\n")
        XCTAssertEqual(err, "")
        XCTAssertTrue(noFolder)
        try limit("exit 7", bystanders: false)
        XCTAssertEqual(wait(limited), 7, err)
    }

    /// As a test that types a code does. Its give-up is against a hang alone.
    func testWithinItsLimitExpectTypesItsAnswer() throws {
        try write("\(folder)/types.tcl", """
        log_user 0
        set timeout 60
        spawn /bin/dash -c {printf "code: "; read code; echo "got $code" >"$R/answered"}
        expect {
          "code: " {}
          timeout {exit 9}
          eof {exit 8}
        }
        send "123456\\r"
        expect eof
        exit [lindex [wait] 3]
        """)
        try limit("/usr/bin/expect \"$R/types.tcl\"", ["--limit", "86400"], bystanders: false)
        XCTAssertEqual(wait(limited), 0, err)
        XCTAssertEqual(read("answered"), "got 123456\n")
    }

    func testAPassEndsWhatItLeftAndSparesWhatOtherWorkMayShare() throws {
        let earlier = try start(["/usr/bin/perl", runs, "daemon", "before", "before-\(Self.gradle)"], name: "before", ["RKT_CASE": folder])
        ready(["before": 3])
        try limit("""
        r rest plain &
        r daemon spared "$R/example-daemon" &
        r daemon gradle \(Self.gradle) &
        until [ -f "$R/go" ]; do sleep 0.05; done
        """, ["--spare", "\(folder)/example-daemon"])
        ready(["plain": 2, "spared": 3, "gradle": 3, "bystanders": 6])
        looked("plain", "spared", "gradle")
        try write("\(folder)/go", "")
        XCTAssertEqual(wait(limited), 0, err)
        none("plain")
        XCTAssertTrue(err.contains("test-limit: the run ended and left these running, so they are ended now: perl \(runs) (pid "), err)
        lives("spared", 3)
        lives("gradle", 3)
        lives("before", 3)
        lives("bystanders", 6)
        let left = try XCTUnwrap(err.components(separatedBy: "\n").first { $0.hasPrefix("test-limit: left running, as other work may share it: ") })
        for name in ["spared", "gradle"] { XCTAssertTrue(left.contains("(pid \(noted(name)[0]))"), left) }
        XCTAssertFalse(noted("before").contains { err.contains("(pid \($0))") }, err)
        _ = Spawn.ended(earlier)
    }

    // MARK: - What it refuses

    func testItRefusesWhatItCantRun() throws {
        func said(_ words: String...) -> String? {
            if case .failure(let refusal) = Limit.read(words) { return refusal.words }
            return nil
        }
        for words in [[], ["--"], ["true"], ["--limit"], ["--limit", "", "--", "true"], ["--nope", "1", "--", "true"]] {
            if case .failure(let refusal) = Limit.read(words) { XCTAssertEqual(refusal.words, Limit.usage) } else { XCTFail("\(words)") }
        }
        for bad in ["0", "07", "1.5", "-1", "soon"] {
            XCTAssertEqual(said("--limit", bad, "--", "true"), "test-limit: the limit must be a whole number of seconds above 0, not \"\(bad)\"")
        }
        guard case .success(let read) = Limit.read(["--spare", "a", "--limit", "9", "--running", "r", "--spare", "b", "--", "x", "--", "y"]) else { return XCTFail() }
        XCTAssertEqual([read.spare, read.command, [read.running ?? "", "\(read.limit ?? 0)"]], [["a", "b"], ["x", "--", "y"], ["r", "9"]])

        func run(_ words: [String], before: String = "") throws -> Int32 {
            try write("\(folder)/start", "\(before)\nexec '\(Self.built)' test-limit \(words.joined(separator: " "))")
            return wait(try start([Self.bash, "\(folder)/start"], ["TMPDIR": "\(folder)/tmp"]))
        }
        XCTAssertEqual(try run(["--", "no-such-command"]), 2)
        XCTAssertEqual(err, "test-limit: no-such-command isn't a command here\n")
        try write("\(folder)/junk", "\u{1}\u{2}")
        XCTAssertEqual(chmod("\(folder)/junk", 0o755), 0)
        XCTAssertEqual(try run(["--", "\(folder)/junk"]), 126, err)
        XCTAssertTrue(err.hasPrefix("test-limit: \(folder)/junk: "), err)
        XCTAssertEqual(try run(["--", "true"], before: (200..<210).map { "exec \($0)</dev/null" }.joined(separator: "; ")), 2)
        XCTAssertEqual(err, "test-limit: too many runs inside each other\n")
        XCTAssertTrue(noFolder)
    }
}
