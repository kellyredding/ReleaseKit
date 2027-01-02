import XCTest
@testable import ReleaseTools

/// What a commit's message and the lines it adds are held to, by the kit's rules and an app's own ids.
final class CommitRulesTests: ToolsTestCase {
    private let phase = Made.phase, pr = Made.pr, plan = Made.plan

    private func rules(_ change: (inout CommitRules.Half) -> Void = { _ in }) throws -> CommitRules {
        var half = CommitRules.Half()
        change(&half)
        return try CommitRules(half)
    }
    private func app(_ half: inout CommitRules.Half) {
        half.messageIds = ["job-[0-9a-f]{4}", "job id %s; say why in words"]
        half.lineIds = ["task-[0-9a-f]{4}", "task id %s: say why in words"]
        half.examples = ["job-0000", "task-0000"]
        half.skipped = ["data/*", "tools/words"]
        half.commentsOnly = ["spec/*"]
    }
    private func bad(_ message: String, _ says: String..., rules: CommitRules? = nil, line: UInt = #line) throws {
        let faults = try (rules ?? self.rules()).faults(inMessage: RawText.encode(message))
        for words in says { XCTAssertTrue(faults.contains { $0.contains(words) }, "\(message): \(faults)", line: line) }
        XCTAssertFalse(faults.isEmpty, message, line: line)
    }
    private func good(_ message: String, rules: CommitRules? = nil, line: UInt = #line) throws {
        XCTAssertEqual(try (rules ?? self.rules()).faults(inMessage: RawText.encode(message)), [], message, line: line)
    }

    // MARK: - A message

    func testTheSubjectAndTheBody() throws {
        let zeros = { String(repeating: "0", count: $0) }, form = "the subject isn't <type>(<scope>): <description>"
        try bad("fix: \(zeros(68))", "the subject is 73 characters; keep it to 72")
        try good("fix: \(zeros(63)) é —")
        for subject in ["Fixed stuff", "feature(hooks): x", "fix(hooks):", "fix:x", "fix(): x"] { try bad(subject, form) }
        for type in ["feat", "fix", "docs", "style", "refactor", "perf", "test", "chore"] { try good("\(type)(a-scope): do it") }
        try good("docs: fix a link")
        try bad("fix: x\n\nfirst\n\(zeros(81))", "line 4 is 81 characters; wrap the body at 80")
        try good("fix: x\n\n\(zeros(80))\n\(String(repeating: "é", count: 80))")
    }

    func testWordsThatMeanNothingOnceMerged() throws {
        // Words refused, then words beside them that pass.
        for (words, near) in [
            ("\(pr)12", "PRs and more"), ("PR" + "#3", "the PR alone"), ("stac" + "ked on", "stacked up"), ("stac" + "ks on", "the stack"),
            ("in the pri" + "or PR", "in the prior run"), ("in the ne" + "xt PR", "in the next run"), ("in a la" + "ter PR", "a later run"), ("added in P" + "R", "added in a run"),
            ("before P" + "R", "before the run"), ("after P" + "R", "after the run"), ("This com" + "mit", "this commit"), ("This cha" + "nge", "The change"),
            ("This P" + "R", "That run"), ("This bra" + "nch", "The branch"), ("\(phase) two", "Phased out"), ("v2 \(plan)", "the \(plan) v2x"), ("pitch li" + "ne", "a pitch"),
            ("per \(plan) §4", "per the \(plan)"), ("per \(plan) v3", "a \(plan)"),
        ] {
            try bad("fix: x\n\nLeft by \(words) there.", "line 3: \"", "means nothing once merged; name what changed instead")
            try good("fix: x\n\nLeft by \(near) there.")
        }
        try bad("fix: after P" + "R work", "line 1: \"after P" + "R\" means nothing")
    }

    func testAttribution() throws {
        try bad("fix: x\n\nCo-Authored-By: Someone <someone@example.com>", "line 3: no attribution (\"Co-Authored-By:\")")
        try bad("fix: x\n\nco-authored-by: someone", "no attribution")
        try bad("fix: x\n\nGenerated with a tool", "no attribution (\"Generated with\")")
        try bad("fix: x\n\nFrom noreply@anthro" + "pic.com", "no attribution")
        try good("fix: x\n\nClaude Code records the prompt once.")
    }

    func testWhatAMessagesRulesPassOver() throws {
        let long = String(repeating: "0", count: 90), cut = "# ------------------------ >8 ------------------------"
        try good("fix: x\n\nwhy\n# \(phase) 2, \(pr)12 and \(long)")
        try good("# \(phase) 2\n\n \nfix: x")
        try good("fix: x\n\nwhy\n\(cut)\n+\(phase) 2 \(long)")
        try bad("fix: x\n\n\(phase) 2\n# a comment\n\(cut)", "line 3: \"")
        for subject in ["Merge branch 'other'", "fixup! Fixed stuff", "squash! Fixed stuff", "amend! Fixed stuff", "Revert \"Fixed stuff\"", "Reapply \"Fixed stuff\""] {
            try good("\(subject)\n\n\(long)")
        }
        try bad("Merged branch", "the subject isn't")
    }

