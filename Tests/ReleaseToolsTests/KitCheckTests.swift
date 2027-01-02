import XCTest
@testable import ReleaseTools

/// bin/kit-check: what each swift is given, and how a pass in part and a failure end.
final class KitCheckTests: KitTestCase {
    func testTheBuildIsHeldByTheLimitAndBothSwiftsGetTheSettingsBehindCleanEnv() {
        let environment = [KitCheck.settings: "RKT_ONLY_SPEC=a-spec\n", "RK_TESTS_FILE": "/logs/tests.tests"]
        XCTAssertEqual(KitCheck.job("build", environment), ["bin/test-limit", "--", "bin/clean-env", "RKT_ONLY_SPEC=a-spec", "swift", "build", "--build-tests"])
        XCTAssertEqual(KitCheck.job("tests", environment), ["bin/clean-env", "RKT_ONLY_SPEC=a-spec", "RK_TESTS_FILE=/logs/tests.tests", "swift", "test", "--skip-build"])
        XCTAssertNil(KitCheck.job("lint", environment))
    }

    func testAPartPassesInPartAndASettingGivenBeforeTheScriptIsRefused() {
        guard case .success(let whole) = KitCheck.plan(["OTHER=1", "RKT_ONLY_SPEC=", "RKT_QUICK=0"], [:]) else { return XCTFail() }
        XCTAssertEqual(whole, .init(with: ["bin/kit-check", "--job"], builds: ["build"], tests: ["tests"]))
        XCTAssertEqual(whole.limit, 300)
        guard case .success(let part) = KitCheck.plan(["RKT_ONLY_SPEC=a-spec", "RKT_QUICK=1"], [:]) else { return XCTFail() }
        XCTAssertEqual(part.left, ["the other specs|RKT_ONLY_SPEC names only some", "unchanged specs|RKT_QUICK leaves out what passed on the same inputs"])
        func refused(_ words: [String], _ environment: [String: String] = [:]) -> String {
            if case .failure(let refusal) = KitCheck.plan(words, environment) { return refusal.words }
            return ""
        }
        for name in ["RKT_QUICK", "RKT_ONLY_SPEC"] { XCTAssertEqual(refused([], [name: "1"]), "kit-check: give \(name) after the script, as bin/kit-check \(name)=...") }
        for said in [refused(["RKT_ANSWERS_AGAIN=1"]), refused([], ["RKT_ANSWERS_AGAIN": "1"])] {
            XCTAssertTrue(said.contains("Run, by hand: bin/clean-env RKT_ANSWERS_AGAIN=1"), said)
        }
        for word in ["nope", "1=2", "--job-x"] { XCTAssertEqual(refused([word]), "usage: kit-check [NAME=VALUE]...") }
    }

    /// One real run of the script over a stand-in kit, whose swift builds and tests nothing: the program
    /// built for the tests, two-stage, the limit and bin/clean-env are the real ones.
    func testARunOfTheScriptEndsInTheLinesAndShowsAFailingJobsLog() throws {
        let kit = "\(folder)/kit", manager = FileManager.default
        try manager.createDirectory(atPath: "\(kit)/bin", withIntermediateDirectories: true)
        try manager.createDirectory(atPath: "\(kit)/scripts", withIntermediateDirectories: true)
        for name in ["bin/kit-check", "bin/test-limit", "bin/clean-env", "scripts/program.sh"] { try manager.copyItem(atPath: "\(Self.root)/\(name)", toPath: "\(kit)/\(name)") }
        try write("\(folder)/stand-in/swift", """
        #!/bin/dash
        echo "$* only=${RKT_ONLY_SPEC-none} run=${RK_CHECK_RUN-none}" >>'\(folder)/ran'
        [ "$1" = test ] || exit 0
        printf 'started\\t1\\ttest/a-spec\\npassed\\t56\\ttest/a-spec\\n' >>"$RK_TESTS_FILE"
        [ -f '\(folder)/fail' ] || exit 0
        printf 'started\\t1\\ttest/bad-spec\\nfailed\\t7\\ttest/bad-spec\\n' >>"$RK_TESTS_FILE"
        echo "test/bad-spec exited 1: FAIL  the made-up case"
        exit 1
        """)
        XCTAssertEqual(chmod("\(folder)/stand-in/swift", 0o755), 0)
        let more = ["PATH": "\(folder)/stand-in:\(Repo.path)", "RK_PROGRAM_STORE": try store(root: kit)]
        func run(_ words: String...) throws -> Int32 { wait(try start([Programs.find("bash", path: Repo.path)!, "\(kit)/bin/kit-check"] + words, more)) }
        XCTAssertEqual(try run("RKT_ONLY_SPEC=a-spec"), 0, read("run.out") + read("run.err"))
        XCTAssertEqual(read("ran"), "build --build-tests only=a-spec run=none\ntest --skip-build only=a-spec run=none\n")
        let out = read("run.out")
        for line in ["full check: slowest test 56.0 s, test/a-spec", "full check: not run the other specs, RKT_ONLY_SPEC names only some", "full check: PASSED IN PART"] {
            XCTAssertTrue(out.contains("\(line)\n"), out)
        }
        XCTAssertTrue(out.contains("limit 300 s"), out)
        try write("\(folder)/fail", "")
        XCTAssertEqual(try run(), 1)
        for line in ["test/bad-spec exited 1: FAIL  the made-up case", "full check: failed test test/bad-spec", "full check: FAILED"] {
            XCTAssertTrue(read("run.out").contains("\(line)\n"), read("run.out"))
        }
    }
}
