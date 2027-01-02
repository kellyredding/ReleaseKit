import XCTest
@testable import ReleaseTools

/// releasekit.mk's check, app-check, a third gate and full-check, and bin/full-check under them: what it plans
/// and refuses, what make itself refuses, and real runs by real makes from a small app's vendor/ReleaseKit/,
/// which is links to the kit's. Nothing signs, and HOME is the case's own, where the records go.
final class FullCheckTests: KitTestCase {
    private var app: String { "\(folder)/app" }
    private var repo: Repo!
    private var said: String { read("run.out") + read("run.err") }

    override func setUpWithError() throws {
        try super.setUpWithError()
        let vendored = "\(app)/vendor/ReleaseKit", manager = FileManager.default
        for part in ["bin", "scripts", "test"] { try manager.createDirectory(atPath: "\(vendored)/\(part)", withIntermediateDirectories: true) }
        for name in try manager.contentsOfDirectory(atPath: "\(Self.root)/scripts") {
            try manager.createSymbolicLink(atPath: "\(vendored)/scripts/\(name)", withDestinationPath: "\(Self.root)/scripts/\(name)")
        }
        for name in ["Package.swift", "Sources", "releasekit.mk", "bin/clean-env", "bin/full-check", "bin/two-stage", "bin/test-limit", "bin/keychain-list-guard"] {
            try manager.createSymbolicLink(atPath: "\(vendored)/\(name)", withDestinationPath: "\(Self.root)/\(name)")
        }
        try write("\(vendored)/VERSION", "v0.0.0", "0123456789012345678901234567890123456789")
        try write("\(app)/install.sh", "")
        /// A job: notes its name and the run's id as it starts, and its name as it ends.
        try script("job", """
        echo "start $1 $RK_CHECK_RUN" >>"$R/runs"
        case " $FAILS " in *" $1 "*) echo "$1's own words"; exit 3 ;; esac
        [ "$WRITES" != "$1" ] || : >written-by-a-job
        [ "$SWAPS" != "$1" ] || mv -f "$R/soon" "$SWAPPED"
        if [ "$HOLDS" = "$1" ]; then echo held >"$R/held"; sleep 900; fi
        echo "end $1" >>"$R/runs"
        """)
        try script("app/vendor/ReleaseKit/test/installer", """
        while [ $# -gt 0 ]; do [ "$1" != --archive ] || echo "installed ${2##*/}" >>"$R/runs"; shift; done
        [ -z "$BREAKS" ] || { echo "it didn't install"; exit 1; }
        [ -z "$SPOILS" ] || echo "/another.keychain-db" >>"$R/keychains"
        """)
        try script("security", "[ \"$*\" = \"list-keychains -d user\" ] || exit 1\nwhile IFS= read -r kc; do printf '    \"%s\"\\n' \"$kc\"; done <\"$R/keychains\"")
        // Its bin/package says a toolchain, or none.
        try script("app/bin/package", "[ -z \"$NO_TOOLCHAIN\" ] || exit 1\necho 'a stand-in toolchain'")
        // The install test, which the kit's own would run in a sandbox that reads this machine's keychain list:
        // it makes an archive of nothing, naming LATER's as the package's own checks left, then hands it to
        // the installer test.
        try script("app/vendor/ReleaseKit/bin/install-test", """
        if [ "$1" = --archive-only ]; then
          for gate in $LATER; do echo "$gate"; done >"$RK_INSTALL_TEST_GATES_LATER"
          mkdir -p "$2" && : >"$2/example.tar.gz"
          exit
        fi
        exec "${0%/*}/../test/installer" --archive "$RK_INSTALL_TEST_ARCHIVE"
        """)
        try write("\(folder)/keychains", "\(folder)/Library/Keychains/login.keychain-db")
        try write("\(folder)/Library/Keychains/login.keychain-db", "")
        try makefile(["RK_BUILDS_check = b1", "RK_TESTS_check = t1 shared", "RK_BUILDS_app-check = b2", "RK_TESTS_app-check = shared t2", "RK_COUNTED_check = $(COUNTED)",
                      ".PHONY: b1 b2 t1 t2 shared sweep", "b1 b2 t1 t2 shared: ; @\"$$R/job\" $@", "sweep: ; @\"$$R/job\" $@", "\t@$(RK_GATE_PASSED)"])
        repo = try Repo(app, home: folder)
        try repo.git("add", "-A")
        try repo.git("commit", "-qm", "a stand-in app")
    }

