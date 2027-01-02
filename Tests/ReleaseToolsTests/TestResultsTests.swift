import XCTest
@testable import ReleaseTools

/// What is read of a job's tests, from each of the three places, and the lines said of them.
final class TestResultsTests: ToolsTestCase {
    private var logs = ""

    override func setUpWithError() throws { logs = try scratch() }

    private func put(_ name: String, _ text: String) throws { try write("\(logs)/\(name)", bytes: Bytes(text.utf8)) }
    /// Job NAME, its tests begun at 100, comes to exactly these, a | for each tab.
    private func reads(_ name: String, _ expected: String, stop: Int? = nil, folders: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        let read = TestResults.read(logs, name, began: 100, stop: stop, folders: folders)
        XCTAssertEqual(read?.joined(separator: "\n").replacingOccurrences(of: "\t", with: "|"), expected, file: file, line: line)
    }

    func testTheLinesOfATestsFile() throws {
        try put("lines.tests", "started\t100\ta\npassed\t1.5\ta\nstarted\t101\ta loop\nstarted\t102\ta loop\npassed\t2\ta loop\n"
            + "pending\t0\tlater\nexploded\t1\todd\nfailed\t3\ta name\twith a tab\nhalf a li")
        let read = "T|1.500|a\nT|2.000|a loop\nS|later\nT|1.000|odd\nF|odd\nT|3.000|a name with a tab\nF|a name with a tab"
        reads("lines", "\(read)\nR|9.0|a loop\nC|2|lines", stop: 111)
        try put("lines.status", "0 9\n")
        reads("lines", "\(read)\nF|a loop\nC|2|lines")

        try put("marked.tests", "started\t100\tput off\nmarked-pending\t1\tput off\nskipped\t0\tleft\npending\t0\tlater\n")
        try put("marked.status", "0 1\n")
        reads("marked", "S|put off (it marked itself pending)\nS|left\nS|later\nC|0|marked")

        try put("between.tests", "passed\t2\tfirst\n")
        reads("between", "T|2.000|first\nC|1|between\nR|30.0|between", stop: 130)
        reads("between", "T|2.000|first\nC|1|between\nF|between")
        try put("between.status", "1 4\n")
        reads("between", "T|2.000|first\nC|1|between\nF|between")
    }

    func testJUnitXMLWithAFileAndALine() throws {
        try put("crystal.junit/output.xml", """
        <?xml version="1.0"?>
        <testsuite tests="3" failures="1">
          <testcase file="/real/app/spec/a_spec.cr" classname="spec.a_spec" name="keeps &quot;x&quot; &amp; &lt;y&gt;" line="7" time="1.5e-1"/>
          <testcase file="spec/b_spec.cr" classname="spec.b_spec" name="breaks a&gt;b" line="3" time="2.0"><failure message="a &lt;testcase&gt;"/></testcase>
          <testcase file="spec/b_spec.cr" name="waits" line="9" time="0.0">
            <skipped/>
          </testcase>
        </testsuite>
        """)
        try put("crystal.status", "1 3\n")
        reads("crystal", "T|0.150|spec/a_spec.cr:7 keeps \"x\" & <y>\nT|2.000|spec/b_spec.cr:3 breaks a>b\nF|spec/b_spec.cr:3 breaks a>b\nS|spec/b_spec.cr:9 waits\nC|1|crystal",
              folders: ["/real/app/"])
    }

