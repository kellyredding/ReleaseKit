import XCTest
@testable import ReleaseTools

/// bin/two-stage, run for real under the limit in a project with no bin/package and no gates: each ending,
/// in the words every project prints. Each case's job is `job NAME`, which does what NAME.sh says.
final class TwoStageTests: KitTestCase {
    private static let bash = Programs.find("bash", path: Repo.path)!

    override func setUpWithError() throws {
        try super.setUpWithError()
        try write("\(folder)/job", """
        #!/bin/bash
        for name; do :; done
        echo "$name" >>"$R/ran"
        echo "$*" >>"$R/args"
        logs="${RK_TESTS_FILE%/*}"
        note() { printf '%s\\t%s\\t%s\\n' "$1" "$2" "$3" >>"$RK_TESTS_FILE"; }
        await() { while [ ! -f "$1" ]; do sleep 0.05; done; }
        [ ! -f "$R/$name.sh" ] || . "$R/$name.sh"
        """)
        XCTAssertEqual(chmod("\(folder)/job", 0o755), 0)
        try write("\(folder)/told", "#!/bin/bash\necho \"$1 $(tr '\\n' ' ' <\"$2\")\" >>\"$R/told-of\"\n[ ! -f \"$R/untold\" ] || { cat \"$R/untold\"; exit 1; }\necho \"told of by $1\"")
        XCTAssertEqual(chmod("\(folder)/told", 0o755), 0)
    }

    private func job(_ name: String, _ body: String) throws { try write("\(folder)/\(name).sh", body) }
    private var out: String { read("run.out") }
    private var err: String { read("run.err") }

    private func starts(_ words: [String], _ more: [String: String] = [:], with: String = "job") throws -> pid_t {
        try? FileManager.default.removeItem(atPath: "\(folder)/told-of")
        try? FileManager.default.removeItem(atPath: "\(folder)/ran")
        return try start([Self.bash, "\(Self.root)/bin/two-stage", "--with", "\(folder)/\(with)"] + words, more)
    }
    private func run(_ words: String..., more: [String: String] = [:]) throws -> Int32 { wait(try starts(words, more)) }

