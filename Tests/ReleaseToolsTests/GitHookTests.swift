import XCTest
@testable import ReleaseTools

/// What each hook decides, in this process, over a real repository: the branch, a merge, the check for
/// private details, the lines a commit adds, and a range. RunTests holds that git runs them and heeds them.
final class GitHookTests: ToolsTestCase {
    private var repo: Repo!
    private let phase = Made.phase

    override func setUpWithError() throws {
        repo = try startingRepo { repo in
            try repo.put("old.swift", "// \(phase) 2", "let a = 1")
            try repo.put("moved.swift", "// \(phase) 2", "let c = 1", "let d = 2", "let e = 3")
            try FileManager.default.createSymbolicLink(atPath: "\(repo.root)/linked.js", withDestinationPath: "elsewhere")
            try repo.git("add", "-A")
            try repo.git("commit", "-qm", "chore: start")
            try repo.git("switch", "-q", "-c", "side")
        }
    }

    private let main = "pre-commit: refused; never commit on main, not even a version bump. main moves only by fast-forwarding to development at a release: commit on a feature branch off development\n"
    private let merge = "refused; history stays linear, so nothing is merged. Run git merge --abort, then rebase instead, and bring a branch up only with git merge --ff-only\n"
    private let linesSay = "pre-commit: refused; change the lines above and commit again\n"
    private let audit = "refused by the disclosure audit\n"

    private func hook(_ words: String..., world: World? = nil, settled change: (inout GitHook.Settings) -> Void = { _ in }) -> (status: Int32, said: String, handed: String) {
        var settings = GitHook.Settings(root: repo.root), said = "", handed = ""
        settings.check = .assembled(half(["kind", "odd", "", "o[d]dity"]))
        change(&settings)
        let status = GitHook(settings: settings, world: world ?? repo.world(), say: { said += $0 + "\n" }, hand: { handed += $0 }).run(words)
        return (status, said, handed)
    }
    /// What the check says of a commit that adds COUNT files with nothing to find.
    private func clean(_ count: Int) -> String { "private details: looked at \(count) files, as staged\nclean\n" }

    // MARK: - main, and a merge

    func testNoCommitOnMain() throws {
        XCTAssertEqual(hook("pre-commit").status, 0)
        try repo.git("switch", "-q", "main")
        // Before the check for private details, whatever that would say.
        XCTAssertTrue(hook("pre-commit") { $0.check = .unread } == (1, main, ""))
        XCTAssertTrue(hook("pre-commit") { $0.mainAllowed = true } == (0, clean(0), ""))
        XCTAssertEqual(hook("pre-merge-commit") { $0.mainAllowed = true }.said, "pre-merge-commit: " + merge)
        // A branch that is only another name for it, and HEAD as older gits had it.
        try repo.git("symbolic-ref", "refs/heads/alias", "refs/heads/main")
        try repo.git("symbolic-ref", "HEAD", "refs/heads/alias")
        XCTAssertEqual(hook("pre-commit").said, main)
        unlink("\(repo.root)/.git/HEAD")
        symlink("refs/heads/main", "\(repo.root)/.git/HEAD")
        XCTAssertEqual(hook("pre-commit").said, main)
        // On no branch, as in a rebase.
        let id = try repo.git("rev-parse", "HEAD")
        unlink("\(repo.root)/.git/HEAD")
        try write("\(repo.root)/.git/HEAD", id)
        XCTAssertEqual(hook("pre-commit").status, 0)
        // A linked worktree's own branch.
        try write("\(repo.root)/.git/HEAD", "ref: refs/heads/side")
        try repo.git("worktree", "add", "-q", "\(repo.root).aside", "main")
        let aside = GitHook.Settings(root: "\(repo.root).aside")
        var said = ""
        XCTAssertEqual(GitHook(settings: aside, world: repo.world(), say: { said += $0 + "\n" }, hand: { _ in }).run(["pre-commit"]), 1)
        XCTAssertEqual(said, main)
    }

    func testABranchGitCantName() throws {
        try write("\(repo.root)/.git/HEAD", "ref: refs/heads/.invalid")
        for answer in [nil, Answer(), Answer(status: 128)] as [Answer?] {
            let world = repo.world(changed: { $0.first == "symbolic-ref" ? answer : $0.first == "rev-parse" ? Answer(out: Bytes("\(self.repo.root)/.git\n\ntrue\nfalse\na\nb\nc\n".utf8)) : $1 })
            XCTAssertTrue(hook("pre-commit", world: world) == (2, "pre-commit: refused; git couldn't say which branch this is\n", ""))
        }
    }