    func testJUnitXMLOfAFileAClassAndAFolderForEachTask() throws {
        try put("gradle.junit/TEST-a.xml", """
        <testsuite>
          <testcase name="adds()" classname="com.example.SumTest" time="0.25" />
          <system-out><![CDATA[ a log's own <testcase name="no" time="9"> ]]></system-out>
          <testcase name="takes > away()" classname="com.example.SumTest" time="1,000.5">
            <error message="gone">trace</error>
          </testcase>
        </testsuite>
        """)
        try put("gradle.junit/TEST-b.xml", "<testsuite><testcase name=\"ends\" classname=\"com.example.EndTest\" time=\"2\"/></testsuite>\n")
        try put("gradle.status", "1 3\n")
        reads("gradle", "T|0.250|com.example.SumTest.adds\nT|1000.500|com.example.SumTest.takes > away\nF|com.example.SumTest.takes > away\nT|2.000|com.example.EndTest.ends\nC|2|gradle")
        // Gradle's results copied a folder for each task, as an app's runner copies them.
        try put("tasks.junit/testDebugUnitTest/TEST-SumTest.xml", "<testsuite><testcase name=\"adds\" classname=\"SumTest\" time=\"1\"/></testsuite>\n")
        try put("tasks.junit/lintVital/TEST-LintTest.xml", "<testsuite><testcase name=\"lints\" classname=\"LintTest\" time=\"2\"/></testsuite>\n")
        try put("tasks.status", "0 30\n")
        reads("tasks", "T|2.000|LintTest.lints\nT|1.000|SumTest.adds\nC|2|tasks")
    }

    func testXCTestsOwnLines() throws {
        try put("swift.log", """
        Test Suite 'SumTests' started at 2026-01-01 00:00:00.000.
        Test Case '-[ExampleTests.SumTests testAdds]' started.
        Test Case '-[ExampleTests.SumTests testAdds]' passed (1.250 seconds).
        Test Case '-[ExampleTests.SumTests testTakes]' started.
        printed with no line breakTest Case '-[ExampleTests.SumTests testTakes]' failed (0.750 seconds).
        Test Case '-[ExampleTests.SumTests testLater]' started.
        Test Case '-[ExampleTests.SumTests testLater]' skipped (0.001 seconds).
        Test Case '-[ExampleTests.SumTests testHangs]' started.

        """)
        let read = "T|1.250|SumTests.testAdds\nT|0.750|SumTests.testTakes\nF|SumTests.testTakes\nS|SumTests.testLater"
        reads("swift", "\(read)\nF|SumTests.testHangs\nC|1|swift")
        reads("swift", "\(read)\nR|28.0|SumTests.testHangs\nC|1|swift", stop: 130)
    }

    func testSwiftTestingsOwnLines() throws {
        try put("testing.log", """
        \t Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.044) seconds
        ◇ Test run started.
        ↳ Testing Library Version: 2503
        ◇ Suite Sums started.
        ◇ Test adds() started.
        ◇ Test takesEach(_:) started.
        ◇ Test case passing 1 argument n → 1 to takesEach(_:) started.
        ➜ Test skips() skipped: "left for later"
        ➜ Test skipsBare() skipped.
        ◇ Test "says it started." started.
        ✔ Test adds() passed after 0.250 seconds.
        printed with no line break✔ Test takesEach(_:) with 2 test cases passed after 0.500 seconds.
        ◇ Test breaks() started.
        ✘ Test breaks() recorded an issue at Sums.swift:11:27: Expectation failed: it was skipped: no, it passed after 3 seconds
        ✘ Test breaks() failed after 1.250 seconds with 1 issue.
        ◇ Test knows() started.
        ━ Test knows() recorded a known issue at Sums.swift:6:43: Expectation failed: 1 + 1 == 3
        ━ Test knows() passed after 0.001 seconds with 1 known issue.
        ◇ Test cancels() started.
        ➜ Test cancels() was cancelled after 0.001 seconds: "nothing to do here"
        ✔ Suite Sums passed after 0.001 seconds.

        """)
        let read = "S|skips()\nS|skipsBare()\nT|0.250|adds()\nT|0.500|takesEach(_:)\nT|1.250|breaks()\nF|breaks()\nT|0.001|knows()\nS|cancels()"
        reads("testing", "\(read)\nF|\"says it started.\"\nC|3|testing")
        reads("testing", "\(read)\nR|28.0|\"says it started.\"\nC|3|testing", stop: 130)
        try put("anew.log", "✔ Test adds() was fine after 0.250 seconds.\n- Test adds() passed after 0.250 seconds.\n\t Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.044) seconds\n")
        try put("anew.status", "0 4\n")
        reads("anew", "C|0|anew\nF|anew|no test ran")
    }