    /// The "full check:" lines, a number of seconds or a load that the machine decides written as N.
    private func ends(_ expected: String..., alone: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let all = out.split(separator: "\n").map(String.init)
        let lines = all.filter { $0.hasPrefix("full check: ") }.map {
            $0.replacingOccurrences(of: "load [0-9?]+ to [0-9?]+$", with: "load N", options: .regularExpression)
                .replacingOccurrences(of: "(time|added up) [0-9]+ s", with: "$1 N s", options: .regularExpression)
                .replacingOccurrences(of: "(slowest test|still running) [0-9]+\\.[0-9] s, (whole|hang|quiet|one cut short)", with: "$1 N s, $2", options: .regularExpression)
        }
        XCTAssertEqual(lines, expected.map { "full check: \($0)" }, out + err, file: file, line: line)
        guard alone else { return }
        XCTAssertEqual(all.suffix(lines.count).filter { $0.hasPrefix("full check: ") }.count, lines.count, "nothing comes among or after them", file: file, line: line)
    }
    private var kept: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasPrefix("releasekit-two-stage.") }) ?? [] }
    private var told: String { read("told-of") }
    private var failed: [String] { out.split(separator: "\n").filter { $0.hasPrefix("full check: failed test ") }.map { String($0.dropFirst(24)) } }

    func testAPassAndAPassInPart() throws {
        try job("unit", "test -f \"$logs/one.status\" -a -f \"$logs/two.status\" || exit 1\nnote started 1134 'spec/install_spec.cr:40 installs over an old copy'\nnote passed 41.2 'spec/install_spec.cr:40 installs over an old copy'")
        XCTAssertEqual(try run("--limit", "300", "--builds", "one two", "--tests", "unit whole"), 0, out + err)
        ends("compile time N s, 2 builds", "running time N s, limit 300 s, load N", "all tests added up N s, 2 tests",
             "slowest test 41.2 s, spec/install_spec.cr:40 installs over an old copy", "slowest test N s, whole", "PASSED")
        XCTAssertEqual(kept, [])

        try job("unit", "note passed 1 one")
        XCTAssertEqual(try run("--builds", "", "--tests", "unit", "--not-run", "slow-test|passed before on this same code, commit 1a2b3c4d5e6f", "--not-run", "install-test|not asked for"), 0)
        ends("compile time N s, 0 builds", "running time N s, limit 300 s, load N", "all tests added up N s, 1 tests", "slowest test 1.0 s, one",
             "not run slow-test, passed before on this same code, commit 1a2b3c4d5e6f", "not run install-test, not asked for", "PASSED IN PART")
        XCTAssertEqual(kept, [])
    }

    func testAFailedBuildRunsNoTestAndTellsNothing() throws {
        try job("cli-dev", "echo 'cli-dev broke'; exit 2")
        XCTAssertEqual(try run("--builds", "cli-dev b2 b3 b4 b5", "--tests", "unit", "--counted", "never", "--passed", "\(folder)/told who"), 1)
        ends("compile time N s, 5 builds", "running time N s, limit 300 s, load N", "all tests added up N s, 0 tests", "slowest test none", "failed build cli-dev", "FAILED")
        XCTAssertTrue(out.contains("cli-dev broke\n"), out)
        XCTAssertTrue(out.contains("==> Logs kept: "), out)
        XCTAssertFalse(out.contains("Testing"))
        XCTAssertFalse(read("ran").contains("unit"))
        XCTAssertEqual(told, "")
        XCTAssertEqual(kept.count, 1)
    }

    func testAFailedTestStopsNoOtherAndASkippedOneFails() throws {
        try job("unit", "note passed 10 'one that passes'\nnote failed 25 'spec/install_spec.cr:52 keeps the old settings'\nnote skipped 0 'spec/page_spec.cr:9 draws the page'")
        try job("whole", "exit 3")
        try job("late", "await \"$logs/whole.status\"; note passed 5 'one after a failure'")
        try job("shot", "note passed 30 ScreenTests.drag")
        XCTAssertEqual(try run("--builds", "", "--tests", "unit whole late shot"), 1)
        ends("compile time N s, 0 builds", "running time N s, limit 300 s, load N", "all tests added up N s, 5 tests",
             "slowest test 30.0 s, ScreenTests.drag", "slowest test 25.0 s, spec/install_spec.cr:52 keeps the old settings", "slowest test 10.0 s, one that passes",
             "slowest test 5.0 s, one after a failure", "slowest test N s, whole", "failed test spec/install_spec.cr:52 keeps the old settings", "failed test whole",
             "skipped test spec/page_spec.cr:9 draws the page", "FAILED")
        XCTAssertTrue(out.contains("late passed"), out)
    }

    func testTheProgramsWhoseTestsMustShowUp() throws {
        try job("smoke", "echo 'ListSmoke: 3 passed, 0 failed'; echo 'LockSmoke: 2 passed, 0 failed'")
        try job("gradle", "mkdir -p \"$RK_JUNIT_DIR/testDebugUnitTest\"\necho '<testsuite><testcase name=\"adds\" classname=\"SumTest\" time=\"0.5\"/></testsuite>' >\"$RK_JUNIT_DIR/testDebugUnitTest/TEST-SumTest.xml\"")
        try job("files", "note passed 1 one")
        try write("\(folder)/extra", "#!/bin/bash\nexec \"$R/job\" \"$@\"")
        XCTAssertEqual(chmod("\(folder)/extra", 0o755), 0)
        let caller = try start([Self.bash, "\(Self.root)/bin/two-stage", "--with", "\(folder)/extra word", "--builds", "", "--tests", "smoke gradle files",
                                "--counted", "ListSmoke LockSmoke", "--counted", "gradle files"])
        XCTAssertEqual(wait(caller), 0, out + err)
        XCTAssertTrue(out.contains("full check: PASSED\n"), out)
        XCTAssertTrue(out.contains(", 3 tests\n"), out)
        XCTAssertEqual(Set(read("args").split(separator: "\n")), ["word smoke", "word gradle", "word files"])

        try job("smoke", "echo 'Hidden: 2 passed, 1 failed'; echo 'Nothing: 0 passed, 0 failed'\necho 'and Missing: 1 passed, 0 failed'; echo 'Missing: 1 passed, 0 failed, 1 skipped'")
        try job("skips", "note skipped 0 'a test left for later'")
        try job("empty", "mkdir \"$RK_JUNIT_DIR\"")
        try job("broken", "exit 4")
        XCTAssertEqual(try run("--builds", "made", "--tests", "smoke skips empty dead broken", "--counted", "Hidden Nothing Missing skips empty dead broken", "--passed", "\(folder)/told who"), 1)
        XCTAssertEqual(failed, ["empty, no test ran", "broken", "Hidden", "Nothing", "Missing", "skips", "dead"])
        for said in ["Hidden must show a test that passed: it says it failed, and its job smoke passed",
                     "Nothing must show a test that passed: a line of it in smoke says 0 passed",
                     "dead must show a test that passed: no line \"dead: N passed, M failed\" and no result file",
                     "skips must show a test that passed: no test passed in its result files"] {
            XCTAssertTrue(err.contains("two-stage: \(said)\n"), err)
        }
        XCTAssertEqual(told, "who made \n", "told of no test job")
    }

    /// What `swift test` and Gradle printed, through a whole run.
    func testAJobThatRanNoTestFailsAndIsNotToldOf() throws {
        try job("hollow", "printf '%s\\n' '\t Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.020) seconds' '✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.'")
        XCTAssertEqual(try run("--builds", "", "--tests", "hollow lint", "--passed", "\(folder)/told who"), 1)
        XCTAssertEqual(failed, ["hollow, no test ran"])
        XCTAssertTrue(out.contains(", 1 tests\n"), out)
        XCTAssertEqual(told, "who lint \n")

        try job("testing", "printf '%s\\n' '✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.' '✔ Test run with 3 tests in 1 suite passed after 0.001 seconds.'")
        try job("parallel", "echo 'waiting until that process has finished execution...[1/1] Testing ExampleTests.SumTests/testAdds'")
        XCTAssertEqual(try run("--builds", "", "--tests", "testing parallel", "--counted", "testing parallel"), 0, out + err)
        XCTAssertTrue(out.contains(", 2 tests\n"), out)

        try job("gradle-empty", "printf '%s\\n' '> Task :app:compileTestJava NO-SOURCE' '> Task :app:testDebugUnitTest NO-SOURCE'")
        try job("gradle-some", "printf '%s\\n' '> Task :app:testDebugUnitTest NO-SOURCE' '> Task :lib:sub:test'")
        try job("gradle-build", "printf '%s\\n' '> Task :app:processResources NO-SOURCE' '> Task :lib:compileJava NO-SOURCE'")
        XCTAssertEqual(try run("--builds", "", "--tests", "gradle-empty gradle-some gradle-build", "--passed", "\(folder)/told who"), 1)
        XCTAssertEqual(failed, ["gradle-empty, no test ran"])
        XCTAssertTrue(told.contains(" gradle-some ") && told.contains(" gradle-build "), told)
        try job("gradle-bare", "echo '> Task :app:testDebugUnitTest'")
        XCTAssertEqual(try run("--builds", "", "--tests", "gradle-bare", "--counted", "gradle-bare"), 1)
        XCTAssertTrue(err.contains("two-stage: gradle-bare must show a test that passed: no line \"gradle-bare: N passed, M failed\" and no result file\n"), err)
    }

    func testABuildAddsTestsAndPassedIsToldOfEachThatPassed() throws {
        try job("made", "printf '%s\\n' more unit >>\"$RK_MORE_TESTS\"; echo \"${RK_MORE_TESTS##*/}\" >\"$R/more\"\necho \"${NSUnbufferedIO-unset}\" >\"$R/unbuffered\"")
        try job("unit", "echo \"${RK_MORE_TESTS-unset}\" >>\"$R/more\"; note passed 1 one\necho \"${NSUnbufferedIO-unset}\" >>\"$R/unbuffered\"")
        XCTAssertEqual(try run("--builds", "made", "--tests", "unit", "--passed", "\(folder)/told who"), 0, out + err)
        XCTAssertTrue(out.contains("==> Testing, side by side: unit more\n"), out)
        XCTAssertTrue(out.contains(", 2 tests\n"), out)
        XCTAssertEqual(read("more"), "more-tests\nunset\n")
        XCTAssertEqual(read("unbuffered"), "unset\nYES\n")
        XCTAssertEqual(told, "who made unit more \n")
        XCTAssertTrue(out.hasSuffix("full check: told of by who\nfull check: PASSED\n"), out)

        // A job failed, whatever the file beside its log says since, and one with a skipped test.
        try job("bad", "exit 3")
        try job("liar", "await \"$logs/bad.status\"; echo '0 0' >\"$logs/bad.status\"")
        try job("skips", "note skipped 0 'left for later'")
        try job("made", "true")
        XCTAssertEqual(try run("--builds", "made", "--tests", "unit bad liar skips", "--passed", "\(folder)/told who"), 1)
        XCTAssertEqual(told, "who made unit liar \n")

        try write("\(folder)/untold", "no record check, the tree changed")
        XCTAssertEqual(try run("--builds", "", "--tests", "unit", "--passed", "\(folder)/told who"), 1)
        XCTAssertTrue(out.contains("full check: no record check, the tree changed\nfull check: FAILED\n"), out)
        XCTAssertFalse(out.contains("PASSED"))
        XCTAssertEqual(kept.count, 2)
    }

    func testEachRunHasItsOwnIdAndOnlyBuildsBashEnv() throws {
        try job("made", "echo \"build $RK_CHECK_RUN ${BASH_ENV-unset}\" >>\"$R/seen\"")
        try job("unit", "echo \"test $RK_CHECK_RUN ${BASH_ENV-unset}\" >>\"$R/seen\"\necho \"$NSUnbufferedIO\" >\"$R/unbuffered\"\n[ -f \"$R/second\" ] || { note passed 5 'one of an earlier run'; exit 1; }")
        try write("\(folder)/bash-env", "")
        let more = ["BASH_ENV": "\(folder)/bash-env", "NSUnbufferedIO": "NO"]
        XCTAssertEqual(try run("--limit", "120", "--builds", "made", "--tests", "unit", more: more), 1)
        XCTAssertTrue(out.contains("limit 120 s, load "), out)
        XCTAssertTrue(out.contains("one of an earlier run"), out)
        try write("\(folder)/second", "")
        XCTAssertEqual(try run("--builds", "made", "--tests", "unit", more: more), 0, out + err)
        XCTAssertFalse(out.contains("earlier run"))
        XCTAssertTrue(out.contains(", 1 tests\n"), out)
        XCTAssertEqual(read("unbuffered"), "NO\n")
        let seen = read("seen").split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        XCTAssertEqual(seen.map { $0[2] }, ["\(folder)/bash-env", "unset", "\(folder)/bash-env", "unset"])
        XCTAssertEqual(seen[0][1], seen[1][1])
        XCTAssertEqual(seen[2][1], seen[3][1])
        XCTAssertNotEqual(seen[0][1], seen[2][1])
    }

    func testAStopAtTheLimitSaysWhatFinishedAndWhatWasRunning() throws {
        try job("quick", "note passed 96 install-test; note failed 2 'one that failed'")
        try job("hang", "await \"$logs/quick.status\"\nnote started $(($(date +%s) + 1)) 'spec/restart_spec.cr:88 restarts twice'\nexec sleep 300")
        try job("quiet", "exec sleep 300")
        XCTAssertEqual(try run("--limit", "3", "--builds", "cli", "--tests", "quick hang quiet", "--counted", "quiet never", "--passed", "\(folder)/told who"), 1, out + err)
        let lines = out.split(separator: "\n").filter { $0.hasPrefix("full check: ") }.map(String.init)
        XCTAssertEqual(lines.count, 9, out)
        XCTAssertEqual(lines[1].hasPrefix("full check: running time 3 s, limit 3 s, load "), true, lines[1])
        XCTAssertEqual(Array(lines[2...4]), ["full check: all tests added up 98 s, 2 tests", "full check: slowest test 96.0 s, install-test", "full check: slowest test 2.0 s, one that failed"])
        XCTAssertNotNil(lines[5].range(of: "^full check: still running [0-9.]+ s, quiet$", options: .regularExpression), lines[5])
        XCTAssertNotNil(lines[6].range(of: "^full check: still running [0-9.]+ s, spec/restart_spec.cr:88 restarts twice$", options: .regularExpression), lines[6])
        XCTAssertEqual(Array(lines[7...8]), ["full check: failed test one that failed", "full check: STOPPED at the limit: make the slowest tests faster, don't just run it again"])
        XCTAssertEqual(told, "", "never, though one job had passed")
        XCTAssertEqual(kept.count, 1)

        // Nor where the job stopped ends well as it is told to stop.
        try job("hang", "trap 'exit 0' TERM; while :; do sleep 0.1; done")
        XCTAssertEqual(try run("--limit", "2", "--builds", "", "--tests", "quick hang", "--passed", "\(folder)/told who"), 1)
        XCTAssertTrue(out.contains("full check: STOPPED at the limit"), out)
        XCTAssertEqual(told, "")
    }

    func testAnInterruptSaysWhatHadFinishedAndNoEnding() throws {
        try job("done-one", "note passed 5 'one that finished'")
        try job("cut", "await \"$logs/done-one.status\"; note started $(date +%s) 'one cut short'; : >\"$R/cut\"; exec sleep 300")
        let caller = try starts(["--builds", "", "--tests", "done-one cut", "--counted", "never", "--passed", "\(folder)/told who"])
        waitFor("ran", 2)
        while !exists("cut") || !out.contains("done-one passed") { usleep(20_000) }
        kill(caller, SIGINT)
        XCTAssertEqual(wait(caller), 130, out + err)
        ends("compile time N s, 0 builds", "running time N s, limit 300 s, load N", "all tests added up N s, 1 tests", "slowest test 5.0 s, one that finished", "still running N s, one cut short")
        XCTAssertTrue(out.contains("Interrupted: stopped cut"), out)
        XCTAssertEqual(told, "")
    }

    func testTheLimitKilledLeavesTheLinesAndFails() throws {
        try job("done-one", "note passed 5 'one that finished'")
        try job("cut", "await \"$logs/done-one.status\"; note started $(date +%s) 'one cut short'; : >\"$R/cut\"; exec sleep 300")
        let caller = try starts(["--builds", "", "--tests", "done-one cut", "--passed", "\(folder)/told who"])
        while !exists("cut") || !out.contains("done-one passed") { usleep(20_000) }
        // The limit this case's run started: the one child of it that is the program.
        let limits = try XCTUnwrap(Processes.table()).filter { $0.parent == caller && $0.name == "releasekit" }
        XCTAssertEqual(limits.count, 1)
        limits.forEach { Signals.send(SIGKILL, to: $0, .real) }
        XCTAssertEqual(wait(caller), 1, out + err)
        // The run's guard ends the jobs meanwhile, so their runner's word of it may come among these.
        ends("compile time N s, 0 builds", "running time N s, limit 300 s, load N", "all tests added up N s, 1 tests", "slowest test 5.0 s, one that finished", "failed test one cut short", "FAILED", alone: false)
        XCTAssertEqual(told, "")
    }

    /// A command can exit 124 of its own: it is the limit only with the file of what was running then.
    func test124IsTheLimitOnlyWithWhatWasRunning() throws {
        for (body, ending) in [("exit 124", "FAILED"), ("echo \"1\t1\t00:01\tx\" >\"$5\"; exit 124", "STOPPED at the limit: make the slowest tests faster, don't just run it again")] {
            try write("\(folder)/limit", "#!/bin/bash\n[ \"$1 $2 $3 $4\" = 'test-limit --limit 300 --running' ] || exit 2\n\(body)")
            XCTAssertEqual(chmod("\(folder)/limit", 0o755), 0)
            var said: [String] = []
            let run = TwoStage(asked: .init(with: ["\(folder)/job"], tests: ["unit"]), world: .made(try environment(), folder: folder), program: "\(folder)/limit", say: { said.append($0) })
            XCTAssertEqual(run.run(), 1)
            XCTAssertEqual(said.last, "full check: \(ending)")
        }
        signal(SIGPIPE, SIG_DFL)
    }

    func testWhatCantBeReadOfAJobsTestsFailsTheRun() throws {
        try job("unit", "chmod 0 \"$logs/unit.log\"")
        XCTAssertEqual(try run("--builds", "made", "--tests", "unit whole", "--passed", "\(folder)/told who"), 1)
        XCTAssertEqual(failed, ["unit"])
        XCTAssertTrue(err.contains("two-stage: what unit's tests came to couldn't be read, so it counts as failed\n"), err)
        XCTAssertTrue(out.hasSuffix("full check: FAILED\n"), out)
        XCTAssertEqual(told, "who made whole \n")
        // Nor is any test job told of where whether the counted ones showed is what can't be.
        XCTAssertEqual(try run("--builds", "made", "--tests", "unit whole", "--counted", "Hidden", "--passed", "\(folder)/told who"), 1)
        XCTAssertTrue(failed.contains("Hidden"), out)
        XCTAssertEqual(told, "who made \n")
    }

    func testWithNoWithEachJobIsMakesTargetAndMakeIHasNoSay() throws {
        try write("\(folder)/Makefile", "build good: ; @echo \"$@ $(MAKEFLAGS).\" >>\"$$R/made\"\nbad: ; @exit 2\n")
        let caller = try start([Self.bash, "\(Self.root)/bin/two-stage", "--builds", "build", "--tests", "good bad"], ["MAKEFLAGS": "i"])
        XCTAssertEqual(wait(caller), 1, out + err)
        XCTAssertEqual(failed, ["bad"])
        XCTAssertTrue(out.contains(", 1 builds\n"), out)
        XCTAssertTrue(out.contains("full check: FAILED\n"), out)
        XCTAssertTrue(read("made").contains("good  --no-print-directory."), read("made"))
    }

    func testWhatItRefuses() {
        func said(_ words: String) -> String? {
            if case .failure(let refusal) = TwoStage.read(words.components(separatedBy: ";")) { return refusal.words }
            return nil
        }
        for words in ["--builds;a", "--builds;a;--tests;b;--jobz;2", "--builds;a;--tests;b;--screen;c", "--screen-limit;600;--builds;a;--tests;b",
                      "--builds;a;--tests;b;--not-run;x\ny", "--builds;a;--tests;b;--with;", "--builds"] {
            XCTAssertEqual(said(words), TwoStage.usage, words)
        }
        for (words, why) in [("--limit;301;--builds;a;--tests;b", "--limit is 300 s at most, not 301"),
                             ("--builds;a;--tests;a", "a is named twice; each job runs once"),
                             ("--builds;;--tests;", "nothing to run: name a build or a test"),
                             ("--builds;;--tests;;--not-run;unit|passed before on this same code", "nothing to run: name a build or a test"),
                             ("--limit;1.5;--builds;a;--tests;b", "a limit is a whole number of seconds above 0, not \"1.5\""),
                             ("--limit;0;--builds;a;--tests;b", "a limit is a whole number of seconds above 0, not \"0\""),
                             ("--limit;;--builds;a;--tests;b", "a limit is a whole number of seconds above 0, not \"\""),
                             ("--builds;a/b;--tests;c", "\"a/b\" can't name a job"),
                             ("--builds;a;--tests;b;--not-run;x", "--not-run takes a name and why, as \"NAME|WHY\", not \"x\"")] {
            XCTAssertEqual(said(words), "two-stage: \(why)", words)
        }
    }

    func testAWithThatIsNoCommandIsRefusedBeforeAnythingRuns() throws {
        XCTAssertEqual(wait(try start([Self.bash, "\(Self.root)/bin/two-stage", "--with", "no-such", "--builds", "a", "--tests", "b"])), 2)
        XCTAssertEqual(err, "two-stage: \"no-such\" can't run a job: no-such isn't a command here\n")
        XCTAssertEqual(kept, [])
    }
}