    func testAMerge() throws {
        XCTAssertTrue(hook("pre-merge-commit") == (1, "pre-merge-commit: " + merge, ""))
        try write("\(repo.root)/.git/MERGE_HEAD", try repo.git("rev-parse", "HEAD"))
        XCTAssertTrue(hook("pre-commit") == (1, clean(0) + "pre-commit: " + merge, ""))
        // What the check finds in it is said first.
        try repo.put("a", "an oddity")
        try repo.git("add", "a")
        let found = hook("pre-commit")
        XCTAssertEqual(found.status, 1)
        XCTAssertTrue(found.said.contains("\n  odd\n    a:1\n") && found.said.hasSuffix("pre-commit: " + audit) && !found.said.contains("history stays linear"), found.said)
    }

    func testAFirstCommit() throws {
        let folder = try scratch()
        repo = try Repo("\(folder)/app", home: "\(folder)/home")
        try repo.put("a.js", "// \(phase) 2")
        try repo.git("add", "a.js")
        XCTAssertEqual(hook("pre-commit").said, main)
        try repo.git("symbolic-ref", "HEAD", "refs/heads/development")
        for check in [GitHook.PrivateCheck.assembled(half(["kind", "odd", "", "odd"])), .program(["/usr/bin/true"])] {
            let lines = hook("pre-commit") { $0.check = check }
            XCTAssertEqual(lines.status, 1)
            XCTAssertTrue(lines.said.contains("a.js:1: \"\(phase) 2\" means nothing once merged") && lines.said.hasSuffix(linesSay), lines.said)
        }
        try repo.git("rm", "-q", "--cached", "a.js")
        XCTAssertEqual(hook("pre-commit").status, 0)
    }

    // MARK: - The check for private details

    func testWhicheverCheckTheAppHas() throws {
        let log = "\(repo.root)/../log"
        try write("\(repo.root)/../check", "#!/bin/bash", "echo \"$@\" >\"$LOG\"; cat >>\"$LOG\"; echo 'it says' >&2; exit \"$ENDS\"")
        chmod("\(repo.root)/../check", 0o755)
        try write("\(repo.root)/message", "fix: x")
        for (words, given) in [(["pre-commit"], "--staged\n"), (["commit-msg", "message"], "--message message\n"), (["pre-push", "origin", "url"], "--push origin\nrefs/heads/a 1 refs/heads/a 0\n")] {
            for ends in [0, 1, 2] as [Int32] {
                let world = repo.world(["LOG": log, "ENDS": "\(ends)"], input: Bytes("refs/heads/a 1 refs/heads/a 0\n".utf8))
                var settings = GitHook.Settings(root: repo.root), said = ""
                settings.check = .program(["/bin/bash", "\(repo.root)/../check"])
                let status = GitHook(settings: settings, world: world, say: { said += $0 + "\n" }, hand: { _ in }).run(words)
                // 2 is the check's for what it couldn't search, which proves nothing clean.
                XCTAssertEqual(status, ends == 0 ? 0 : 1)
                XCTAssertEqual(said, "it says\n" + (ends == 0 ? "" : "\(words[0]): " + audit))
                XCTAssertEqual(RawText.decode(try Files.read(log)), given)
            }
            // A check that isn't there refuses: a missing file never turns it off.
            var settings = GitHook.Settings(root: repo.root), said = ""
            for (check, says) in [(GitHook.PrivateCheck.missing("scripts/check-disclosure.sh"), "refused; scripts/check-disclosure.sh isn't here to run, so nothing was checked for private details\n"),
                                  (.unread, audit), (.program(["/nowhere/check"]), audit)] {
                (settings.check, said) = (check, "")
                XCTAssertEqual(GitHook(settings: settings, world: repo.world(input: []), say: { said += $0 + "\n" }, hand: { _ in }).run(words), 1)
                XCTAssertEqual(said, "\(words[0]): " + says)
            }
        }
    }

    /// What git says is pushed, lost, would read as nothing at all, which an app's own check passes.
    func testAPushThatCouldntBeReadIsNoPass() throws {
        let passes = hook("pre-push", "origin", world: repo.world()) { $0.check = .program(["/usr/bin/true"]) }
        XCTAssertTrue(passes == (2, "pre-push: refused; what is being pushed couldn't be read\n", ""), "\(passes)")
    }

