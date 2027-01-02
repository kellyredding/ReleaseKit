import XCTest
@testable import ReleaseTools

/// README.md's account of the check and the hooks: the names an app sets, and what it is told of each.
final class ReadmeTests: ToolsTestCase {
    /// The lines from the heading HEAD to the next of its level or above, as one line, a code block's "#"
    /// being no heading.
    private func section(_ head: String) throws -> String {
        let level = head.prefix { $0 == "#" }.count
        var lines: [Substring] = [], inCode = false, isIn = false
        for line in try String(contentsOfFile: "\(Self.root)/README.md", encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("```") { inCode.toggle() }
            let marks = line.prefix { $0 == "#" }.count
            if !inCode, isIn, (1...level).contains(marks) { break }
            if !inCode, line == head { isIn = true }
            if isIn { lines.append(line) }
        }
        XCTAssertFalse(lines.isEmpty, head)
        return lines.joined(separator: " ").split(separator: " ").joined(separator: " ")
    }
    private func names(in text: String) throws -> Set<String> {
        let pattern = try NSRegularExpression(pattern: "RK_COMMIT_[A-Z_]*[A-Z]")
        return Set(pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) })
    }

    func testTheHooksNames() throws {
        let hooks = try section("### Git hooks"), read = try names(in: String(contentsOfFile: "\(Self.root)/scripts/git-hook", encoding: .utf8))
        XCTAssertEqual(read, ["RK_COMMIT_COMMENT_FILES", "RK_COMMIT_ID_EXAMPLES", "RK_COMMIT_LINE_IDS", "RK_COMMIT_MESSAGE_IDS", "RK_COMMIT_SKIP_FILES"])
        XCTAssertEqual(try names(in: hooks), read)
        XCTAssertEqual(try names(in: section("### Names")), read)
        for words in ["pre-commit", "commit-msg", "pre-push", "scripts/git-hook", "scripts/git-hook.app.sh", "git-hook range", "git_hooks=none", "main_commits=allowed", "core.hooksPath",
                      "| `pre-merge-commit` | a merge commit |", "rk_commit_line", "rk_commit_refuse", "over an app's own hooks of those names",
                      "A half sets no trap, since one could let a commit through unchecked",
                      "git runs neither `pre-commit` nor `commit-msg` for a `git cherry-pick`, `git revert` or `git am` that applies cleanly, nor for `git am --continue`, so each of these can still commit on `main`.",
                      "After a conflict, `git cherry-pick --continue`, `git revert --continue` and `git commit` run `pre-commit`, which refuses there."] {
            XCTAssertTrue(hooks.contains(words), words)
        }
        let choices = try section("### Choices: `releasekit.conf`")
        for words in ["| `git_hooks` | `kit`, `none` | `kit` |", "| `main_commits` | `refused`, `allowed` | `refused` |"] { XCTAssertTrue(choices.contains(words), words) }
        XCTAssertEqual(choices.components(separatedBy: "_commits` |").count, 2)
        XCTAssertTrue(try section("### Hooks").contains("| `rk_commit_line FILE TEXT` |"))
        let breaks = try section("### What the next release breaks")
        for words in [".githooks/", "main_commits=allowed", "scripts/git-hook.app.sh", "make hooks", "bin/vendor",
                      "`git_hooks=none`, like any line new here, goes in the same commit as the vendoring", "v0.11.0 refuses a line it doesn't know", "going back to it means taking the line out"] {
            XCTAssertTrue(breaks.contains(words), words)
        }
    }

    func testTheSweepAndTheCanaries() throws {
        let swift = try section("### Code Swift miscompiles"), readme = try String(contentsOfFile: "\(Self.root)/README.md", encoding: .utf8)
        for words in ["(`Lint/rule-tests/`)", "rules that no longer pass their own tests", "a submodule or another repository inside one", "or a link to a folder there", "the kit's own canaries aside",
                      "in a folder named `Canary` is refused", "never from the environment", "The sweep refuses without it", "would outlive a change of `ast-grep`", "none of git's `*_PATHSPECS` settings",
                      "SIGSEGV, SIGBUS, SIGILL, SIGTRAP or SIGABRT", "`swift` on `PATH` is another compiler"] { XCTAssertTrue(swift.contains(words), words) }
        for words in ["`Lint/rule-tests/`,", "counts as one of them, named or not", "\n| `RK_SWEEP_FOLDERS` |", "`Lint/rules/`", "`Lint/Canary/`", "It exits 0 when each is fixed or affected", "\nRK_SWEEP_FOLDERS = ",
                      "RK_TOOLS=\"ast-grep\"   # with any other tools it names\nRK_PACKAGE_GATES=\"releasekit-sweep releasekit-canary\""] { XCTAssertTrue(readme.contains(words), words) }
        XCTAssertFalse(readme.contains("without the rules"))
        let maintaining = try String(contentsOfFile: "\(Self.root)/MAINTAINING.md", encoding: .utf8).split { $0.isWhitespace }.joined(separator: " ")
        XCTAssertTrue(maintaining.contains("An app that names none is still asked about `RK_SWEEP_FOLDERS`"))
        XCTAssertFalse(maintaining.contains("records as 0.7.0 did"))
    }

    func testTheChecksKinds() throws {
        let details = try section("### Private details")
        XCTAssertTrue(details.contains("each right after a `_`, a percent code such as `%0A` or a written `\\n` too"))
        let core = try String(contentsOfFile: "\(Self.root)/scripts/disclosure-core.sh", encoding: .utf8)
        let words = core.components(separatedBy: "rk_program_say kind ").dropFirst().map { String($0.prefix { $0 != " " }) }
        XCTAssertEqual(words.count, 14)
        // Each the half can call is one the program knows, and one the table gives.
        for word in words {
            XCTAssertNoThrow(try Kinds.named(word, word == "kind" ? ["a", "", "b"] : ["a"], machine: { [] }), word)
            XCTAssertTrue(word == "kind" ? details.contains("rk_disclosure_kind ") : details.contains("| `\(word)` |"), word)
        }
    }
}