    private func script(_ path: String, _ body: String) throws {
        try write("\(folder)/\(path)", "#!/bin/bash\n\(body)")
        XCTAssertEqual(chmod("\(folder)/\(path)", 0o755), 0)
    }
    private func makefile(_ lines: [String], above: [String] = []) throws {
        try write("\(app)/Makefile", (above + ["include vendor/ReleaseKit/releasekit.mk"] + lines).joined(separator: "\n"))
    }
    private func starts(_ words: [String], _ more: [String: String] = [:], name: String = "run") throws -> pid_t {
        var environment = more
        environment["RK_GUARD_SECURITY"] = "\(folder)/security"
        environment["RK_PROGRAM_STORE"] = try store(root: "\(app)/vendor/ReleaseKit")
        _ = try store(root: Self.root)
        return try start(words, name: name, in: app, environment)
    }
    @discardableResult
    private func make(_ words: String..., more: [String: String] = [:], file: StaticString = #filePath, line: UInt = #line) throws -> Int32 {
        try? FileManager.default.removeItem(atPath: "\(folder)/runs")
        return wait(try starts(["make"] + words, more), seconds: 200, file: file, line: line)
    }
    private var ran: [String] { read("runs").split(separator: "\n").filter { $0.hasPrefix("start ") }.map { String($0.split(separator: " ")[1]) }.sorted() }
    private var store: GateStore { GateStore(home: folder) }
    /// The files recorded, of every tree, in order of name.
    private var records: [(file: String, record: GateRecord)] {
        let trees = (try? FileManager.default.contentsOfDirectory(atPath: "\(store.folder)/trees")) ?? []
        return trees.flatMap { store.records(GateTree(commit: "", tree: $0)) }.sorted { $0.file < $1.file }
    }
    private var recorded: [String] { records.map(\.file) }
    private func line(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(said.contains(text), "\(text) in:\n\(said)", file: file, line: line)
    }
    private var ending: String { said.split(separator: "\n").map(String.init).last { $0.hasPrefix("full check: ") } ?? "" }
    private var left: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasPrefix("releasekit-two-stage.") }) ?? [] }
    private let all = ["app-check+full", "check+full", "full-check", "sweep"]
    private let startsOver = "==> Running every check again: some passed before on this same code, but no whole run has\n"

    // MARK: - What it plans and refuses

    func testItPlansEachTargetOnceAndLeavesOutWhatAFullCheckRecordedOnceAWholeRunPassed() throws {
        let words = ["--install", "--gate", "check", "--builds", "b1", "--tests", "t1 shared", "--counted", "one", "--gate", "app-check", "--builds", "b2", "--tests", "shared t2", "--counted", ""]
        let asked = try FullCheck.read(words).get()
        var plan = try FullCheck.plan(asked, whole: false) { _ in nil }
        XCTAssertEqual(plan, .init(builds: ["b1", "b2"], tests: ["t1", "shared", "t2"], counted: ["one"], runs: ["check", "app-check"], record: ["check:b1,t1,shared", "app-check:b2,shared,t2"]))
        plan = try FullCheck.plan(asked, whole: true) { $0 == "check" ? "0123456789abcdef" : nil }
        XCTAssertEqual(plan.left, ["check|passed before on this same code, commit 0123456789ab"])
        XCTAssertEqual(plan.runs, ["app-check"])
        plan = try FullCheck.plan(asked, whole: false) { _ in "0123456789abcdef" }
        XCTAssertTrue(plan.again && plan.runs.count == 2 && plan.left.isEmpty)
        var only = asked
        only.only = "check"
        XCTAssertEqual(try FullCheck.plan(only, whole: false) { _ in nil }.left, ["app-check|not asked for"])
        for (asked, why) in [(FullCheck.Asked(only: "no-such", gates: asked.gates), "full-check: no-such names nothing to run"),
                             (FullCheck.Asked(install: true), "full-check: the app names nothing to run"),
                             (FullCheck.Asked(install: true, gates: [.init(name: "check")]), "full-check: check names nothing to run")] {
            XCTAssertThrowsError(try FullCheck.plan(asked, whole: false) { _ in nil }) { XCTAssertEqual(($0 as? Refusal)?.words, why) }
        }
        func refused(_ words: [String]) -> String {
            if case .failure(let refusal) = FullCheck.read(words) { return refusal.words }
            return ""
        }
        for words in [["--unit", "check"], [], ["--only"], ["--install", "--builds", "b1"], ["--install", "--gate"], ["--install", "--gate", "c", "--screen", "x"]] {
            XCTAssertEqual(refused(words), FullCheck.usage, "\(words)")
        }
        XCTAssertEqual(refused(["--install", "--gate", "check", "--tests", "t1 install-test"]), "full-check: install-test is ReleaseKit's, which every full check runs: take it out of check's lists")
        XCTAssertEqual(refused(["--only", "check", "--gate", "check", "--builds", "a/b"]), "full-check: \"a/b\" can't name a make target")
        XCTAssertEqual(FullCheck.since(nil), 0)
        XCTAssertEqual(FullCheck.since("1700000000"), 1_700_000_000)
        for bad in ["", "now", "-1", "1.5", "99999999999999999999"] { XCTAssertNil(FullCheck.since(bad), bad) }
    }

    func testTheScriptRefusesBeforeAnythingRuns() throws {
        func full(_ words: String..., more: [String: String] = [:]) throws -> Int32 {
            wait(try starts(["bash", "\(app)/vendor/ReleaseKit/bin/full-check"] + words, more))
        }
        XCTAssertEqual(try full("--unit", "check"), 2)
        line("usage: full-check --install | --only GATE")
        XCTAssertEqual(try full("--only", "check", "--gate", "check", "--builds", "both", "--tests", "both"), 2)
        line("both is named twice")
        XCTAssertEqual(try full("--install", "--gate", "check", "--builds", "b1", "--tests", "t1", more: ["RK_FULL_CHECK_SINCE": "now"]), 2)
        line("full-check: RK_FULL_CHECK_SINCE takes whole seconds since 1970, not 'now'")
        // --record by hand, with a list made up; and with a run's id made up too, as no make ran it.
        try write("\(folder)/passed", "b1\nt1\nshared")
        XCTAssertEqual(try full("--record", "-", "check:b1,t1,shared", "\(folder)/passed"), 2)
        line("full-check: --record is for bin/two-stage to call")
        try write("\(folder)/made-up/passed", "b1\nt1\nshared")
        XCTAssertNotEqual(try full("--record", "-", "check:b1,t1,shared", "\(folder)/made-up/passed", more: ["RK_CHECK_RUN": "made-up"]), 0)
        line("gate-record: records a gate only as")
        XCTAssertEqual(recorded, [])
        XCTAssertFalse(exists("runs"))
    }

    // MARK: - What make refuses

    /// make in the app, asked what it would run, which starts none of it.
    func testMakeRefusesListsFromOutsideForNoGateOrNoneAndTheOldSettings() throws {
        var lines = ["RK_TESTS_check = t1"], above: [String] = []
        func asks(_ words: [String], _ more: [String: String] = [:]) throws -> Int32 {
            try makefile(lines, above: above)
            return wait(try starts(words, more.merging(["RK_GATE_ROOT": app, "RK_GATE_START": "none none"]) { $1 }))
        }
        func refused(_ why: String, _ words: [String], _ more: [String: String] = [:], line: UInt = #line) throws {
            XCTAssertNotEqual(try asks(words, more), 0, said, line: line)
            XCTAssertTrue(said.contains(why), said, line: line)
            XCTAssertFalse(said.contains("bin/full-check --"), said, line: line)
        }
        let outside = "RK_TESTS_check is set outside the Makefile, which alone says what a gate runs: unset it."
        try refused(outside, ["make", "-n", "check", "RK_TESTS_check="])
        try refused(outside, ["make", "-en", "check"], ["RK_TESTS_check": ""])
        XCTAssertEqual(try asks(["make", "-n", "check"], ["RK_TESTS_check": ""]), 0, "the Makefile's own wins: \(said)")
        self.line("--tests 't1'")
        try refused("RK_BUILDS_app-check is set outside the Makefile", ["/usr/bin/env", "RK_BUILDS_app-check=b1", "make", "-n", "full-check"])
        for limit in ["RK_TEST_LIMIT", "RK_SCREEN_LIMIT"] {
            try refused("\(limit) is set, and nothing changes the 300 s", ["make", "-n", "full-check"], [limit: "900"])
            lines = ["RK_TESTS_check = t1", "\(limit) = 200"]
            try refused("\(limit) is set, and nothing changes the 300 s", ["make", "-n", "check"])
            lines = ["RK_TESTS_check = t1"]
        }
        for old in ["RK_FULL_CHECK_UNIT", "RK_FULL_CHECK_APP", "RK_FULL_CHECK_INSTALL"] {
            lines = ["RK_TESTS_check = t1", "\(old) = server-test"]
            try refused("\(old) does nothing now. Take it out of the Makefile: what it named goes in RK_BUILDS_ and RK_TESTS_", ["make", "-n", "full-check"])
        }
        lines = ["RK_TESTS_check = t1", "RK_TESTS_app_check = t2"]
        try refused("RK_TESTS_app_check names no gate, so it would never run. There are check app-check: name another in RK_MORE_GATES.", ["make", "-n", "check"])
        lines = ["RK_TESTS_chekc = t1"]
        XCTAssertNotEqual(try asks(["make", "-s", "releasekit-gate-lists"]), 0)
        XCTAssertFalse(said.contains("that is all"), said)
        try refused("RK_TESTS_chekc names no gate, so it would never run. There are check app-check: name another in RK_MORE_GATES.", ["make", "-n", "full-check"])
        lines = ["RK_TESTS_check = t1"]
        try refused("app-check names nothing to run. Add to the Makefile, with the app's own targets: RK_BUILDS_app-check = each that compiles, and RK_TESTS_app-check = each that tests.", ["make", "-n", "app-check"])
        above = ["RK_MORE_GATES = server-test"]
        lines = ["RK_TESTS_check = t1", "RK_TESTS_server-test = s1"]
        XCTAssertEqual(try asks(["make", "-n", "server-test", "full-check"]), 0, said)
        self.line("bin/full-check --only server-test")
        XCTAssertEqual(said.components(separatedBy: "--gate server-test --builds").count, 3, said)
        // What bin/release asks, with a last line, so that none is told from an answer cut short.
        XCTAssertEqual(try asks(["make", "-s", "releasekit-gate-lists"]), 0, said)
        XCTAssertEqual(read("run.out"), "check server-test\nthat is all\n")
        above += ["server-test:;@echo own"]
        try refused("Delete the app's own, at Makefile:2.", ["make", "-n", "server-test"])
        above = ["RK_MORE_GATES = server-test"]
        lines = ["RK_TESTS_check = t1", "RK_TESTS_server-tset = s1"]
        try refused("RK_TESTS_server-tset names no gate, so it would never run. There are check app-check server-test: name another in RK_MORE_GATES.", ["make", "-n", "check"])
        lines = ["RK_TESTS_check = t1"]
        try refused("RK_MORE_GATES names server-test, with nothing to run. Add to the Makefile", ["make", "-n", "full-check"])
        above = []
        lines = ["RK_MORE_GATES = server-test", "RK_TESTS_check = t1", "RK_TESTS_server-test = s1"]
        try refused("RK_MORE_GATES is below the include of releasekit.mk", ["make", "-n", "full-check"])
        lines = ["RK_TESTS_check = t1"]
        try refused("RK_MORE_GATES is set outside the Makefile", ["make", "-n", "check"], ["RK_MORE_GATES": "server-test"])
        // README's lines for the sweep and the canaries, taken as they are.
        let readme = try String(contentsOfFile: "\(Self.root)/README.md", encoding: .utf8), section = try XCTUnwrap(readme.components(separatedBy: "\n### Code Swift miscompiles\n").last)
        lines = try XCTUnwrap(section.components(separatedBy: "```make\n").dropFirst().first?.components(separatedBy: "\n```").first).components(separatedBy: "\n")
        XCTAssertEqual(try asks(["make", "-n", "check"]), 0, said)
        self.line("--tests 'releasekit-sweep releasekit-canary'")
        lines = []
        XCTAssertEqual(try asks(["make", "-s", "releasekit-gate-lists"]), 0, said)
        XCTAssertEqual(read("run.out"), "\nthat is all\n")
        for goal in ["check", "full-check"] { try refused("RK_BUILDS_check = each that compiles, and RK_TESTS_check = each that tests.", ["make", "-n", goal]) }
    }

    // MARK: - Real runs

    func testAFullCheckRunsEachJobOnceAndRecordsWhatPassedThenTrustsOnlyItsOwn() throws {
        XCTAssertEqual(try make("full-check", more: ["LATER": "sweep t1 check b1"]), 0, said)
        XCTAssertEqual(ending, "full check: PASSED")
        XCTAssertEqual(ran, ["b1", "b2", "shared", "sweep", "t1", "t2"])
        XCTAssertFalse(said.contains(startsOver))
        let runs = read("runs").split(separator: "\n").map(String.init)
        let firstTest = try XCTUnwrap(runs.firstIndex { $0.hasPrefix("start t") || $0.hasPrefix("start s") })
        XCTAssertEqual(runs.prefix(firstTest).filter { $0.hasPrefix("end b") }.count, 2, "every build ended before any test started: \(runs)")
        XCTAssertEqual(Set(runs.filter { $0.hasPrefix("start ") }.map { $0.split(separator: " ")[2] }).count, 1, "one run's id for them all")
        line("==> Building, side by side: b1 b2 install-test-archive\n")
        line("==> Testing, side by side: t1 shared t2 install-test sweep\n")
        XCTAssertTrue(runs.contains("installed example.tar.gz"), "\(runs)")
        XCTAssertEqual(recorded, all)
        let check = try XCTUnwrap(records.first { $0.file == "check+full" }).record
        XCTAssertEqual(check.covers, ["b1", "t1", "shared"])
        XCTAssertEqual(check.held, ["check", "app-check"])
        line("check passed on \(try repo.git("rev-parse", "HEAD").prefix(12)): recorded")
        XCTAssertTrue(said.contains("full check: PASSED\n"))
        XCTAssertEqual(left, [])
        XCTAssertEqual(try repo.git("status", "--porcelain"), "")

        // Then make check: run, and recorded beside the full one.
        XCTAssertEqual(try make("check"), 0, said)
        XCTAssertEqual(ending, "full check: PASSED IN PART")
        XCTAssertEqual(ran, ["b1", "shared", "t1"])
        line("full check: not run app-check, not asked for\n")
        line("full check: not run install-test, not asked for\n")
        XCTAssertEqual(recorded, ["app-check+full", "check", "check+full", "full-check", "sweep"])
        XCTAssertTrue(records.first { $0.file == "check" }!.record.held.isEmpty, "written by the gate alone")
        // Then a full check: still trusts both of its own, saying so, and runs the install test.
        XCTAssertEqual(try make("full-check", more: ["LATER": "sweep"]), 0, said)
        let commit = try repo.git("rev-parse", "HEAD").prefix(12)
        for gate in ["check", "app-check"] { line("full check: not run \(gate), passed before on this same code, commit \(commit)\n") }
        XCTAssertEqual(ran, ["sweep"])
        XCTAssertTrue(read("runs").contains("installed"))
        // One that passed, then another that fails: the run's own record goes, each gate's stays.
        XCTAssertEqual(try make("full-check", more: ["BREAKS": "1"]), 2, said)
        XCTAssertEqual(ending, "full check: FAILED")
        line("full check: failed test install-test\n")
        XCTAssertEqual(recorded.filter { $0 != "sweep" && $0 != "check" }, ["app-check+full", "check+full"])
        // One told to trust no record from before a time after theirs runs both again.
        XCTAssertEqual(try make("full-check"), 0, said)
        XCTAssertEqual(try make("full-check", more: ["RK_FULL_CHECK_SINCE": "\(Int(time(nil)) + 3600)"]), 0, said)
        XCTAssertEqual(ran, ["b1", "b2", "shared", "t1", "t2"])
        XCTAssertFalse(said.contains(startsOver))
    }

    func testEachGateAloneTwiceInOneMakeThenAFullCheckTrustsNeither() throws {
        XCTAssertEqual(try make("-j2", "check", "app-check"), 0, said)
        XCTAssertEqual(ran, ["b1", "b2", "shared", "shared", "t1", "t2"])
        XCTAssertEqual(Set(read("runs").split(separator: "\n").filter { $0.hasPrefix("start ") }.map { $0.split(separator: " ")[2] }).count, 2)
        XCTAssertEqual(recorded, ["app-check", "check"])
        XCTAssertEqual(left, [])
        XCTAssertEqual(try make("full-check"), 0, said)
        XCTAssertEqual(ran, ["b1", "b2", "shared", "t1", "t2"])
        XCTAssertFalse(said.contains(startsOver))
        XCTAssertEqual(recorded, ["app-check+full", "check+full", "full-check"])
    }

    func testAFailureRecordsOnlyWhatPassedWholeAndTheNextRunStartsOver() throws {
        XCTAssertNotEqual(try make("full-check", more: ["FAILS": "t1"]), 0)
        XCTAssertEqual(ending, "full check: FAILED")
        line("full check: failed test t1\n")
        XCTAssertEqual(ran, ["b1", "b2", "shared", "t1", "t2"])
        XCTAssertEqual(recorded, ["app-check+full"], "the other, whose every job passed")
        XCTAssertEqual(left.count, 1)
        line(left[0])
        // Then another: every gate again, the one that passed too, saying why, and the run itself recorded.
        XCTAssertEqual(try make("full-check"), 0, said)
        line(startsOver)
        XCTAssertEqual(ran, ["b1", "b2", "shared", "t1", "t2"])
        XCTAssertEqual(recorded, ["app-check+full", "check+full", "full-check"])
    }

    func testABuildThatFailsAPackagesOwnCheckAndACountedProgramThatShowsNothing() throws {
        XCTAssertNotEqual(try make("full-check", more: ["FAILS": "b1"]), 0)
        line("full check: failed build b1\n")
        XCTAssertEqual(ran, ["b1", "b2"], "no test starts")
        XCTAssertEqual(recorded, [])
        XCTAssertNotEqual(try make("full-check", more: ["LATER": "sweep", "FAILS": "sweep"]), 0)
        line("full check: failed test sweep\n")
        XCTAssertEqual(recorded, ["app-check+full", "check+full"], "neither it nor the run")
        XCTAssertNotEqual(try make("full-check", more: ["COUNTED": "Shown"]), 0)
        line("Shown must show a test that passed")
        XCTAssertEqual(recorded, [], "whose it was can't be told")
    }

    /// The real limit, which is asked for its 300 s and given 8 in their place once the builds have begun.
    func testAStopAtTheLimitRecordsNothingNotEvenAGateThatHadPassedSoNoneGetsByInTwoHalves() throws {
        let program = "\(folder)/programs/\(String(repeating: "0", count: 64))/releasekit"
        try script("soon", "if [ \"$1 $2\" = 'test-limit --limit' ]; then echo \"$3\" >\"$R/asked\"; shift 3; set -- test-limit --limit 8 \"$@\"; fi\nexec '\(Self.built)' \"$@\"")
        XCTAssertNotEqual(try make("full-check", more: ["SWAPS": "b1", "SWAPPED": program, "HOLDS": "t1"]), 0)
        XCTAssertEqual(read("asked"), "300\n")
        XCTAssertEqual(ending, "full check: STOPPED at the limit: make the slowest tests faster, don't just run it again")
        XCTAssertTrue(read("runs").contains("end t2\n") && read("runs").contains("end shared\n"), "app-check's every job had passed: \(read("runs"))")
        XCTAssertEqual(recorded, [])
        XCTAssertEqual(left.count, 1)
        line(left[0])
        XCTAssertEqual(try make("full-check"), 0, said)
        XCTAssertEqual(ran, ["b1", "b2", "shared", "t1", "t2"])
        XCTAssertFalse(said.contains(startsOver))
        XCTAssertEqual(recorded, ["app-check+full", "check+full", "full-check"])
    }

    func testAnInterruptRecordsNothingAndSaysNoEnding() throws {
        let caller = try starts(["make", "full-check"], ["HOLDS": "t1"])
        waitFor("held")
        // The other gate's tests have ended by the time this one is held, or end in the stop.
        kill(-caller, SIGINT)
        XCTAssertNotEqual(wait(caller), 0)
        XCTAssertFalse(said.contains("full check: PASSED") || said.contains("full check: FAILED"), said)
        XCTAssertEqual(recorded, [])
        XCTAssertEqual(left.count, 1)
        line(left[0])

        // One that passed, then another stopped partway, its gates left out: the run's own record goes.
        XCTAssertEqual(try make("full-check"), 0, said)
        XCTAssertEqual(recorded, ["app-check+full", "check+full", "full-check"])
        try FileManager.default.removeItem(atPath: "\(folder)/held")
        let again = try starts(["make", "full-check"], ["LATER": "sweep", "HOLDS": "sweep"])
        waitFor("held")
        kill(-again, SIGINT)
        XCTAssertNotEqual(wait(again), 0)
        XCTAssertEqual(recorded, ["app-check+full", "check+full"])
    }

    func testARecordThatCantBeWrittenFailsTheRunAndOneToldSomethingElseRecordsNothing() throws {
        XCTAssertNotEqual(try make("full-check", more: ["WRITES": "t1"]), 0)
        XCTAssertEqual(ending, "full check: FAILED")
        for gate in ["check", "app-check"] { line("full check: no record \(gate), the tree changed while it ran") }
        XCTAssertEqual(recorded, [])
        try FileManager.default.removeItem(atPath: "\(app)/written-by-a-job")

        XCTAssertNotEqual(try make("full-check", more: ["NO_TOOLCHAIN": "1"]), 0)
        line("full check: no record check, bin/package couldn't say this machine's toolchain")
        XCTAssertEqual(try make("check", more: ["MAKEFLAGS": "e"]), 0, said)
        XCTAssertEqual(ending, "full check: PASSED IN PART")
        line("so nothing that passes will be recorded")
        XCTAssertEqual(try make("check", more: ["SPEC_SPLIT": "0%4"]), 0, said)
        line("check ran, but SPEC_SPLIT was set in its environment, so it wasn't recorded")
        XCTAssertEqual(recorded, [])

        try FileManager.default.createDirectory(atPath: store.folder, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(store.folder, 0o777), 0)
        XCTAssertNotEqual(try make("full-check"), 0)
        line("full check: no record check, it wasn't recorded: ")
        line("isn't this user's alone")
        XCTAssertEqual(chmod(store.folder, 0o700), 0)
        // A check that changed the keychain search list: every gate recorded, and the run itself not.
        XCTAssertNotEqual(try make("full-check", more: ["SPOILS": "1"]), 0)
        line("keychain-list-guard: the keychain search list changed while")
        XCTAssertEqual(recorded, ["app-check+full", "check+full"])
    }
}