    /// The kit's own check, unable to look for a list that isn't here: 2, which is no pass.
    func testACheckThatCouldntLookIsNoPass() throws {
        try write("\(repo.root)/message", "fix: x")
        let listless = half(["kind", "odd", "", "o[d]dity"], lists: ["listed word|WORDS|~/nothing.txt|words|any-case"])
        for words in [["pre-commit"], ["commit-msg", "message"]] {
            var settings = GitHook.Settings(root: repo.root), said = ""
            settings.check = .assembled(listless)
            XCTAssertEqual(GitHook(settings: settings, world: repo.world(), say: { said += $0 + "\n" }, hand: { _ in }).run(words), 1)
            XCTAssertTrue(said.contains("there's no list of private words") && said.hasSuffix("\(words[0]): " + audit), said)
        }
    }

    func testAProgramASignalEndsIsNoPass() throws {
        XCTAssertEqual(Programs.run("/bin/bash", ["-c", "echo all; kill -9 $$"])?.status, 137)
        XCTAssertNil(Programs.run("/nowhere", []))
        // More than a pipe holds, each way at once.
        let much = Bytes(repeating: 0x61, count: 1_000_000)
        let both = try XCTUnwrap(Programs.run("/bin/bash", ["-c", "tee /dev/stderr"], input: .bytes(much)))
        XCTAssertTrue(both.out == much && both.said == much && both.status == 0)
        XCTAssertEqual(Programs.run("/usr/bin/true", [], input: .bytes(much))?.status, 0)
    }

    func testAMessage() throws {
        try write("\(repo.root)/message", "Fixed stuff")
        let bad = hook("commit-msg", "message")
        XCTAssertEqual(bad.status, 1)
        XCTAssertTrue(bad.said.hasPrefix("commit message: the subject isn't <type>"), bad.said)
        XCTAssertTrue(bad.said.hasSuffix("commit-msg: refused; reword the message (it's kept in message) and commit again\n"), bad.said)
        XCTAssertTrue(hook("commit-msg", "nothing") == (2, "commit-msg: refused; there's no message to read at nothing\n", ""))
        try write("\(repo.root)/message", "fix: an oddity")
        XCTAssertTrue(hook("commit-msg", "message").said.hasSuffix("commit-msg: " + audit))
        try write("\(repo.root)/message", "fix: a")
        XCTAssertTrue(hook("commit-msg", "message") == (0, "private details: looked at the commit's message\nclean\n", ""))
    }