    func testAJobWithNoneOfThemIsOneTest() throws {
        try put("plain.log", "nothing a test runner says\n")
        try put("plain.status", "0 38\n")
        try put("empty.status", "2 3\n")
        try put("empty.tests", "")
        reads("plain", "T|38.000|plain")
        reads("empty", "T|3.000|empty\nF|empty")
        reads("gone", "R|30.0|gone", stop: 130)
        reads("gone", "F|gone")
        try put("closed.log", "x\n")
        XCTAssertEqual(chmod("\(logs)/closed.log", 0), 0)
        XCTAssertNil(TestResults.read(logs, "closed", began: 100, stop: nil, folders: []), "what can't be read is never a pass")
    }

    func testAToolsOwnLineThatItRanNone() throws {
        let waited = "Another instance of SwiftPM (PID: 123) is already running using '/tmp/example/.build', waiting until that process has finished execution..."
        for (n, line) in ["\t Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.003) seconds", "warning: No matching test cases were run",
                          "\(waited)warning: No matching test cases were run", "✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.",
                          "0 examples, 0 failures, 0 errors, 0 pending"].enumerated() {
            try put("none-\(n).log", "\(line)\n")
            try put("none-\(n).status", "0 4\n")
            reads("none-\(n)", "C|0|none-\(n)\nF|none-\(n)|no test ran")
        }
        // JUnit XML with no case in it, or a file and a folder made for tests and left empty.
        try put("crystal.junit/output.xml", "<testsuite tests=\"0\" skipped=\"0\" errors=\"0\" failures=\"0\" time=\"0.0\"></testsuite>\n")
        try FileManager.default.createDirectory(atPath: "\(logs)/made.junit", withIntermediateDirectories: true)
        try put("made.tests", "")
        try put("made.status", "0 3\n")
        try put("crystal.status", "0 3\n")
        reads("crystal", "C|0|crystal\nF|crystal|no test ran")
        reads("made", "C|0|made\nF|made|no test ran")
        // One run of a job's that ran some is enough, and a job stopped first is still running.
        try put("made.log", "0 examples, 0 failures, 0 errors, 0 pending\n2 examples, 0 failures, 0 errors, 0 pending\n")
        reads("made", "C|1|made\nT|3.000|made")
        try put("none-0.status", "")
        reads("none-0", "R|30.0|none-0", stop: 130)
        // An empty Crystal run after one bin/spec-split split passes, by its lines or by NAME.tests.
        try put("split.log", "shard 0: 12 examples, 0 failures, 3 s\n12 examples in 4 processes, 3 s\n0 examples, 0 failures, 0 errors, 0 pending\n")
        try put("events.log", "0 examples, 0 failures, 0 errors, 0 pending\n")
        try put("events.tests", "started\t100\tspec/a_spec.cr:3 adds\npassed\t1\tspec/a_spec.cr:3 adds\n")
        try put("split.status", "0 5\n")
        try put("events.status", "0 5\n")
        reads("split", "C|1|split\nT|5.000|split")
        reads("events", "T|1.000|spec/a_spec.cr:3 adds\nC|1|events")
    }

