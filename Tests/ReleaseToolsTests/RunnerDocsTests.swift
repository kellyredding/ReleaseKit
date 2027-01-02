import XCTest
@testable import ReleaseTools

/// What README.md, MAINTAINING.md and what an app is given are held to about the runner, the limit and what runs on them.
final class RunnerDocsTests: ToolsTestCase {
    /// The file's words, one space apart.
    private func words(_ file: String) throws -> String {
        try String(contentsOfFile: "\(Self.root)/\(file)", encoding: .utf8).split { $0.isWhitespace }.joined(separator: " ")
    }
    private func says(_ file: String, _ expected: String..., line: UInt = #line) throws {
        let text = try words(file)
        for words in expected { XCTAssertTrue(text.contains(words), "\(file) lacks: \(words)", line: line) }
    }

    func testHowTheLimitIsCalledWhatItExitsWithAndWhatItCantReach() throws {
        try says("README.md", "test-limit [--limit SECONDS] [--running FILE] [--spare TEXT]... -- COMMAND [ARG]...", "124 when it went over its limit",
                 "a session of its own, with no input and no terminal", "a Gradle daemon that was there before the run")
        try says("MAINTAINING.md", "`bin/test-limit` ends a process only on a proof", "a number can come round again as soon as its process has gone")
    }

    func testTheTwoStagesLimitWhatIsRefusedAndWhatMustShowUp() throws {
        try says("README.md", "The tests have 300 seconds", "`--limit` only lowers that", "A run that names no builds and no tests is refused",
                 "`--counted \"NAME...\"` names the programs whose tests must show up", "`NAME: N passed, M failed`", "an earlier run's never count",
                 "RK_CHECK_RUN", "`BASH_ENV` is cleared for the tests",
                 // What Gradle's test tasks say, and what still hides an empty run.
                 "Gradle's `> Task :app:testDebugUnitTest NO-SOURCE`", "`test`, `test…UnitTest` and `connected…AndroidTest`", "only cancels that",
                 "A task that only gathers others cancels nothing", "`UP-TO-DATE` or `FROM-CACHE` says neither", "has to make its tests run",
                 "`--quiet` prints no task lines", "goes in `--counted`")
        let readme = try words("README.md")
        XCTAssertFalse(readme.contains("as Gradle does where a task has no tests"))
        XCTAssertNil(readme.range(of: "--screen|limit off|screen running time", options: .regularExpression), "no second clock")
        try says("MAINTAINING.md", "`bin/two-stage` is the one printer of the `full check:` lines")
        XCTAssertTrue(VendoredPaths.all.contains("bin/test-limit"))
        try says("README.md", "`bin/two-stage`, `bin/test-limit`")
        try says("MAINTAINING.md", "`bin/test-limit`")
    }

    func testWhatTheSplitterDoesAtAStopAndInHalves() throws {
        try says("README.md", "`bin/spec-split` as another runner's job is the exception: its dry run and processes get no grace, whatever this says",
                 "a `bin/spec-split` that is another runner's job gives its dry run and processes none |",
                 "After such a stop a log doesn't give the reasons for the failures so far, which Crystal prints on a `TERM`.",
                 "only while its owner file holds that run's token and the device and inode of the lock file this run holds. A copy of a checkout, one put at the old path too, takes the note with it and has a lock of its own",
                 "| `--build-only` |", "| `--run-only` |", "another check's build")
        try says("MAINTAINING.md", "`bin/spec-split` gives its dry run and processes none as another runner's job, since it has a folder to remove before that runner's `KILL`")
    }

    /// Each class here is a job of ScriptsTests' pool, and the bundle's own run starts none of it.
    func testWhichRunLeavesTheseTestsToThePool() throws {
        let runner = "/base/usr/bin/xctest", bundle = "/base/ReleaseToolsTests.xctest"
        XCTAssertTrue(ToolsTestCase.isLeftToThePool([runner, bundle]))
        XCTAssertFalse(ToolsTestCase.isLeftToThePool([runner, "-XCTest", "ReleaseToolsTests.LockTests", bundle]))
        try says("MAINTAINING.md", "each other XCTest class of the pool's bundle and of `ReleaseToolsTests` is a job")
    }

    func testTheKitsOwnCheckIsNamedAndNoAppsIsGivenIt() throws {
        XCTAssertFalse(VendoredPaths.all.contains("bin/kit-check"))
        try says("MAINTAINING.md", "1. `bin/kit-check` passes")
        try says("README.md", "`bin/kit-check` from the repository root runs everything")
    }
}