    /// The messages git writes itself, as this git words them.
    func testTheMessagesGitWrites() throws {
        try repo.put("notes", "fine")
        try repo.git("add", "notes")
        try repo.git("commit", "-qm", "fix: add the notes")
        for kind in ["amend", "reword"] { try repo.git("commit", "-q", "--allow-empty", "--fixup=\(kind):HEAD") }
        try repo.git("revert", "--no-edit", "HEAD~2")
        for _ in 0..<3 { try repo.git("revert", "--no-edit", "HEAD") }
        let written = try repo.git("log", "-6", "--format=%B%x00").components(separatedBy: "\0").map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }
        XCTAssertEqual(written.map { String($0.prefix { $0 != " " }) }, ["Reapply", "Revert", "Reapply", "Revert", "amend!", "amend!"])
        let rules = try CommitRules(.init())
        for message in written { XCTAssertEqual(rules.faults(inMessage: Bytes(message.utf8)), [], message) }
        // What an editor is given holds git's comments, and under -v the diff.
        try repo.put("notes", "\(phase) two", "\(phase) 2")
        try repo.git("add", "notes")
        _ = try repo.tried(["commit", "-q", "-v"], [:].merging(["GIT_EDITOR": "false"]) { $1 })
        let edited = Bytes("fix: x\n\nwhy\n".utf8) + (try Files.read("\(repo.root)/.git/COMMIT_EDITMSG"))
        XCTAssertTrue(RawText.decode(edited).contains("\n# ") && RawText.decode(edited).contains("\n+\(phase) 2"))
        XCTAssertEqual(rules.faults(inMessage: edited), [])
    }

    // MARK: - The lines a commit adds

    private func stage() throws {
        try repo.put("src/near.js", "// \(phase) two cleanup")
        try write("\(repo.root)/latin.txt", bytes: Bytes("caf".utf8) + [0xE9, 0x20, 0xFF, 0xFE] + Bytes(" plain\n".utf8))
        try repo.put("long.txt", String(repeating: "0", count: 1_600_000))
        try repo.put("docs/c.md", "\(phase) 2")
        try repo.put("vendor/ReleaseKit/d.sh", "# \(phase) 2")
        try repo.put("old.swift", "// \(phase) 2", "let a = 1", "let b = 2")
        try FileManager.default.moveItem(atPath: "\(repo.root)/moved.swift", toPath: "\(repo.root)/new.swift")
        // What git takes for a program holds no line to judge.
        try write("\(repo.root)/program", bytes: [0, 0x0A] + Bytes("\(phase) 2\n".utf8))
        try repo.put("disk only.txt", "fine")
        try repo.git("add", "-A")
        try repo.put("disk only.txt", "\(phase) 2")
    }

    func testLinesThatGoThrough() throws {
        try stage()
        XCTAssertTrue(hook("pre-commit") == (0, clean(10), ""))
        XCTAssertTrue(hook("pre-commit") { $0.check = .program(["/usr/bin/true"]) } == (0, "", ""))
    }

    func testLinesThatAreRefused() throws {
        try stage()
        try repo.put("old.swift", "// \(phase) 2", "let a = 1", "let b = 2", "// \(phase) 3")
        unlink("\(repo.root)/linked.js")
        try repo.put("linked.js", "// \(phase) 2")
        try repo.put("vendor/other/d.sh", "# \(phase) 2")
        try repo.put("two.txt", "fine", "\(phase) 2", "fine", "\(Made.pr)7")
        try repo.put("staged one.txt", "\(phase) 2")
        try repo.git("add", "-A", ":!disk only.txt")
        try repo.put("staged one.txt", "fine")
        let says = "means nothing once merged; say what the code holds instead\n"
        let refused = hook("pre-commit")
        XCTAssertEqual(refused.status, 1)
        XCTAssertEqual(refused.said, clean(14) + ["linked.js:1: \"\(phase) 2\" ", "old.swift:4: \"\(phase) 3\" ", "staged one.txt:1: \"\(phase) 2\" ", "two.txt:2: \"\(phase) 2\" ", "two.txt:4: \"\(Made.pr)7\" ",
                                                 "vendor/other/d.sh:1: \"\(phase) 2\" "].map { $0 + says }.joined() + linesSay)
        // Git failing at the lines is never none.
        XCTAssertTrue(hook("pre-commit", world: repo.world(changed: { $0.contains("--find-renames") ? nil : $1 })).said
            .hasSuffix("pre-commit: refused; git couldn't show the lines that are added\n"))
    }

    func testTheLinesAnAppsOwnCheckIsHanded() throws {
        try repo.put("a\tb.sh", "one", "two \(phase) 2")
        try repo.put("data/x", "three")
        try repo.put("spec/a.sh", "x \"four\" # five", "six")
        try repo.git("add", "-A")
        let judged = { (settings: inout GitHook.Settings) in
            (settings.half.judgesLines, settings.half.skipped, settings.half.commentsOnly) = (true, ["data/*"], ["spec/*"])
        }
        let handed = hook("pre-commit", settled: judged)
        XCTAssertEqual(handed.status, 1)
        XCTAssertEqual(handed.handed, "L1\ta b.sh\none\nL2\ta b.sh\ntwo \(phase) 2\nL1\tspec/a.sh\n# five\nE1\t1\trefused; change the lines above and commit again\n")
        XCTAssertFalse(handed.said.contains(linesSay), "the shell says it, once the app's own are said")
        try repo.git("rm", "-q", "--cached", "a\tb.sh")
        XCTAssertTrue(hook("pre-commit", settled: judged).handed.hasSuffix("E0\t0\trefused; change the lines above and commit again\n"))
        // Refused before any line is read: nothing says how it ends but the status.
        XCTAssertEqual(hook("pre-commit") { judged(&$0); $0.check = .unread }.handed, "")
    }

    // MARK: - A range

    func testARange() throws {
        let start = try repo.git("rev-parse", "HEAD")
        func past(_ message: String) throws -> String {
            try repo.git("add", "-A")
            try repo.git("commit", "-q", "--allow-empty", "-m", message)
            return try repo.git("rev-parse", "HEAD")
        }
        XCTAssertTrue(hook("range", start) == (0, "", ""))
        _ = try past("fix: fine\n\nA body, and a line of it.")
        XCTAssertTrue(hook("range", start) == (0, "", ""))
        let one = try past("Wrong subject job-1a2b")
        try repo.put("b.txt", "\(phase) 2")
        try repo.put("gone.txt", "\(phase) 2")
        let two = try past("fix: fine")
        unlink("\(repo.root)/gone.txt")
        let three = try past("fix: take it out again")
        let merged = try repo.git("commit-tree", "-m", "fix: join", "-p", three, "-p", start, "\(three)^{tree}")
        try repo.put("later.txt", "\(phase) 2")
        _ = try past("Later, and wrong")
        // As a landing would publish it, whatever is replaced here.
        try write("\(repo.root)/.git/refs/replace/\(one)", start)
        let app = { (settings: inout GitHook.Settings) in settings.half.messageIds = ["job-[0-9a-f]{4}", "job id %s; say why in words"] }
        let range = hook("range", start, merged, settled: app)
        let short = { (id: String) in String(id.prefix(7)) }
        XCTAssertEqual(range.status, 1)
        XCTAssertTrue(range.said.contains("commit message: the subject isn't <type>") && range.said.contains("commit message: line 1: job id job-1a2b; say why in words\n"), range.said)
        XCTAssertTrue(range.said.contains("range: refused; commit \(short(one)) breaks the message rules above\n"), range.said)
        XCTAssertTrue(range.said.contains("range: refused; commit \(short(merged)) is a merge commit, and history stays linear\n"), range.said)
        XCTAssertTrue(range.said.contains("b.txt:1: ") && range.said.hasSuffix("range: refused; lines added since \(short(start)) break the rules above\n"), range.said)
        for other in [short(two), short(three), "gone.txt", "later.txt", "Wrong subject"] { XCTAssertFalse(range.said.contains(other), other) }
        // With an app's own check of a line, the shell ends it, at 1 for the messages alone.
        try repo.put("b.txt", "fine")
        _ = try past("fix: mend it")
        let ended = hook("range", two) { $0.half.judgesLines = true }.handed
        XCTAssertTrue(ended.hasSuffix("E1\t0\trefused; lines added since \(short(two)) break the rules above\n"), ended)

        XCTAssertTrue(hook("range", String(repeating: "0", count: 40)) == (2, "range: refused; there's no commit \(String(repeating: "0", count: 40))\n", ""))
        XCTAssertEqual(hook("range", start, "nowhere").said, "range: refused; there's no commit nowhere\n")
        let alone = try repo.git("commit-tree", "-m", "chore: alone", "\(start)^{tree}")
        XCTAssertTrue(hook("range", alone) == (2, "range: refused; \(alone) and HEAD share no commit\n", ""))
        for (asked, says) in [("rev-list", "git couldn't list the commits"), ("diff-tree", "git couldn't show the lines that are added")] {
            XCTAssertTrue(hook("range", two, three, world: repo.world(changed: { $0.first == asked ? nil : $1 })).said.hasSuffix("range: refused; \(says)\n"))
        }
    }

    // MARK: - What the shell hands over

    func testWhatTheShellSaysHasToBeWhole() throws {
        let words = "kind\u{1F}kind\u{1F}a\u{1F}\u{1F}b\nc\u{1F}\u{1E}no-half\u{1F}\u{1E}"
        XCTAssertNil(ShellHalf(nil))
        XCTAssertNil(ShellHalf(""))
        XCTAssertNil(ShellHalf(words))
        XCTAssertNil(ShellHalf(words + "end"))
        XCTAssertNil(ShellHalf("kind\u{1E}end\u{1F}\u{1E}"))
        let half = try XCTUnwrap(ShellHalf(words + "end\u{1F}\u{1E}"))
        XCTAssertEqual(half.all("kind"), [["kind", "a", "", "b\nc"]])
        XCTAssertEqual(half.first("no-half"), [])
        XCTAssertNil(half.first("end"))

        let hooks = try XCTUnwrap(ShellHalf("private-check\u{1F}assembled\u{1F}\u{1E}skip-files\u{1F}a\u{1F}b\u{1F}\u{1E}line-ids\u{1F}\u{1E}judges-lines\u{1F}\u{1E}end\u{1F}\u{1E}"))
        let settings = GitHook.Settings(root: "/r", hooks, disclosure: half, mainAllowed: true)
        XCTAssertTrue(settings.mainAllowed && settings.half.judgesLines && settings.half.skipped == ["a", "b"] && settings.half.lineIds.isEmpty)
        guard case .assembled(let given) = settings.check else { return XCTFail("not the kit's own check") }
        XCTAssertFalse(given.isThere)
        // One whose half stopped partway.
        guard case .unread = GitHook.Settings(root: "/r", hooks, disclosure: nil, mainAllowed: false).check else { return XCTFail("taken as read") }
    }
}