    /// Gradle 9.7.1's task lines, from a made-up project with its java plugin alone and test tasks given the
    /// names an app's build has.
    func testGradlesTaskLines() throws {
        func printed(_ lines: [String]) throws {
            try put("gradle.log", lines.joined(separator: "\n") + "\n")
            try put("gradle.status", "0 4\n")
        }
        let none = "C|0|gradle\nF|gradle|no test ran", one = "T|4.000|gradle"
        for task in [":test", ":app:test", ":app:testDebugUnitTest", ":app:connectedDebugAndroidTest", ":lib:none:testDebugUnitTest"] {
            try printed(["> Task \(task) NO-SOURCE"])
            reads("gradle", none)
        }
        let empty = "> Task :app:testDebugUnitTest NO-SOURCE"
        for lines in [[empty, "> Task :test"], [empty, "> Task :lib:sub:test"], [empty, "> Task :lib:sub:testDebugUnitTest"],
                      [empty, "> Task :lib:sub:connectedDebugAndroidTest"], [empty, "> Task :app:test", "> Task :lib:sub:test"]] {
            try printed(lines)
            reads("gradle", one)
        }
        // connectedAndroidTest only gathers others; so does test in a module that printed a test…UnitTest
        // line; cached tests, other tasks that ran and an empty module beside them say no test ran here.
        for lines in [["> Task :app:connectedDebugAndroidTest NO-SOURCE", "> Task :app:connectedAndroidTest"], [empty, "> Task :app:test"],
                      [empty, "> Task :lib:sub:test UP-TO-DATE"], [empty, "> Task :lib:sub:test FROM-CACHE"],
                      ["> Task :lib:testDebugUnitTest UP-TO-DATE", "> Task :lib:test", empty],
                      [empty, "> Task :app:compileJava", "> Task :app:classes", "> Task :lib:sub:compileTestJava", "> Task :lib:sub:testClasses"]] {
            try printed(lines)
            reads("gradle", none)
        }
        for lines in [["> Task :compileJava NO-SOURCE", "> Task :app:processResources NO-SOURCE", "> Task :app:compileTestJava NO-SOURCE",
                       "> Task :app:compileTestKotlin NO-SOURCE", "> Task :lib:sub:processTestResources NO-SOURCE", "> Task :app:mergeDebugResources NO-SOURCE"],
                      ["> Task :lib:sub:test UP-TO-DATE"], ["> Task :lib:sub:test FROM-CACHE"]] {
            try printed(lines)
            reads("gradle", one)
        }
        // A bare line is no answer for a JUnit folder made and left empty; results that hold a test pass.
        try printed(["> Task :app:testDebugUnitTest"])
        try FileManager.default.createDirectory(atPath: "\(logs)/gradle.junit", withIntermediateDirectories: true)
        reads("gradle", none)
        try printed([empty])
        try put("gradle.junit/TEST-SumTest.xml", "<testsuite><testcase name=\"adds\" classname=\"SumTest\" time=\"1\"/></testsuite>\n")
        reads("gradle", "T|1.000|SumTest.adds\nC|1|gradle")
    }

    func testTheTenSlowestThenAllStillRunningFailedAndSkipped() {
        var results = [3, 12, 1, 7, 5, 9, 2, 11, 4, 10, 6, 8].map { "T\t\($0).04\tt\($0)" }
        results += ["R\t2.5\tshort", "F\tt3", "C\t12\tunit", "R\t9.0\tlong", "S\tlater"]
        let expected = ["full check: all tests added up 78 s, 12 tests"] + stride(from: 12, through: 3, by: -1).map { "full check: slowest test \($0).0 s, t\($0)" }
            + ["full check: still running 9.0 s, long", "full check: still running 2.5 s, short", "full check: failed test t3", "full check: skipped test later"]
        XCTAssertEqual(TestResults.summary(results), expected)
        XCTAssertEqual(TestResults.summary(["F\tx\tno test ran"]), ["full check: all tests added up 0 s, 0 tests", "full check: slowest test none", "full check: failed test x, no test ran"])
    }

    func testAnUnreadableLogLeavesNoCountedNameShown() throws {
        try put("unit.log", "Hidden: 1 passed, 0 failed\n")
        XCTAssertEqual(chmod("\(logs)/unit.log", 0), 0)
        var results = ["C\t1\tunit"], said: [String] = []
        XCTAssertFalse(TestResults.mustShow(logs, ["Hidden", "unit"], jobs: ["unit"], results: &results) { said.append($0) })
        XCTAssertEqual(results, ["C\t1\tunit", "F\tHidden", "F\tunit"])
        XCTAssertEqual(said, ["two-stage: whether Hidden unit showed their tests couldn't be read, so each counts as failed"])
    }
}