    func testAnAppsIds() throws {
        let app = try rules(app)
        try bad("fix: x\n\nsee job-1a2b.", "line 3: job id job-1a2b; say why in words", rules: app)
        try good("fix: x\n\nlike job-0000.", rules: app)
        try good("fix: x\n\nmyjob-1a2b and job-1a2bc", rules: app)
        try good("fix: x\n\nStage 2 and task-1a2b", rules: app)
        refuses("RK_COMMIT_LINE_IDS takes a pattern and then its sentence") { try self.rules { $0.lineIds = ["one"] } }
        refuses("RK_COMMIT_MESSAGE_IDS holds a pattern bash can't read: a(") { try self.rules { $0.messageIds = ["a(", "x"] } }
    }

    // MARK: - Added lines

    private func faults(_ file: String, _ text: String, _ rules: CommitRules) -> [String] {
        rules.read([AddedLine(file: file, line: 1, text: RawText.encode(text)[...])]).flatMap { rules.faults(inLine: $0.text) }
    }

    func testAddedLines() throws {
        let rules = try rules(), says = "means nothing once merged; say what the code holds instead"
        for (words, near) in [("\(phase) 2", "\(phase) two"), ("\(pr)4", "PR four"), ("per \(plan) v3", "per the \(plan)"), ("per \(plan) §", "a \(plan) §"), ("v3 \(plan)", "v3 of the \(plan)")] {
            XCTAssertEqual(faults("src/a.js", "// \(words) cleanup", rules), ["\"\(words)\" \(says)"])
            XCTAssertEqual(faults("src/a.js", "// \(near) cleanup", rules), [])
        }
        XCTAssertEqual(faults("latin.txt", "caf\u{F7E9} \(phase) 2", rules).count, 1)
        XCTAssertEqual(faults("latin.txt", "caf\u{F7E9} \u{F7FF}\u{F7FE} plain", rules), [])
        XCTAssertEqual(faults("docs/c.md", "\(phase) 2", rules), [])
        XCTAssertEqual(faults("vendor/ReleaseKit/d.sh", "# \(phase) 2", rules), [])
        XCTAssertEqual(faults("vendor/other/d.sh", "# \(phase) 2", rules).count, 1)
    }

    func testWhatAnAppsHalfSaysOfLines() throws {
        let rules = try rules(app)
        XCTAssertEqual(faults("src/b.sh", "# task-1a2b", rules), ["task id task-1a2b: say why in words"])
        XCTAssertEqual(faults("src/b.sh", "# task-0000, xtask-1a2b, job-1a2b", rules), [])
        XCTAssertEqual(faults("src/b.sh", "# task-0000 and task-1a2b", rules), ["task id task-1a2b: say why in words"])
        for file in ["data/x.txt", "data/in/x.txt", "tools/words", "docs/e.md"] { XCTAssertEqual(faults(file, "\(phase) 2, task-1a2b", rules), [], file) }
        // A file read in its comments alone.
        XCTAssertEqual(faults("spec/a.sh", "x=\"#{y} \(phase) 2\"", rules), [])
        XCTAssertEqual(faults("spec/a.sh", "x=1  # \(phase) 2", rules).count, 1)
        XCTAssertEqual(faults("spec/b.js", "x # task-1a2b", rules), [])
        XCTAssertEqual(faults("spec/b.js", "ok('task-1a2b'); // fine", rules), [])
        XCTAssertEqual(faults("spec/b.js", "n = 2  // task-1a2b", rules).count, 1)
        XCTAssertEqual(faults("spec/b.js", " * task-1a2b in a block", rules).count, 1)
    }

    func testALinesComment() {
        for (file, text, comment) in [
            ("a.sh", "x # y", "# y"), ("a.sh", "x \"#\" '# a' `#`", ""), ("a.sh", #"x "\"" # y"#, "# y"), ("a.sh", "x // y", ""), ("a", "#{x} #y", "#y"), ("a.swift", "x // y # z", "// y # z"),
            ("a.swift", "x # y", ""), ("a.swift", "\t/* y", "\t/* y"), ("a.sh", "  * y", "  * y"), ("a.b/c", "x # y", "# y"),
        ] { XCTAssertEqual(RawText.decode(CommitRules.comment(in: Bytes(text.utf8)[...], of: file)), comment, "\(file): \(text)") }
        // A line of 1.6 MB, which an older way of looking took the square of.
        let began = Date()
        XCTAssertEqual(CommitRules.comment(in: Bytes(repeating: 0x30, count: 1_600_000)[...], of: "a.sh"), [])
        XCTAssertLessThan(Date().timeIntervalSince(began), 30)
    }

    // MARK: - What a diff adds

    func testTheLinesADiffAdds() throws {
        let diff = """
        diff --git a/old.swift b/old.swift
        index 1..2 100644
        --- a/old.swift
        +++ b/old.swift
        @@ -2,0 +3,2 @@ func x() {
        +one
        +++ two
        @@ -9 +12 @@
        -gone
        +three
        \\ No newline at end of file
        diff --git a/b c b/b c
        new file mode 100644
        --- /dev/null
        +++ b/b c\t
        @@ -0,0 +1 @@
        +four
        diff --git "a/q\\"q" "b/q\\"q"
        --- /dev/null
        +++ "b/q\\"q"
        @@ -0,0 +1 @@
        +five
        diff --git a/gone b/gone
        similarity index 100%
        """
        XCTAssertEqual(try Diff.added(Bytes(diff.utf8)).map { "\($0.file):\($0.line) \(RawText.decode($0.text))" },
                       ["old.swift:3 one", "old.swift:4 ++ two", "old.swift:12 three", "b c:1 four", "q\"q:1 five"])
        XCTAssertThrowsError(try Diff.added(Bytes("diff --git a/a b/a\n@@ -0,0 nothing @@\n+x\n".utf8)))
    }
}
